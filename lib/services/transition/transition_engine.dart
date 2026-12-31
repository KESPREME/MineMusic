// lib/services/transition/transition_engine.dart
//
// The state machine that performs a transition on the two decks.
//
//   idle ──(plan says "arm now")──> arming ──(incoming ready, start reached)──>
//   fading ──(p >= 0.5: HANDOFF)──> fading ──(p >= 1)──> idle
//
//   any of arming/fading ──(skip, seek, new window)──> bailing ──> idle
//
// DESIGN RULES (each one is a bug BitChord, which ships this design, hit first)
//
//  * The standby deck carries the INCOMING song only, started at its cue. The
//    decks never hold the same audio, so there is nothing to align and nothing
//    is rendered twice. The handoff is a role swap at the midpoint, not a seek.
//  * Progress comes from PLAYER POSITIONS, never from a wall clock. A pause
//    freezes the fade by itself; a stall cannot run the outgoing song to silence
//    on a timer.
//  * A pressed "next" is not a transition. Crossfade is a property of songs
//    RUNNING OUT; blending a manual skip leaves the song you just rejected
//    audible over the one you asked for. Anything the listener does (skip, seek,
//    a new window) abandons the mix with a short ramp, not a cut.
//  * Nothing wakes the CPU mid-song. In idle the engine sleeps until shortly
//    before it is needed (a one-shot timer), and every event that could change
//    the answer - play/pause, a new track, a settings change, analysis landing -
//    calls [poke].
//  * A missed crossfade is acceptable; a broken one is not. If the incoming deck
//    is not ready in time, the engine steps aside and the songs join as they
//    always did.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart' show IndexedAudioSource;

import 'fade_curves.dart';
import 'level_plan.dart';
import 'mix_plan.dart';
import 'native_handoff.dart';
import 'native_mix_port.dart';
import 'native_mixer.dart';
import 'phase_lock.dart';
import 'track_analysis.dart';
import 'transition_planner.dart';
import 'transition_settings.dart';

enum TransitionPhase { idle, arming, fading, bailing, sleepFade }

/// What one transition did, for the diagnostics card and the log.
///
/// The audio cannot be heard from here, so this is the engine's account of
/// itself: what it planned, how late it started, how far off the beat the
/// incoming song was and what it did about it, and how regular its own ticks
/// were. Those are the numbers that say whether a mix that sounded wrong was
/// planned wrong or performed wrong.
@immutable
class MixTrace {
  const MixTrace({
    required this.plan,
    required this.level,
    required this.fadeMs,
    required this.startedLateMs,
    required this.completed,
    required this.ticks,
    required this.maxTickGapMs,
    this.firstPhaseErrorMs,
    this.lastPhaseErrorMs,
    this.peakTrim = 0.0,
    this.phaseReleased = false,
  });

  final TransitionPlan plan;
  final LevelPlan level;

  /// The overlap actually performed (a late start shortens it).
  final int fadeMs;

  /// How far past the planned start the incoming song was started.
  final int startedLateMs;

  /// The mix reached its end (as opposed to being abandoned).
  final bool completed;

  /// Gain updates made, and the longest gap between two of them (the engine
  /// asks for 30 ms; a gap of hundreds means the UI isolate was busy).
  final int ticks;
  final int maxTickGapMs;

  /// Beat-matched mixes only: the incoming song's distance from the beat grid
  /// when first measured and when last measured, in ms (positive = late).
  final double? firstPhaseErrorMs;
  final double? lastPhaseErrorMs;

  /// The largest speed trim the phase lock applied (fraction, 0.01 = 1 %).
  final double peakTrim;

  /// The lock gave up (its readings were implausible).
  final bool phaseReleased;

  @override
  String toString() => 'MIX_TRACE ${plan.kind.name} (${plan.reason}) '
      'fade=${fadeMs}ms late=${startedLateMs}ms rate=${plan.incomingRate} '
      '$level ticks=$ticks maxGap=${maxTickGapMs}ms '
      'phase=${firstPhaseErrorMs?.toStringAsFixed(0)}->${lastPhaseErrorMs?.toStringAsFixed(0)}ms '
      'trim=${(peakTrim * 100).toStringAsFixed(2)}%'
      '${phaseReleased ? ' (lock released)' : ''} '
      '${completed ? 'completed' : 'abandoned'}';
}

/// What the engine intends to do at the end of the current song, as far as it
/// can tell now. The scrubber draws it as a mark, and the queue names it between
/// the playing song and the next one.
@immutable
class UpcomingMix {
  const UpcomingMix({
    required this.currentId,
    required this.nextId,
    required this.durationMs,
    required this.kind,
    required this.reason,
    this.startAtMs = 0,
    this.endAtMs = 0,
    this.incomingRate = 1.0,
    this.analysed = false,
  });

  final String currentId;
  final String nextId;

  /// The length of the playing song this was planned against.
  final int durationMs;

  final PlanKind kind;
  final String reason;
  final int startAtMs;
  final int endAtMs;
  final double incomingRate;

  /// Both songs had been analysed when this was planned.
  final bool analysed;

  bool get isNone => kind == PlanKind.none;
  bool get isMix => kind == PlanKind.smart || kind == PlanKind.beatmatched;
  int get fadeMs => endAtMs - startAtMs;

  @override
  bool operator ==(Object other) =>
      other is UpcomingMix &&
      other.currentId == currentId &&
      other.nextId == nextId &&
      other.durationMs == durationMs &&
      other.kind == kind &&
      other.reason == reason &&
      other.startAtMs == startAtMs &&
      other.endAtMs == endAtMs &&
      other.incomingRate == incomingRate &&
      other.analysed == analysed;

  @override
  int get hashCode => Object.hash(currentId, nextId, durationMs, kind, reason,
      startAtMs, endAtMs, incomingRate, analysed);
}

/// What the UI needs to move in step with the audio.
@immutable
class TransitionUiState {
  const TransitionUiState({
    this.phase = TransitionPhase.idle,
    this.progress = 0.0,
    this.outgoingId,
    this.incomingId,
    this.isMix = false,
    this.handedOff = false,
    this.spanMs = 0,
    this.handoffProgress = TransitionEngine.handoffAt,
    this.outgoingGone = false,
  });

  static const TransitionUiState idle = TransitionUiState();

  final TransitionPhase phase;

  /// 0..1 across the overlap, the same number that drives the audio gains.
  final double progress;
  final String? outgoingId;
  final String? incomingId;

  /// AutoMix is genuinely mixing (not a plain fade) - worth announcing.
  final bool isMix;

  /// The session has already moved to the incoming song.
  final bool handedOff;

  /// How long the whole overlap takes on the wall clock, ms: its length in song
  /// time over the play speed. 0 when nothing is fading. The pictures use it to
  /// carry [progress] on between two samples (see transition_visual_clock.dart);
  /// the audio does not read it.
  final int spanMs;

  /// The progress at which the session moved over (once [handedOff]): where the art and colour
  /// crossover starts. [TransitionEngine.handoffAt] except for a native mix, whose plan says.
  final double handoffProgress;

  /// The outgoing song is no longer audible, its echo included, though the mix may still be running.
  final bool outgoingGone;

  bool get isFading => phase == TransitionPhase.fading;

  /// A real mix that can still be heard as one: what both themes call "Mixing".
  bool get isMixing => isFading && isMix && !outgoingGone;

  @override
  bool operator ==(Object other) =>
      other is TransitionUiState &&
      other.phase == phase &&
      other.progress == progress &&
      other.outgoingId == outgoingId &&
      other.incomingId == incomingId &&
      other.isMix == isMix &&
      other.handedOff == handedOff &&
      other.spanMs == spanMs &&
      other.handoffProgress == handoffProgress &&
      other.outgoingGone == outgoingGone;

  @override
  int get hashCode => Object.hash(
      phase, progress, outgoingId, incomingId, isMix, handedOff, spanMs, handoffProgress, outgoingGone);
}

/// The pair, as the engine sees it.
abstract class TransitionDecks {
  Duration? get activeDuration;
  Duration get activePosition;
  bool get activePlaying;
  String? get currentId;
  double get userSpeed;

  Duration get standbyPosition;
  bool get standbyAlive;

  Future<void> prepareStandby(IndexedAudioSource source,
      {required Duration cue, required double rate});
  void playStandby();
  void setGains({required double active, required double standby});
  void mirror();
  Future<void> swap();
  Future<void> retireStandby();
  /// Back to plain playback: full gain and, unless [resetSpeed] is false, the
  /// listener's own speed (the engine walks a stretched song back itself).
  Future<void> settleActive({bool resetSpeed = true});
  Future<void> setActiveRate(double rate);

  /// Sets the standby deck's speed relative to the listener's own (1.0 = theirs).
  Future<void> setStandbyRate(double rate);
}

@immutable
class TransitionContext {
  const TransitionContext({
    required this.currentId,
    required this.nextId,
    this.nextDurationMs = 0,
    this.albumSequential = false,
    this.repeatOne = false,
    this.casting = false,
  });

  final String currentId;
  final String nextId;
  final int nextDurationMs;
  final bool albumSequential;
  final bool repeatOne;
  final bool casting;
}

/// What the engine needs from the rest of the app.
abstract class TransitionHooks {
  /// The pair that is about to join, or null when nothing follows.
  TransitionContext? context();

  /// The sleep timer is set to end playback when this song ends.
  bool get stopAfterTrack;

  /// A fresh source for [trackId] that is safe to play WHILE another deck holds
  /// the same song's cache (it never writes the shared cache file).
  Future<IndexedAudioSource?> buildIncoming(String trackId);

  TrackAnalysis? analysisFor(String trackId, int durationMs);
  void requestAnalysis(String trackId);

  /// The session moved to [incomingId] (halfway through the mix).
  void onHandoff(String incomingId);

  /// The mix is over (or was abandoned): refresh anything that assumed a window.
  void onSettled({required bool completed});

  /// A sleep fade finished: stop playback.
  void onSleepFadeDone();
}

class TransitionEngine {
  TransitionEngine({
    required this.decks,
    required this.hooks,
    required this.settings,
    int Function()? nowMs,
    this.autoSchedule = true,
    this.native,
    void Function(String line)? decisionLog,
    MixPlan? Function(MixPlanRequest)? nativePlanner,
  })  : _nativePlanner = nativePlanner ?? MixPlanner.plan,
        _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch),
        _decisionLog = decisionLog ?? _printDecision {
    settings.addListener(poke);
    _nativeSub = native?.events.listen(_onNativeEvent);
  }

  final TransitionDecks decks;

  /// AutoMix v2's native mixer, when this build has it (kAutomixNative) - null otherwise, and then
  /// the engine is exactly the two-deck engine it always was.
  final NativeMixPort? native;

  /// Where the native path's decision lines go (see [_logArm]): `print` in the app, a list in tests.
  final void Function(String line) _decisionLog;

  /// How a native mix is planned (tests hand in a plan of their own).
  final MixPlan? Function(MixPlanRequest) _nativePlanner;
  final TransitionHooks hooks;
  final TransitionSettings settings;
  final int Function() _nowMs;

  /// Tests step the engine by hand.
  final bool autoSchedule;

  final ValueNotifier<TransitionUiState> ui =
      ValueNotifier<TransitionUiState>(TransitionUiState.idle);

  /// The account of the most recent transition (null before the first).
  final ValueNotifier<MixTrace?> lastMix = ValueNotifier<MixTrace?>(null);

  /// What will happen when the playing song ends (null: nothing, or unknown).
  final ValueNotifier<UpcomingMix?> upcoming = ValueNotifier<UpcomingMix?>(null);

  /// Set when a NATIVE mix reaches its handoff (the session moves to the incoming song, as the
  /// two-deck engine does by swapping decks); null before the next native arm. The player itself
  /// stays on the outgoing item until it ends, so the app shows this clock meanwhile.
  final ValueNotifier<NativeHandoff?> nativeHandoff = ValueNotifier<NativeHandoff?>(null);

  // Timings (ms).
  static const int armLeadMs = 4000;
  static const int armTimeoutMs = 12000;

  /// What the legacy engine is given to load the incoming song on its second deck once it has
  /// the pair (a cold stream lookup plus a first buffer; [armTimeoutMs] is where it gives up).
  /// With [armLeadMs] this is how early before a mix's start the native path must have decided:
  /// armed, or given the pair up (see [nativeDecideByMs]).
  static const int legacyArmBudgetMs = 10000;
  static const int armTickMs = 40;
  static const int fadeTickMs = 30;
  static const int bailMs = 120;
  static const double handoffAt = 0.5;
  static const int sleepFadeMs = 8000;

  /// The next song is measured (a stream lookup, a download, a decode) once the
  /// playing one is this old, not as it starts: a song's first seconds are the
  /// busiest frames the app draws (backdrop fade, hero swap, player opening).
  static const Duration analysisDelay = Duration(seconds: 10);

  /// A song with less than this left once the delay is over is measured at
  /// once. A download, a decode and the analysis take seconds, so waiting never
  /// makes a mix miss its measurements; this is the margin for a slow link
  /// (the download gives up after 40 s).
  static const Duration analysisMinLead = Duration(seconds: 90);

  TransitionPhase _phase = TransitionPhase.idle;
  TransitionPhase get phase => _phase;

  Timer? _timer;
  bool _disposed = false;
  bool _busy = false; // a swap/finish is awaiting

  // Plan cache.
  String? _planKey;
  TransitionPlan? _planCached;
  String? _blockedPair;
  String? _blockedSong; // the playing song the block belongs to: a new song starts fresh

  /// A pair whose planned overlap was missed (a late hand-over, a slow deck): its mix is placed at
  /// the end of the song from then on, as for an analysis that comes too late for the cue.
  String? _atEndPair;

  /// Why the legacy engine has this pair rather than the native mixer (the AUTOMIX pair line).
  String? _legacyWhy;

  /// The wall-clock time the legacy engine had between getting the pair and its start.
  int _legacyLeadMs = 0;
  bool _legacyAtEnd = false;
  String? _skipLogged;

  // The mix in flight.
  TransitionPlan? _plan;
  TransitionContext? _ctx;
  int _token = 0;
  int _armedAt = 0;
  bool _ready = false;
  bool _failed = false;
  int _fadeStartPos = 0;
  int _fadeLen = 1;
  int _cue = 0;
  double _rate = 1.0;
  bool _handedOff = false;
  double _lastP = 0.0;
  double _gActive = 1.0;
  double _gStandby = 0.0;

  // Loudness balance, phase lock, and the account of the mix.
  LevelPlan _level = LevelPlan.none;
  PhaseLock? _lock;
  double _incomingRate = 1.0; // the incoming deck's current stretch
  int _startedLateMs = 0;
  int _ticks = 0;
  int _maxGapMs = 0;
  int _lastTickAt = 0;

  // After a mix: the louder incoming song climbs back to its own level.
  Timer? _releaseTimer;
  LevelPlan? _releasing;
  int _releaseStartedAt = 0;

  // Bail ramp.
  int _bailStartedAt = 0;
  double _bailFromActive = 1.0;
  double _bailFromStandby = 0.0;

  // Sleep fade.
  int _sleepStartedAt = 0;
  int _sleepStartPos = 0;
  int _sleepLen = sleepFadeMs;
  bool _sleepByPosition = false;

  // The wait before the next song is measured: for which pair, and its wake-up.
  String? _analysisPair;
  Timer? _analysisTimer;

  // Tempo ease-back after a stretched mix.
  Timer? _easeTimer;
  bool _easing = false;
  double _easeFrom = 1.0;
  int _easeK = 0;

  // ── Public ────────────────────────────────────────────────────────────────

  /// Something that could change what the engine should do just happened.
  void poke() {
    if (_disposed) return;
    // Idle with nothing to watch for: stay asleep. This is what keeps a player
    // with transitions off from owning a single timer, in production and in the
    // widget tests that build the real provider.
    if (_phase == TransitionPhase.idle && !_watching) {
      _timer?.cancel();
      _timer = null;
      _cancelAnalysisWait(); // resumes from the song's position on play
      // Nothing to wait for, but what WOULD happen is still worth showing (a
      // paused queue names its next transition): a computation, no timer.
      _refreshUpcoming();
      return;
    }
    _reschedule(const Duration(milliseconds: 1));
  }

  /// Whether idle has anything to wait for.
  bool get _watching =>
      decks.activePlaying &&
      (hooks.stopAfterTrack ? settings.sleepFade : settings.active);

  /// A mix that has not yet taken the listener to the next song.
  bool get _mixPending =>
      _phase == TransitionPhase.arming ||
      (_phase == TransitionPhase.fading && !_handedOff);

  /// "End of Track" was chosen with a mix already planned or under way. Given up
  /// like a bail, so the pair is not blocked and comes back if the choice does.
  void _dropMixForSleep() => _dropMix();

  /// Another song comes next. A mix still being got ready is given up; one that
  /// can be heard goes on. Whether the next song may be taken away.
  bool nextChanged() {
    if (_disposed) return true;
    if (_phase == TransitionPhase.arming) _dropMix();
    return _phase == TransitionPhase.idle;
  }

  void _dropMix() {
    final wasNative = _nativeRun;
    bail();
    // No transport follows here to put the real next song back.
    if (wasNative) unawaited(native?.restoreNext());
  }

  /// The listener (or the app) is about to change what is playing.
  void bail() {
    if (_disposed) return;
    _seekAt = _nowMs();
    _cancelEase(reset: true);
    _cancelRelease();
    if (_nativeRun && (_phase == TransitionPhase.arming || _phase == TransitionPhase.fading)) {
      _nativeBail();
      return;
    }
    switch (_phase) {
      case TransitionPhase.idle:
      case TransitionPhase.bailing:
        return;
      case TransitionPhase.arming:
        _abort('bail');
        return;
      case TransitionPhase.sleepFade:
        _cancelSleepFade();
        return;
      case TransitionPhase.fading:
        _phase = TransitionPhase.bailing;
        _bailStartedAt = _nowMs();
        _bailFromActive = _gActive;
        _bailFromStandby = _gStandby;
        _publish(phase: TransitionPhase.bailing);
        _reschedule(const Duration(milliseconds: fadeTickMs));
    }
  }

  /// The song coming in (the standby deck, or the window item of a native mix)
  /// could not be loaded. The mix is given up and not tried again for this pair:
  /// the playing song runs to its end, then the next one simply starts.
  void incomingFailed() {
    if (_disposed) return;
    final ctx = _ctx ?? hooks.context();
    if (ctx != null) _block(ctx);
    // Past the handoff the listener is already on the incoming song.
    if (!_handedOff || _phase == TransitionPhase.arming) bail();
  }

  /// Fades the song out over [duration] and then stops. Used by the sleep timer.
  void fadeOutNow({Duration duration = const Duration(milliseconds: sleepFadeMs)}) {
    if (_disposed) return;
    if (_phase != TransitionPhase.idle) bail();
    _beginSleepFade(byPosition: false, lengthMs: duration.inMilliseconds);
  }

  void cancelSleepFade() => _cancelSleepFade();

  void dispose() {
    _disposed = true;
    _nativeSub?.cancel();
    _timer?.cancel();
    _cancelAnalysisWait();
    _easeTimer?.cancel();
    _releaseTimer?.cancel();
    settings.removeListener(poke);
    ui.dispose();
    lastMix.dispose();
    upcoming.dispose();
    nativeHandoff.dispose();
  }

  // ── The step ──────────────────────────────────────────────────────────────

  /// One step of whichever phase is current. Public so tests can drive it.
  void tick() {
    if (_disposed) return;
    if (hooks.stopAfterTrack && _mixPending) _dropMixForSleep();
    Duration? next;
    switch (_phase) {
      case TransitionPhase.idle:
        next = _tickIdle();
      case TransitionPhase.arming:
        next = _nativeRun ? _tickNativeArming() : _tickArming();
      case TransitionPhase.fading:
        next = _nativeRun ? _tickNativeFading() : _tickFading();
      case TransitionPhase.bailing:
        next = _tickBailing();
      case TransitionPhase.sleepFade:
        next = _tickSleepFade();
    }
    _reschedule(next);
  }

  void _reschedule(Duration? after) {
    _timer?.cancel();
    _timer = null;
    if (!autoSchedule || _disposed || after == null) return;
    _timer = Timer(after, tick);
  }

  // ── Idle ──────────────────────────────────────────────────────────────────

  Duration? _tickIdle() {
    final dur = decks.activeDuration;
    if (dur == null || dur <= Duration.zero) return const Duration(seconds: 2);
    if (!decks.activePlaying) return null; // poke() on play

    final durMs = dur.inMilliseconds;
    final pos = decks.activePosition.inMilliseconds;
    final speed = decks.userSpeed <= 0 ? 1.0 : decks.userSpeed;
    _noteSeek(pos, speed);

    // The sleep timer ending the song comes first: it needs no next song.
    if (hooks.stopAfterTrack && settings.sleepFade) {
      final len = math.min(sleepFadeMs, (durMs * 0.33).floor());
      final startAt = durMs - TransitionPlanner.tailGuardMs - len;
      final wait = ((startAt - pos) / speed).round();
      if (wait <= 0) {
        _beginSleepFade(byPosition: true, lengthMs: len);
        return const Duration(milliseconds: fadeTickMs);
      }
      return Duration(milliseconds: wait.clamp(250, 30000));
    }

    // Nothing is mixed into when the listener asked to stop after this song.
    if (!settings.active || hooks.stopAfterTrack) {
      _setUpcoming(null);
      return null;
    }
    final ctx = hooks.context();
    if (ctx == null) {
      _setUpcoming(null);
      return const Duration(seconds: 5);
    }
    if (ctx.repeatOne || ctx.casting) {
      _setUpcoming(null);
      _logSkipped(ctx, 'none', 'X', durMs, pos, speed, ctx.repeatOne ? 'repeat_one' : 'casting');
      return null;
    }
    final pair = '${ctx.currentId}>${ctx.nextId}';
    if (_blockedSong != null && _blockedSong != ctx.currentId) {
      // A block is for the song it was made in: the pair gets its attempt when the song comes round.
      _blockedPair = null;
      _blockedSong = null;
      _atEndPair = null;
    }
    if (_blockedPair == pair) {
      _setUpcoming(null);
      return null;
    }

    // Both songs are measured for AutoMix (beats, outro) and for level matching
    // (loudness), which Crossfade uses too.
    if (settings.isAutomix || settings.levelMatching) {
      _requestAnalyses(ctx, dur, speed);
    }
    var plan = _planFor(ctx, durMs);
    if (plan.isNone) {
      _logSkipped(ctx, 'gapless', 'G', durMs, pos, speed,
          plan.reason == 'album-gapless' ? 'album_gapless' : plan.reason.replaceAll('-', '_'));
      return null;
    }

    if (_nativeOn) {
      final nativeNext = _nativeIdle(ctx, durMs, pos, speed);
      if (nativeNext != null) return nativeNext;
    }

    // The planned overlap is already over (the native path handed the pair over late, or this
    // deck was slow): the same mix at the end of the song, or a plain fade there. Never nothing.
    if (pos >= plan.endAtMs - tooLateMs) {
      final late = _atTheEnd(ctx, durMs, pos);
      if (late == null) {
        _logNone(ctx, plan, pos, speed, 'no_time_left');
        _block(ctx);
        return null;
      }
      plan = late;
    }

    final remainingWall = ((plan.startAtMs - pos) / speed).round();
    if (remainingWall > armLeadMs) {
      // Nothing to do until shortly before it is needed.
      return Duration(
          milliseconds: (remainingWall - armLeadMs).clamp(250, 30000));
    }
    _legacyLeadMs = remainingWall;
    _startArming(plan, ctx);
    return const Duration(milliseconds: armTickMs);
  }

  /// A jump of the playhead that the clock does not explain is a seek (the AUTOMIX lines say how long
  /// ago; nothing else reads it). A gap between looks of more than [seekLookMaxMs] is a pause or a sleeping
  /// timer, not evidence.
  void _noteSeek(int pos, double speed) {
    final now = _nowMs();
    if (_seenPos >= 0 && now - _seenAt <= seekLookMaxMs) {
      final expected = _seenPos + (now - _seenAt) * speed;
      if ((pos - expected).abs() > seekJumpMs) _seekAt = now;
    }
    _seenPos = pos;
    _seenAt = now;
  }

  static const int seekJumpMs = 1500;
  static const int seekLookMaxMs = 40000;

  /// Asks for both songs to be measured, but not before the playing one has
  /// been playing for [analysisDelay] (unless it is too short to wait, see
  /// [analysisMinLead]). Until then it keeps a timer to wake up on; the ticks
  /// are what decide, so a hand-stepped engine has no timer.
  void _requestAnalyses(TransitionContext ctx, Duration dur, double speed) {
    final wait = analysisDelay - decks.activePosition;
    if (wait > Duration.zero && dur - analysisDelay >= analysisMinLead) {
      final pair = '${ctx.currentId}>${ctx.nextId}';
      if (_analysisPair != pair) {
        _cancelAnalysisWait();
        _analysisPair = pair;
        if (autoSchedule) _analysisTimer = Timer(wait * (1 / speed), _analysisWaitOver);
      }
      return;
    }
    _cancelAnalysisWait();
    hooks.requestAnalysis(ctx.currentId);
    hooks.requestAnalysis(ctx.nextId);
  }

  void _analysisWaitOver() {
    final pair = _analysisPair;
    _cancelAnalysisWait();
    if (_disposed || pair == null || !settings.wantsAnalysis) return;
    // The same two songs still? After a skip or a queue change the next tick
    // has the say, with a wait of its own.
    final ctx = hooks.context();
    if (ctx == null || '${ctx.currentId}>${ctx.nextId}' != pair) return;
    hooks.requestAnalysis(ctx.currentId);
    hooks.requestAnalysis(ctx.nextId);
  }

  void _cancelAnalysisWait() {
    _analysisTimer?.cancel();
    _analysisTimer = null;
    _analysisPair = null;
  }

  TransitionPlan _planFor(TransitionContext ctx, int durMs) {
    final outgoing = _outgoingFor(ctx.currentId, durMs);
    final incoming = _incomingFor(ctx.nextId, ctx.nextDurationMs);
    final key = '${ctx.currentId}>${ctx.nextId}|$durMs|${ctx.nextDurationMs}'
        '|${settings.planVersion}|${ctx.albumSequential}|$_nativeOn'
        '|${identityHashCode(outgoing)}|${identityHashCode(incoming)}'
        '|${_mixEarlyFor(ctx, durMs, outgoing, incoming)}';
    if (key == _planKey && _planCached != null) {
      _setUpcoming(_upcomingOf(ctx, durMs, _planCached!, outgoing, incoming));
      return _planCached!;
    }
    final plan = _placed(ctx, durMs, outgoing, incoming);

    _planKey = key;
    _planCached = plan;
    _setUpcoming(_upcomingOf(ctx, durMs, plan, outgoing, incoming));
    if (kDebugMode) debugPrint('TransitionEngine: $plan');
    return plan;
  }

  /// The plan for this pair. With the native mixer on, [MixPlanner] is the one place that puts a
  /// pair on the timeline: the legacy engine runs the very start, end, cue and tempo it chose
  /// ([MixPlanner.fromMix]), so a pair the native path hands over starts where it would have.
  /// (The two planners place a pair differently: bar snapping of a smart fade, beat-matching
  /// without a cue, the 8-bar phrase rule.) Whether the pair is mixed at all stays the legacy
  /// planner's say (too short, album-gapless).
  TransitionPlan _placed(
          TransitionContext ctx, int durMs, TrackAnalysis? outgoing, TrackAnalysis? incoming) =>
      _place(ctx, _planRequestFor(ctx, durMs, outgoing, incoming));

  TransitionPlan _place(TransitionContext ctx, PlanRequest request) {
    final legacy = TransitionPlanner.plan(request);
    if (!_nativeOn || legacy.isNone) return legacy;
    final mix = MixPlanner.plan(
        MixPlanRequest(request: request, outId: ctx.currentId, inId: ctx.nextId));
    if (mix == null || mix.type == MixType.gapless) return legacy;
    return MixPlanner.fromMix(mix, legacy);
  }

  /// What is known of the outgoing song as the OUTGOING one: a region row measured over the song's head
  /// (the song was the incoming one a while ago) says nothing of its end, so it is no row at all.
  TrackAnalysis? _outgoingFor(String trackId, int durationMs) {
    final a = hooks.analysisFor(trackId, durationMs);
    return a == null || !a.coversTail ? null : a;
  }

  /// The same for the INCOMING song: a region row over its last part says nothing of its start.
  TrackAnalysis? _incomingFor(String trackId, int durationMs) {
    final a = hooks.analysisFor(trackId, durationMs);
    return a == null || !a.coversHead ? null : a;
  }

  PlanRequest _planRequestFor(
          TransitionContext ctx, int durMs, TrackAnalysis? outgoing, TrackAnalysis? incoming) =>
      _rawRequestFor(ctx, durMs, outgoing, incoming,
          mixEarly: _mixEarlyFor(ctx, durMs, outgoing, incoming));

  PlanRequest _rawRequestFor(
          TransitionContext ctx, int durMs, TrackAnalysis? outgoing, TrackAnalysis? incoming,
          {required bool mixEarly}) =>
      PlanRequest(
        durationMs: durMs,
        nextDurationMs: ctx.nextDurationMs,
        style: settings.style,
        crossfadeMs: settings.crossfade.inMilliseconds,
        crossfadeAlbums: settings.crossfadeAlbums,
        matchTempo: settings.matchTempo,
        albumSequential: ctx.albumSequential,
        mixEarly: mixEarly,
        outgoing: outgoing,
        incoming: incoming,
      );

  /// A pair whose analysis comes in after its mix-out cue is already too close (or behind us)
  /// is mixed where it always was, at the end of the song: arming needs time (the incoming song's
  /// download, its region decode), and a mix that started "late" in the middle of a song would be
  /// worse than one at the end. Decided ONCE per pair and analysis, when the analysis is first
  /// seen, so the plan cannot flip as the playhead nears the cue.
  static const int earlyMinLeadMs = 20000;

  String? _earlyKey;
  bool _earlyOk = true;
  int _earlyAtMs = 0;

  bool _mixEarlyFor(
      TransitionContext ctx, int durMs, TrackAnalysis? outgoing, TrackAnalysis? incoming) {
    if (outgoing == null || incoming == null) return true; // nothing to place yet
    if (_atEndPair == '${ctx.currentId}>${ctx.nextId}') return false; // its cue was missed
    final key = '${ctx.currentId}>${ctx.nextId}|$durMs|${ctx.nextDurationMs}'
        '|${settings.planVersion}|${identityHashCode(outgoing)}|${identityHashCode(incoming)}';
    final pos = decks.activePosition.inMilliseconds;
    // The same pair played again, or a seek back: the decision is made afresh.
    if (key == _earlyKey && pos + 2000 >= _earlyAtMs) return _earlyOk;
    // Asked of the planner that places the pair: the native one leaves on a phrase of its own choice,
    // often before the legacy planner would.
    final early =
        _place(ctx, _rawRequestFor(ctx, durMs, outgoing, incoming, mixEarly: true));
    final late =
        _place(ctx, _rawRequestFor(ctx, durMs, outgoing, incoming, mixEarly: false));
    final speed = decks.userSpeed <= 0 ? 1.0 : decks.userSpeed;
    final leadMs = (early.startAtMs - pos) / speed;
    _earlyKey = key;
    _earlyAtMs = pos;
    _earlyOk = early.startAtMs == late.startAtMs || leadMs >= earlyMinLeadMs;
    if (!_earlyOk && kDebugMode) {
      debugPrint('TransitionEngine: analysis came too late for the mix-out cue '
          '(${leadMs.round()} ms ahead): mixing at the end');
    }
    return _earlyOk;
  }

  UpcomingMix _upcomingOf(TransitionContext ctx, int durMs, TransitionPlan plan,
          TrackAnalysis? outgoing, TrackAnalysis? incoming) =>
      UpcomingMix(
        currentId: ctx.currentId,
        nextId: ctx.nextId,
        durationMs: durMs,
        kind: plan.kind,
        reason: plan.reason,
        startAtMs: plan.startAtMs,
        endAtMs: plan.endAtMs,
        incomingRate: plan.incomingRate,
        analysed: outgoing != null && incoming != null,
      );

  void _setUpcoming(UpcomingMix? v) {
    if (_disposed) return;
    if (upcoming.value != v) upcoming.value = v;
  }

  /// Works out what the end of this song will hold, without arming anything.
  void _refreshUpcoming() {
    if (!settings.active || hooks.stopAfterTrack) {
      _setUpcoming(null);
      return;
    }
    final dur = decks.activeDuration;
    final ctx = hooks.context();
    if (dur == null ||
        dur <= Duration.zero ||
        ctx == null ||
        ctx.repeatOne ||
        ctx.casting) {
      _setUpcoming(null);
      return;
    }
    _planFor(ctx, dur.inMilliseconds);
  }

  // ── A pair that must not be dropped ───────────────────────────────────────

  /// The legacy engine gives up a fade it cannot make this close to the end of the planned overlap.
  static const int tooLateMs = 1000;

  /// Less than this left of the song and a fade is not worth arming a deck for.
  static const int rescueMinMs = 2000;

  /// Where the mix goes when the planned overlap (a mix-out cue in the middle of the song) is
  /// already over: the same mix placed at the end of the song, as for an analysis that comes too
  /// late for the cue; a fade that starts late is shortened by the deck, never skipped. Null when
  /// the song has too little left for any fade.
  TransitionPlan? _atTheEnd(TransitionContext ctx, int durMs, int pos) {
    _atEndPair = '${ctx.currentId}>${ctx.nextId}';
    final plan = _planFor(ctx, durMs);
    if (plan.isNone || plan.endAtMs - pos < rescueMinMs) return null;
    _legacyAtEnd = true;
    return plan;
  }

  /// This pair is not retried for this song (see [_tickIdle]).
  void _block(TransitionContext ctx) {
    _blockedPair = '${ctx.currentId}>${ctx.nextId}';
    _blockedSong = ctx.currentId;
  }

  static String _typeOf(TransitionPlan? plan) => switch (plan?.kind) {
        PlanKind.beatmatched => 'B',
        PlanKind.smart => 'smart',
        PlanKind.crossfade => 'X',
        _ => 'none',
      };

  String _legacyReason() {
    final why = _legacyWhy ??
        (native == null || !native!.enabled ? 'native_off' : 'native_not_armed');
    return _legacyAtEnd ? '$why+end_of_song' : why;
  }

  /// One line per transition, in all build modes, written when the engine commits to how the
  /// pair is joined:
  ///
  ///     AUTOMIX pair OUT->IN engine=native|legacy|gapless|none type=B|X|G|smart|none
  ///         startMs=N endMs=N lead=N reason=WHY
  /// wall-clock time between that commitment and the start of the overlap (negative: the start
  /// was already behind). `engine=none` is a pair that could NOT be joined: the listener's setting
  /// (repeat one, casting) or a song with nothing left to fade in. Nothing is logged without a
  /// native port.
  void _logPairLine(TransitionContext ctx,
      {required String engine,
      required String type,
      required int startMs,
      required int endMs,
      required int leadMs,
      required String reason}) {
    _logLine('AUTOMIX pair ${ctx.currentId}->${ctx.nextId} engine=$engine type=$type '
        'startMs=$startMs endMs=$endMs lead=$leadMs reason=${reason.replaceAll(RegExp(r'\s+'), '_')} '
        '${_prefetchTag('${ctx.currentId}>${ctx.nextId}')} ${_decisionTag(ctx)}');
  }

  /// A pair that is not mixed by design (gapless, repeat one, casting), said once while it lasts.
  void _logSkipped(TransitionContext ctx, String engine, String type, int durMs, int pos,
      double speed, String reason) {
    if (native == null) return;
    final key = '${ctx.currentId}>${ctx.nextId}|$engine|$reason';
    if (_skipLogged == key) return;
    _skipLogged = key;
    _logPairLine(ctx,
        engine: engine,
        type: type,
        startMs: durMs,
        endMs: durMs,
        leadMs: ((durMs - pos) / speed).round(),
        reason: reason);
  }

  /// A pair that should have been mixed and could not be.
  void _logNone(TransitionContext ctx, TransitionPlan? plan, int pos, double speed, String reason) {
    _logPairLine(ctx,
        engine: 'none',
        type: _typeOf(plan),
        startMs: plan?.startAtMs ?? 0,
        endMs: plan?.endAtMs ?? 0,
        leadMs: plan == null ? 0 : ((plan.startAtMs - pos) / speed).round(),
        reason: reason);
  }

  // ── Arming ────────────────────────────────────────────────────────────────

  void _startArming(TransitionPlan plan, TransitionContext ctx) {
    _cancelEase(reset: true);
    _phase = TransitionPhase.arming;
    _plan = plan;
    _ctx = ctx;
    _ready = false;
    _failed = false;
    _armedAt = _nowMs();
    final token = ++_token;
    _publish(phase: TransitionPhase.arming);
    unawaited(_prepare(token, plan, ctx));
  }

  Future<void> _prepare(
      int token, TransitionPlan plan, TransitionContext ctx) async {
    try {
      final source = await hooks.buildIncoming(ctx.nextId);
      if (token != _token) return;
      if (source == null) {
        _failed = true;
        return;
      }
      await decks.prepareStandby(
        source,
        cue: Duration(milliseconds: plan.cueMs),
        rate: plan.incomingRate,
      );
      if (token != _token) return;
      _ready = true;
    } catch (e) {
      if (token == _token) _failed = true;
      if (kDebugMode) debugPrint('TransitionEngine: arming failed: $e');
    }
  }

  Duration? _tickArming() {
    final ctx = _ctx!;
    final plan = _plan!;
    // The deck gets [armTimeoutMs] to load; once it is ready it waits for its start as long as
    // that takes (a re-placed mix at the end of the song starts much later than the arm).
    if (_failed || (!_ready && _nowMs() - _armedAt > armTimeoutMs)) {
      _abort('arm-failed');
      return null;
    }
    if (decks.currentId != ctx.currentId) {
      _abort('track-changed');
      return null;
    }
    if (!_ready) return const Duration(milliseconds: armTickMs);

    final pos = decks.activePosition.inMilliseconds;
    if (pos >= plan.endAtMs - tooLateMs) {
      // The deck was ready only after the planned overlap was over. The song is not given up on:
      // the same mix at its end, or a plain fade there (see [_atTheEnd]).
      final durMs = decks.activeDuration?.inMilliseconds ?? 0;
      final late = _atTheEnd(ctx, durMs, pos);
      if (late != null && late.endAtMs > plan.endAtMs) {
        final speed = decks.userSpeed <= 0 ? 1.0 : decks.userSpeed;
        _legacyLeadMs = ((late.startAtMs - pos) / speed).round();
        if (late.cueMs == plan.cueMs && late.incomingRate == plan.incomingRate) {
          _plan = late; // the deck that is ready is cued right for it
        } else {
          _startArming(late, ctx);
        }
        return const Duration(milliseconds: armTickMs);
      }
      _abort('too-late');
      return null;
    }
    if (decks.activePlaying && pos >= plan.startAtMs - 20) {
      _startFade(pos);
      return const Duration(milliseconds: fadeTickMs);
    }
    return const Duration(milliseconds: armTickMs);
  }

  // ── Fading ────────────────────────────────────────────────────────────────

  void _startFade(int pos) {
    final plan = _plan!;
    // A song still climbing back from the last mix has no business under a new
    // one; settle it so the new fade starts from full level.
    _cancelRelease();
    _fadeStartPos = pos;
    // A late start shortens the fade; it never lengthens it.
    _fadeLen = math.max(1000, math.min(plan.fadeMs, plan.endAtMs - pos));
    _cue = decks.standbyPosition.inMilliseconds;
    _rate = plan.incomingRate;
    _incomingRate = plan.incomingRate;
    _handedOff = false;
    _lastP = 0.0;
    _gActive = 1.0;
    _gStandby = 0.0;
    _startedLateMs = math.max(0, pos - plan.startAtMs);
    _ticks = 0;
    _maxGapMs = 0;
    _lastTickAt = _nowMs();

    // Loudness balance, from what is known NOW (analysis may have landed since
    // the engine armed), and the lock that keeps a beat-matched mix on the beat.
    final ctx = _ctx!;
    _logPairLine(ctx,
        engine: 'legacy',
        type: _typeOf(plan),
        startMs: plan.startAtMs,
        endMs: plan.endAtMs,
        leadMs: _legacyLeadMs,
        reason: _legacyReason());
    _skipLogged = null;
    _level = settings.levelMatching
        ? LevelPlanner.plan(
            mix: plan,
            outgoing: _outgoingFor(ctx.currentId, decks.activeDuration?.inMilliseconds ?? 0),
            incoming: _incomingFor(ctx.nextId, ctx.nextDurationMs),
          )
        : LevelPlan.none;
    _lock = plan.kind == PlanKind.beatmatched
        ? PhaseLock(
            startAtMs: plan.startAtMs,
            cueMs: plan.cueMs,
            rate: plan.incomingRate,
            userSpeed: decks.userSpeed <= 0 ? 1.0 : decks.userSpeed,
          )
        : null;
    decks.setGains(active: 1.0, standby: 0.0);
    decks.playStandby();
    _phase = TransitionPhase.fading;
    _publish(phase: TransitionPhase.fading, progress: 0);
  }

  Duration? _tickFading() {
    if (_busy) return const Duration(milliseconds: fadeTickMs);

    // A deck that vanished mid-mix (error, stop) must not leave the other one
    // fading into nothing.
    if (!_handedOff && !decks.standbyAlive) {
      bail();
      return const Duration(milliseconds: fadeTickMs);
    }

    decks.mirror();

    final outPos =
        (_handedOff ? decks.standbyPosition : decks.activePosition).inMilliseconds;
    final inPos =
        (_handedOff ? decks.activePosition : decks.standbyPosition).inMilliseconds;
    final pOut = (outPos - _fadeStartPos) / _fadeLen;
    final pIn = (inPos - _cue) / (_fadeLen * _rate);
    final p = math.max(_lastP, math.max(pOut, pIn).clamp(0.0, 1.0));
    _lastP = p;

    final g = mixGains(p, level: _level);
    _gActive = _handedOff ? g.incoming : g.outgoing;
    _gStandby = _handedOff ? g.outgoing : g.incoming;
    decks.setGains(active: _gActive, standby: _gStandby);
    _publish(phase: TransitionPhase.fading, progress: p);

    final now = _nowMs();
    if (_ticks > 0) _maxGapMs = math.max(_maxGapMs, now - _lastTickAt);
    _lastTickAt = now;
    _ticks++;
    _holdBeat(now, outPos, inPos);

    if (!_handedOff && p >= handoffAt) {
      unawaited(_handoff());
      return const Duration(milliseconds: fadeTickMs);
    }
    if (p >= 1.0) {
      unawaited(_finish(completed: true));
      return null;
    }
    return const Duration(milliseconds: fadeTickMs);
  }

  Future<void> _handoff() async {
    if (_busy) return;
    _busy = true;
    try {
      await decks.swap();
      _handedOff = true;
      // Roles traded: what was the incoming gain is now the active gain.
      final a = _gActive;
      _gActive = _gStandby;
      _gStandby = a;
      hooks.onHandoff(_ctx!.nextId);
      _setUpcoming(null); // it described the song that has just left
      _publish(phase: TransitionPhase.fading, progress: _lastP);
    } finally {
      _busy = false;
    }
  }

  Future<void> _finish({required bool completed}) async {
    if (_busy) return;
    _busy = true;
    final rate = _incomingRate;
    final handed = _handedOff;
    // A stretched incoming song is walked back to the listener's speed below;
    // settling must not snap it there first.
    final easing = (rate - 1.0).abs() > 1e-4 && completed;
    try {
      if (!_handedOff) {
        // Reached the end without a handoff (a very short mix): hand off now so
        // the session is on the song that is still playing.
        await decks.swap();
        _handedOff = true;
        hooks.onHandoff(_ctx!.nextId);
      }
      await decks.retireStandby();
      await decks.settleActive(resetSpeed: !easing);
    } finally {
      _busy = false;
    }
    _recordTrace(completed: completed);
    _setUpcoming(null);
    final level = _level;
    _phase = TransitionPhase.idle;
    _blockedPair = null;
    _blockedSong = null;
    _atEndPair = null;
    _legacyAtEnd = false;
    _legacyWhy = null;
    _plan = null;
    _lock = null;
    _publish(phase: TransitionPhase.idle);
    hooks.onSettled(completed: completed || handed);
    if (easing) _easeRateBack(rate);
    if (completed && level.incomingDb < 0) _startRelease(level);
    poke();
  }

  /// Keeps the incoming song on the beat: see PhaseLock.
  void _holdBeat(int now, int outPos, int inPos) {
    final lock = _lock;
    if (lock == null || lock.released) return;
    final next = lock.update(wallMs: now, outPosMs: outPos, inPosMs: inPos);
    if (next == null) return;
    _incomingRate = _rate * next;
    unawaited((_handedOff
            ? decks.setActiveRate(_incomingRate)
            : decks.setStandbyRate(_incomingRate))
        .catchError((Object _) {}));
  }

  // ── Release ───────────────────────────────────────────────────────────────

  /// A song that had to be held down to blend with a quieter one climbs back to
  /// its own level, over [LevelPlan.releaseMs], once it is playing alone.
  void _startRelease(LevelPlan level) {
    _releasing = level;
    _releaseStartedAt = _nowMs();
    decks.setGains(active: level.incomingGain, standby: 0.0);
    if (!autoSchedule) return; // tests step it by hand
    _releaseTimer?.cancel();
    _releaseTimer = Timer.periodic(
        const Duration(milliseconds: 100), (_) => releaseStep());
  }

  /// One step of the climb. Public so tests can drive it.
  void releaseStep() {
    final level = _releasing;
    if (level == null) return;
    final done = ((_nowMs() - _releaseStartedAt) / level.releaseMs).clamp(0.0, 1.0);
    final g = mixGains(1.0, level: level, incomingRelease: done).incoming;
    decks.setGains(active: g, standby: 0.0);
    if (done >= 1.0) _endRelease();
  }

  void _endRelease() {
    _releasing = null;
    _releaseTimer?.cancel();
    _releaseTimer = null;
  }

  void _cancelRelease() {
    if (_releasing == null) return;
    _endRelease();
    decks.setGains(active: 1.0, standby: 0.0);
  }
  void _recordTrace({required bool completed}) {
    final plan = _plan;
    if (plan == null || _ticks == 0) return;
    final lock = _lock;
    final trace = MixTrace(
      plan: plan,
      level: _level,
      fadeMs: _fadeLen,
      startedLateMs: _startedLateMs,
      completed: completed,
      ticks: _ticks,
      maxTickGapMs: _maxGapMs,
      firstPhaseErrorMs: lock?.firstErrorMs,
      lastPhaseErrorMs: lock?.lastErrorMs,
      peakTrim: lock?.peakTrim ?? 0.0,
      phaseReleased: lock?.released ?? false,
    );
    lastMix.value = trace;
    if (!kReleaseMode) debugPrint('$trace');
  }

  // ── Bail ──────────────────────────────────────────────────────────────────

  Duration? _tickBailing() {
    final t = ((_nowMs() - _bailStartedAt) / bailMs).clamp(0.0, 1.0);
    final a = _bailFromActive + (1.0 - _bailFromActive) * t;
    final s = _bailFromStandby * (1.0 - t);
    _gActive = a;
    _gStandby = s;
    decks.setGains(active: a, standby: s);
    if (t < 1.0) return const Duration(milliseconds: 15);
    unawaited(_endBail());
    return null;
  }

  Future<void> _endBail() async {
    if (_busy) return;
    _busy = true;
    try {
      await decks.retireStandby();
      await decks.settleActive();
    } finally {
      _busy = false;
    }
    _recordTrace(completed: false);
    _setUpcoming(null);
    _phase = TransitionPhase.idle;
    _plan = null;
    _lock = null;
    _publish(phase: TransitionPhase.idle);
    hooks.onSettled(completed: false);
    poke();
  }

  void _abort(String reason) {
    if (kDebugMode) debugPrint('TransitionEngine: abort ($reason)');
    _token++; // abandons an in-flight prepare
    final ctx = _ctx;
    if (reason != 'bail' && ctx != null) {
      // Do not retry the same pair on every tick.
      _block(ctx);
      // The listener's own skip is not a missed mix; a pair that could not be mixed is said once.
      if (reason != 'track-changed') {
        final plan = _plan;
        final why = switch (reason) {
          'arm-failed' => 'incoming_unavailable',
          'too-late' => 'no_time_left',
          _ => reason,
        };
        _logNone(ctx, plan, decks.activePosition.inMilliseconds,
            decks.userSpeed <= 0 ? 1.0 : decks.userSpeed, why);
      }
    }
    _legacyAtEnd = false;
    _phase = TransitionPhase.idle;
    _plan = null;
    _publish(phase: TransitionPhase.idle);
    unawaited(decks.retireStandby());
    hooks.onSettled(completed: false);
    poke();
  }

  // ── Tempo ease-back ───────────────────────────────────────────────────────

  void _easeRateBack(double from) {
    _easeFrom = from;
    _easeK = 0;
    _easing = true;
    if (!autoSchedule) return; // tests step it by hand
    _easeTimer?.cancel();
    _easeTimer = Timer.periodic(
        const Duration(milliseconds: 500), (_) => easeStep());
  }

  /// One half-second of the walk back to the listener's speed. Public so tests
  /// can drive it.
  void easeStep() {
    if (!_easing) return;
    const steps = 12;
    _easeK++;
    final rate = _easeFrom + (1.0 - _easeFrom) * (_easeK / steps);
    unawaited(decks.setActiveRate(_easeK >= steps ? 1.0 : rate));
    if (_easeK >= steps) _endEase();
  }

  void _endEase() {
    _easing = false;
    _easeTimer?.cancel();
    _easeTimer = null;
  }

  void _cancelEase({required bool reset}) {
    if (!_easing) return;
    _endEase();
    if (reset) unawaited(decks.setActiveRate(1.0));
  }
  // ── Sleep fade ────────────────────────────────────────────────────────────

  void _beginSleepFade({required bool byPosition, required int lengthMs}) {
    _phase = TransitionPhase.sleepFade;
    _sleepByPosition = byPosition;
    _sleepLen = math.max(500, lengthMs);
    _sleepStartedAt = _nowMs();
    _sleepStartPos = decks.activePosition.inMilliseconds;
    _publish(phase: TransitionPhase.sleepFade);
    _reschedule(const Duration(milliseconds: 1));
  }

  Duration? _tickSleepFade() {
    final p = _sleepByPosition
        ? (decks.activePosition.inMilliseconds - _sleepStartPos) / _sleepLen
        : (_nowMs() - _sleepStartedAt) / _sleepLen;
    final g = fallGain(p.clamp(0.0, 1.0));
    decks.setGains(active: g, standby: 0.0);
    if (p < 1.0) return const Duration(milliseconds: fadeTickMs);
    _phase = TransitionPhase.idle;
    _publish(phase: TransitionPhase.idle);
    hooks.onSleepFadeDone();
    return null;
  }

  void _cancelSleepFade() {
    if (_phase != TransitionPhase.sleepFade) return;
    _phase = TransitionPhase.idle;
    decks.setGains(active: 1.0, standby: 0.0);
    _publish(phase: TransitionPhase.idle);
    poke();
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  void _publish({required TransitionPhase phase, double progress = 0.0}) {
    if (_disposed) return;
    final ctx = _ctx;
    ui.value = phase == TransitionPhase.idle || phase == TransitionPhase.sleepFade
        ? TransitionUiState(phase: phase)
        : TransitionUiState(
            phase: phase,
            progress: progress,
            outgoingId: ctx?.currentId,
            incomingId: ctx?.nextId,
            isMix: _nativeRun ? _nIsMix : (_plan?.isMix ?? false),
            handedOff: _handedOff,
            spanMs: phase == TransitionPhase.fading
                ? (_fadeLen / (decks.userSpeed <= 0 ? 1.0 : decks.userSpeed))
                    .round()
                : 0,
            handoffProgress: _nativeRun ? _nHandoffP : handoffAt,
            outgoingGone: _nativeRun && _nGone,
          );
  }
  // -- Native mix (AutoMix v2, kAutomixNative) -----------------------------------------------------
  //
  // With the native mixer on, the renderer inside the audio sink does the mixing, sample-exact, and
  // this engine does not touch a volume or a deck: it ARMS ~30 s before the takeover (the native
  // side decodes the incoming region and the next window item becomes ClippingAudioSource(B, start:
  // resumeMs)), WATCHES (the sink's events say when the mix started, handed off, ended or was
  // abandoned) and keeps the UI's progress/handoff stream the legacy engine always produced, from
  // the same source: player positions. Any refusal, failure or abort hands the pair back to the
  // legacy engine; a user's skip or seek abandons the mix like it abandons a legacy one.

  /// Arm this long (wall clock) before the takeover. The region decode has [NativeMixer.armBudgetMs] and a
  /// refusal must leave the legacy engine its 4 s of arming time, so this is generous.
  static const int nativeArmLeadMs = 30000;

  /// When a song's analysis is not in yet the plan would be a plain fade; wait for it until this
  /// close to the takeover: early enough that an arm attempt ([nativeArmBudgetMs]) still ends by
  /// [nativeDecideByMs].
  static const int nativeAnalysisWaitMs = nativeDecideByMs + nativeArmBudgetMs;

  /// THE NATIVE PATH DECIDES EARLY ENOUGH FOR THE LEGACY ENGINE TO HAVE THE PAIR: this long before
  /// the takeover it has armed, or has given the pair up (the file is not whole, the arm is not
  /// done). The legacy engine starts its own arm [armLeadMs] before the same start (both use the
  /// native plan's placement, see [MixPlanner.fromMix]) and is given [legacyArmBudgetMs] to load the
  /// incoming song. The engine looks every [nativeTickMs], hence one tick of slack. A pair first
  /// seen later than this has nothing better to wait for than the old limits ([nativeNoFileMs],
  /// [nativeArmBudgetMs]).
  static const int nativeDecideByMs = armLeadMs + legacyArmBudgetMs + nativeTickMs;

  /// An arm attempt (file lookup, region decode, the window clip) that starts too late to end by
  /// [nativeDecideByMs] is given this long. (3 s was less than a 24 s mix took on a OnePlus 13R: 4.7 s.)
  static const int nativeArmBudgetMs = 6000;

  /// Less than this before the takeover there is no time to arm: the legacy engine takes the pair.
  static const int nativeMinArmMs = 2500;
  static const int nativeTickMs = 250;

  /// The sink did not start the mix this long after the planned takeover: give up on it.
  static const int nativeStartGraceMs = 1500;

  StreamSubscription<NativeMixEvent>? _nativeSub;
  bool _nativeRun = false; // the mix in flight (arming or fading) is a native one
  MixPlan? _nPlan;
  double _nHandoffP = handoffAt; // the progress at which this mix handed off
  bool _nGone = false; // the outgoing song is inaudible
  double _nQuietMs = 0; // mix time from which it is
  NativeArmResult? _nResult;
  bool _nArmed = false;
  bool _nStarted = false;
  bool _nHandoffEvent = false;
  bool _nEnded = false; // the sink said done or aborted
  bool _nCompleted = false;
  String? _nReason;
  bool _nIsMix = false;
  String? _nBlockedPair; // the native mixer refused this pair: the legacy engine does it
  int _nArmDueMs = 0; // the attempt in flight is refused when less than this is left to the takeover
  int _nLeadMs = 0; // the time the native decision had: takeover minus the moment it was armed
  /// How long the mix in flight has been PLAYING (a paused player does not play it: a pause, a call,
  /// the headphones coming out). The guard against a lost end event counts this, not wall time.
  int _nPlayedMs = 0;

  /// The outgoing song's length, noted when its mix begins (the player may be past it when the mix ends).
  int _nOutDurMs = 0;

  /// The incoming song starts downloading this long before the takeover (the audio proxy fetches it
  /// whole, as it would for the player, instead of when ExoPlayer prepares the next item). Started a
  /// minute ahead, 3 of 7 pairs were not whole in time (device run 2); the cause is unconfirmed (host
  /// throttling of a plain download is the guess), so the lead is doubled.
  static const int nativePrefetchLeadMs = 120000;

  /// Still waiting for the incoming song's file this close to the takeover: refused as
  /// `b_not_cached`, and the legacy engine has the pair. Only for a pair first seen too late to
  /// wait until [nativeDecideByMs] (see [_fileGiveUpMs]); the legacy engine's own arming lead is 4 s.
  static const int nativeNoFileMs = 3000;

  /// How close to the takeover a download that is still running is given up on, for a pair that
  /// was first seen with [firstSeenMs] left: [nativeDecideByMs], unless that leaves no time to wait.
  static int _fileGiveUpMs(int firstSeenMs) =>
      firstSeenMs > nativeAnalysisWaitMs ? nativeDecideByMs : nativeNoFileMs;

  /// A wait of [ms] milliseconds (the one place the native path spells a Duration out).
  static Duration _ms(int ms) => Duration(milliseconds: ms);

  // The prefetch of the incoming song: for which pair, whether it is still running, and how it went
  // (the status and duration the AUTOMIX line reports).
  String? _nPrefetchPair;
  bool _nPrefetching = false;
  String _nPrefetchStatus = 'none';
  int _nPrefetchStartedAt = 0;
  int _nPrefetchMs = 0;
  int _nPrefetchFirstSeenMs = 0; // wall ms to the takeover when the prefetch began

  // The head of the incoming song (AM4-A R1): a native mix needs only the first ~45 s of it as a file
  // (`NativeHeadPort`), because after the splice the player streams the rest from a clipped item.
  String? _nHeadFile; // the head file of [_nPrefetchPair]
  int _nHeadCoverMs = 0; // how much of the song it holds
  NativeFetch? _nFetch; // what the fetch of [_nPrefetchPair] did (the log's fetch= field)
  String? _nFullPair; // the pair whose head could not be used: its whole file is fetched, as before
  int _nPrefetchTries = 0; // head fetches of [_nPrefetchPair] that ran out of time
  String _nPath = 'none'; // which path the arm of the pair took: head, file or fallback
  int _nAnalysisLeadMs = -1; // wall ms before the takeover when both analyses were first seen (for the log)
  String? _nAnalysisLeadPair;

  // The last seek, as far as the engine can tell (the log's seekedMs= field): bail() and a jump of
  // the playhead that the clock does not explain.
  int _seekAt = -1;
  int _seenPos = -1;
  int _seenAt = 0;

  // Decision log bookkeeping: one arm line and one mix line per attempt, one refusal line per
  // pair and reason for a pair that never got as far as an attempt.
  bool _nAttemptLogged = false;
  bool _nOutcomeLogged = false;
  String? _nIdleLogged;
  String? _nSongId; // the playing song the bookkeeping above belongs to

  // ignore: avoid_print
  static void _printDecision(String line) => print(line);

  bool get _nativeOn => native != null && native!.enabled;

  /// The native mixer's share of an idle tick: when to look again, or null when this pair is not
  /// the native mixer's (the legacy engine carries on with it). Called only where the legacy plan
  /// says the songs are mixed at all, so a gapless pair or a repeat-one song never gets here.
  Duration? _nativeIdle(TransitionContext ctx, int durMs, int pos, double speed) {
    final pair = '${ctx.currentId}>${ctx.nextId}';
    if (_nSongId != ctx.currentId) {
      // A new song: what was decided about earlier pairs (a refusal, a line already written) must
      // not silence the same pair when it comes round again.
      _nSongId = ctx.currentId;
      _nBlockedPair = null;
      _nIdleLogged = null;
      _nPrefetchPair = null;
      _nPrefetching = false;
      _nHeadFile = null;
      _nFetch = null;
      _nFullPair = null;
      _nPrefetchTries = 0;
      _nPath = 'none';
      _nAnalysisLeadMs = -1;
      _nAnalysisLeadPair = null;
      _seekAt = -1;
      _legacyWhy = null;
    }
    if (_nBlockedPair == pair) return null;
    final outgoing = _outgoingFor(ctx.currentId, durMs);
    final incoming = _incomingFor(ctx.nextId, ctx.nextDurationMs);
    final plan = _nativePlanner(MixPlanRequest(
      request: _planRequestFor(ctx, durMs, outgoing, incoming),
      outId: ctx.currentId,
      inId: ctx.nextId,
    ));
    if (plan == null || plan.type == MixType.gapless) {
      _legacyWhy = 'gapless';
      _logIdleRefusal(pair, ctx, 'gapless', MixType.gapless);
      return null;
    }

    final remaining = ((plan.takeoverMs - pos) / speed).round();
    if (outgoing != null && incoming != null && _nAnalysisLeadPair != pair) {
      _nAnalysisLeadPair = pair;
      _nAnalysisLeadMs = remaining;
    }
    // Not enough time left to arm at all: the legacy engine takes the pair.
    if (remaining < nativeMinArmMs) {
      _nativeBlock(ctx, plan, 'too_late');
      return null;
    }
    // The incoming song's first seconds (a head file, `NativeHeadPort`) are fetched as soon as the
    // playing song has played for [analysisDelay], or at once after a seek: a few hundred KB with
    // Range requests, so the time they take no longer depends on how far from the end the song is.
    // Without the head path the whole song is fetched well ahead: ExoPlayer would only start on it
    // when it prepares the next item, too late for the arm (the region decoder reads a file).
    if (_headMode(pair)) {
      final waitMs = analysisDelay.inMilliseconds - pos;
      if (waitMs > 0 && durMs - analysisDelay.inMilliseconds >= analysisMinLead.inMilliseconds) {
        return _ms((waitMs / speed).ceil().clamp(250, 30000));
      }
    } else if (remaining > nativePrefetchLeadMs) {
      return _ms((remaining - nativePrefetchLeadMs).clamp(250, 30000));
    }
    _nativePrefetch(ctx, remaining);
    // Both songs measured by the time we arm, or as close to the takeover as is safe: the plan is
    // made once, and a plan made without the analysis is a plain fade.
    final measured = outgoing != null && incoming != null;
    final lead = settings.isAutomix && !measured ? nativeAnalysisWaitMs : nativeArmLeadMs;
    if (remaining > lead) {
      return _ms((remaining - lead).clamp(250, 30000));
    }
    if (_nPrefetchPair == pair && _nPrefetching) {
      // The file is still arriving. The finished download ticks the engine; at the last moment
      // that leaves the legacy engine its time, the pair is given up.
      if (remaining < _fileGiveUpMs(_nPrefetchFirstSeenMs)) {
        _nativeBlock(ctx, plan, 'b_not_cached');
        return null;
      }
      return _ms(nativeTickMs);
    }
    _startNativeArming(ctx, plan);
    return _ms(nativeTickMs);
  }

  /// Starts making the incoming song a complete file, once per pair. When it lands the engine is
  /// ticked (it may be the moment to arm) and the song's analysis is asked for again: the locator
  /// now finds the cache file instead of a stream. The download may take until [nativeDecideByMs]
  /// before the takeover; what it came to is in the AUTOMIX line ([_prefetchTag]).
  void _nativePrefetch(TransitionContext ctx, int remainingMs) {
    final pair = '${ctx.currentId}>${ctx.nextId}';
    if (_nPrefetchPair == pair) return;
    _nPrefetchPair = pair;
    _nPrefetching = true;
    _nPrefetchStatus = 'started';
    _nPrefetchStartedAt = _nowMs();
    _nPrefetchMs = 0;
    _nPrefetchFirstSeenMs = remainingMs;
    final next = ctx.nextId;
    final nextDurationMs = ctx.nextDurationMs;
    _nHeadFile = null;
    _nFetch = null;
    final headPort = _headMode(pair) ? native as NativeHeadPort : null;
    final wait = math.max(5000, remainingMs - _fileGiveUpMs(remainingMs));
    final fetch = headPort != null
        ? headPort.prefetchHead(next, wantMs: kHeadMs, timeout: _ms(math.min(headFetchTimeoutMs, wait)))
        : native!.prefetchIncoming(next, timeout: _ms(wait));
    unawaited(fetch
        .then<NativePrefetch>((r) => r, onError: (Object _) => const NativePrefetch(null, 'error'))
        .then((r) {
      if (_disposed || _nPrefetchPair != pair) return;
      _nPrefetching = false;
      _nPrefetchMs = _nowMs() - _nPrefetchStartedAt;
      _nFetch = r.fetch;
      _nPrefetchStatus = r.file != null
          ? (r.why == 'cached' ? 'cached' : 'done')
          : (r.why == 'unregistered' ? 'unregistered' : 'failed(${r.why})');
      final isHead = r.file != null && r.fetch != null && r.fetch!.isHead;
      if (isHead) {
        _nHeadFile = r.file;
        _nHeadCoverMs = r.fetch!.coverMs;
      } else if (r.file != null && hooks.analysisFor(next, nextDurationMs) == null) {
        hooks.requestAnalysis(next);
      }
      if (headPort != null && r.file == null) {
        if (r.why == 'no_range' || r.why == 'failed') {
          // The host will not do ranges (or this one failed): the song is fetched whole, as before.
          _nFullPair = pair;
          _nPrefetchPair = null;
        } else if (r.why == 'timeout' && _nPrefetchMs >= 5000 && _nPrefetchTries < 1) {
          // The fetch itself goes on in the proxy; asking again joins it, or starts over.
          _nPrefetchTries++;
          _nPrefetchPair = null;
        }
      }
      if (_phase == TransitionPhase.idle) tick();
    }));
  }

  /// A head fetch is given up after this long (its 1 MB is a few seconds on any link that can play the song).
  static const int headFetchTimeoutMs = 40000;

  /// The head must cover the region plus this much (the container's own boundaries).
  static const int headMarginMs = 1000;

  /// This pair is carried by a head file (the port can) rather than the whole song.
  bool _headMode(String pair) => native is NativeHeadPort && _nFullPair != pair;

  /// `prefetch=<none|started|cached|done|unregistered|failed(<why>)> prefetchMs=<ms>` for [pair]:
  /// how the incoming song's download stands (it may still be running) and how long it ran.
  String _prefetchTag(String pair) {
    if (_nPrefetchPair != pair) return 'prefetch=none fetch=none';
    final ms = _nPrefetching ? _nowMs() - _nPrefetchStartedAt : _nPrefetchMs;
    final f = _nFetch;
    return 'prefetch=$_nPrefetchStatus prefetchMs=$ms ${f == null ? 'fetch=none' : f.tag}';
  }

  /// The fields every AUTOMIX line ends with, `path= src= conf= key= cue= analysisLeadMs= seekedMs=`:
  /// which way the mix was fed (head, file, fallback, none), where each song's beat grid came from
  /// (bt, dsp, region, none; outgoing first), how far it can be trusted, the key, whether the outgoing
  /// song has a mix-out cue (y or n), how long before the takeover both analyses were in (-1: not yet),
  /// and how long ago the listener last sought (-1: not in this song).
  String _decisionTag(TransitionContext ctx) {
    final durMs = decks.activeDuration?.inMilliseconds ?? 0;
    final out = _outgoingFor(ctx.currentId, durMs);
    final inc = _incomingFor(ctx.nextId, ctx.nextDurationMs);
    String conf(TrackAnalysis? a) => a == null ? '-' : a.beatConfidence.toStringAsFixed(2);
    String key(TrackAnalysis? a) => a == null || a.key.isEmpty ? '-' : a.key;
    String src(TrackAnalysis? a) => a == null ? 'none' : a.src;
    final path = _nFullPair == '${ctx.currentId}>${ctx.nextId}' && _nPath == 'file' ? 'fallback' : _nPath;
    return 'path=$path src=${src(out)}/${src(inc)} conf=${conf(out)}/${conf(inc)} key=${key(out)}/${key(inc)} '
        'cue=${out != null && out.mixOutMs > 0 ? 'y' : 'n'} analysisLeadMs=$_nAnalysisLeadMs '
        'seekedMs=${_seekAt < 0 ? -1 : _nowMs() - _seekAt}';
  }

  /// ` noB=<why>` when the plan is not beat-matched and the planner can say why (no analysis, a
  /// grid it does not trust, tempos too far apart...): nothing otherwise.
  String _noBTag(TransitionContext ctx, MixType? type) {
    if (type == null || type == MixType.beat || type == MixType.gapless) return '';
    final durMs = decks.activeDuration?.inMilliseconds ?? 0;
    final why = MixPlanner.beatRefusal(MixPlanRequest(
      request: _planRequestFor(ctx, durMs, _outgoingFor(ctx.currentId, durMs),
          _incomingFor(ctx.nextId, ctx.nextDurationMs)),
      outId: ctx.currentId,
      inId: ctx.nextId,
    ));
    return why.isEmpty ? '' : ' noB=$why';
  }

  /// The native mixer will not do this pair (the legacy engine does): said once, never retried.
  void _nativeBlock(TransitionContext ctx, MixPlan plan, String reason) {
    _nBlockedPair = '${ctx.currentId}>${ctx.nextId}';
    _legacyWhy = reason;
    _logIdleRefusal(_nBlockedPair!, ctx, reason, plan.type);
  }

  // -- The decision log ------------------------------------------------------------------------------
  //
  // Profile and release builds strip debugPrint, so what the native path decided could not be seen
  // on a phone. With the native path on, every arm attempt leaves ONE line in all build modes:
  //
  //   AUTOMIX arm <outId>-><inId> result=<armed|refused> reason=<why> type=<G|B|X> planMs=<ms>
  //       prefetch=<none|started|cached|done|unregistered|failed(<why>)> prefetchMs=<ms> [noB=<why>]
  //
  // planMs is how long the attempt took (0 for a pair refused before it was tried), prefetch is
  // how the incoming song's download stood when the line was written and prefetchMs how long it
  // had run, noB (only when the plan is not beat-matched) is what kept the pair from being B, and the
  // mix's own outcome follows as AUTOMIX mix <outId>-><inId> result=<done|aborted> reason=<why>.
  // Nothing is logged without a native port.

  void _logLine(String line) {
    if (native == null || _disposed) return;
    _decisionLog(line);
  }

  /// A refusal before an attempt began, once per pair and reason.
  void _logIdleRefusal(String pair, TransitionContext ctx, String reason, MixType type) {
    final key = '$pair|$reason';
    if (_nIdleLogged == key) return;
    _nIdleLogged = key;
    _logLine('AUTOMIX arm ${ctx.currentId}->${ctx.nextId} result=refused reason=$reason '
        'type=${type.code} planMs=0 ${_prefetchTag(pair)}${_noBTag(ctx, type)} ${_decisionTag(ctx)}');
  }

  /// The outcome of the attempt in flight, once.
  void _logArm({required bool armed, required String reason}) {
    if (_nAttemptLogged) return;
    final ctx = _ctx;
    if (ctx == null) return;
    _nAttemptLogged = true;
    final pair = '${ctx.currentId}>${ctx.nextId}';
    _logLine('AUTOMIX arm ${ctx.currentId}->${ctx.nextId} result=${armed ? 'armed' : 'refused'} '
        'reason=$reason type=${_nPlan?.type.code ?? '?'} planMs=${_nowMs() - _armedAt} '
        '${_prefetchTag(pair)}${_noBTag(ctx, _nPlan?.type)} ${_decisionTag(ctx)}');
  }

  /// What became of an armed mix, once.
  void _logMix({required bool done, required String reason}) {
    if (_nOutcomeLogged) return;
    final ctx = _ctx;
    if (ctx == null) return;
    _nOutcomeLogged = true;
    _logLine('AUTOMIX mix ${ctx.currentId}->${ctx.nextId} result=${done ? 'done' : 'aborted'} '
        'reason=$reason type=${_nPlan?.type.code ?? '?'}');
  }

  void _startNativeArming(TransitionContext ctx, MixPlan plan) {
    _cancelEase(reset: true);
    final pos0 = decks.activePosition.inMilliseconds;
    final speed0 = decks.userSpeed <= 0 ? 1.0 : decks.userSpeed;
    final left0 = ((plan.takeoverMs - pos0) / speed0).round();
    // Over by [nativeDecideByMs] when there is time for that; else it gets [nativeArmBudgetMs],
    // but never past [nativeMinArmMs] before the takeover.
    _nArmDueMs = left0 > nativeDecideByMs + nativeArmBudgetMs
        ? nativeDecideByMs
        : math.max(nativeMinArmMs, left0 - nativeArmBudgetMs);
    _phase = TransitionPhase.arming;
    _nativeRun = true;
    _ctx = ctx;
    _plan = null;
    _nPlan = plan;
    _nResult = null;
    _nArmed = false;
    _nStarted = false;
    _nHandoffEvent = false;
    _nEnded = false;
    _nCompleted = false;
    _nReason = null;
    _nIsMix = plan.type == MixType.beat || (upcoming.value?.isMix ?? false);
    _handedOff = false;
    nativeHandoff.value = null;
    _lastP = 0.0;
    _armedAt = _nowMs();
    _nAttemptLogged = false;
    _nOutcomeLogged = false;
    final token = ++_token;
    _publish(phase: TransitionPhase.arming);
    unawaited(_nativePrepare(token, ctx, plan));
  }

  Future<void> _nativePrepare(int token, TransitionContext ctx, MixPlan unfiled) async {
    final port = native!;
    try {
      final pair = '${ctx.currentId}>${ctx.nextId}';
      final whole = await port.incomingFile(ctx.nextId);
      if (token != _token) return;
      // A complete file is always preferred; failing that, the head file of the pair (when the port has one).
      final haveWhole = whole != null && whole.isNotEmpty;
      final headPort = port is NativeHeadPort ? port as NativeHeadPort : null;
      final head = !haveWhole && headPort != null && _nPrefetchPair == pair ? _nHeadFile : null;
      if (!haveWhole && head == null) return _nativeRefused(token, 'b_not_cached');
      final file = haveWhole ? whole : head!;
      _nPath = head != null ? 'head' : 'file';
      final session = port.sessionId;
      if (session == null) return _nativeRefused(token, 'no-session');
      // The same plan, now knowing the file.
      final plan = _nativePlanner(MixPlanRequest(
        request: _planRequestFor(
            ctx,
            decks.activeDuration?.inMilliseconds ?? 0,
            _outgoingFor(ctx.currentId, decks.activeDuration?.inMilliseconds ?? 0),
            _incomingFor(ctx.nextId, ctx.nextDurationMs)),
        outId: ctx.currentId,
        inId: ctx.nextId,
        inFile: file,
      ));
      if (plan == null || plan.type == MixType.gapless || !plan.isValid) {
        return _nativeRefused(token, 'no-plan');
      }
      if (head != null &&
          _nHeadCoverMs < plan.cueMs + NativeMixer.regionMsFor(plan) + headMarginMs) {
        // The mix reaches past what was fetched: said now, while the legacy engine has its time.
        return _nativeRefused(token, 'b_short');
      }
      final armed = head != null
          ? await headPort!.armFromHead(plan, sessionId: session, headFile: head)
          : await port.arm(plan, sessionId: session, inFile: file);
      if (token != _token) {
        if (armed != null) unawaited(port.abort(sessionId: session, reason: 'superseded'));
        return;
      }
      if (armed == null) {
        final why = port.lastArmFailure ?? 'arm';
        // The platform could not read the head (a truncated container): the whole file is fetched and
        // the pair tried again with it, instead of giving the pair up.
        if (head != null && why == 'decode') return _nativeHeadFallback(token, why);
        return _nativeRefused(token, why);
      }
      final start = Duration(microseconds: (armed.resumeMs * 1000).round());
      final clipped = head != null
          ? await headPort!.clipNextFromStream(nextId: ctx.nextId, start: start)
          : await port.clipNext(nextId: ctx.nextId, file: file, start: start);
      if (token != _token) {
        unawaited(port.abort(sessionId: session, reason: 'superseded'));
        unawaited(port.restoreNext());
        return;
      }
      if (!clipped) return _nativeRefused(token, 'window');
      _nPlan = plan;
      _nResult = armed;
      _nArmed = true;
      _nIsMix = plan.type == MixType.beat || (upcoming.value?.isMix ?? false);
      _logArm(armed: true, reason: 'ok');
      final speed = decks.userSpeed <= 0 ? 1.0 : decks.userSpeed;
      _nLeadMs = ((plan.takeoverMs - decks.activePosition.inMilliseconds) / speed).round();
      if (kDebugMode) debugPrint('TransitionEngine: native mix armed: $plan -> $armed');
    } catch (e) {
      if (kDebugMode) debugPrint('TransitionEngine: native arming failed: $e');
      _nativeRefused(token, 'error');
    }
  }

  /// The head file could not be decoded: undo the attempt but do not give the pair up; its whole file
  /// is fetched the way it was before head files, and the pair armed with that.
  void _nativeHeadFallback(int token, String reason) {
    if (token != _token) return;
    _logArm(armed: false, reason: '${reason}_head');
    if (kDebugMode) debugPrint('TransitionEngine: native head file unreadable ($reason), fetching the whole song');
    final ctx = _ctx;
    if (ctx != null) {
      _nFullPair = '${ctx.currentId}>${ctx.nextId}';
      _nPrefetchPair = null;
      _nPrefetching = false;
      _nHeadFile = null;
      _nFetch = null;
    }
    _token++;
    final port = native;
    final session = port?.sessionId;
    if (port != null) {
      if (session != null) unawaited(port.abort(sessionId: session, reason: 'refused'));
      unawaited(port.restoreNext());
    }
    _endNativeRun(completed: false);
    poke();
  }

  /// The native mixer cannot do this pair: undo what was done and let the legacy engine have it.
  void _nativeRefused(int token, String reason) {
    if (token != _token) return;
    if (_nArmed) {
      _logMix(done: false, reason: reason);
    } else {
      _logArm(armed: false, reason: reason);
    }
    if (kDebugMode) debugPrint('TransitionEngine: native mix refused ($reason), legacy engine takes the pair');
    final ctx = _ctx;
    if (ctx != null) _nBlockedPair = '${ctx.currentId}>${ctx.nextId}';
    _legacyWhy = reason;
    _token++;
    final port = native;
    final session = port?.sessionId;
    if (port != null) {
      if (session != null) unawaited(port.abort(sessionId: session, reason: 'refused'));
      unawaited(port.restoreNext());
    }
    _endNativeRun(completed: false);
    poke();
  }

  Duration? _tickNativeArming() {
    final ctx = _ctx;
    final plan = _nPlan;
    if (ctx == null || plan == null) {
      _endNativeRun(completed: false);
      return null;
    }
    final now = hooks.context();
    if (decks.currentId != ctx.currentId || now == null || now.nextId != ctx.nextId) {
      // The song changed, or the queue was edited under the armed mix (plan risk R12): take it
      // back and put the next item as it was; the next idle tick plans the new pair.
      _nativeBail();
      unawaited(native?.restoreNext());
      return null;
    }
    if (_nStarted) {
      _startNativeFade();
      return _ms(fadeTickMs);
    }
    if (_nEnded) {
      // Abandoned before it began (the sink refused the takeover as late, the stream changed...).
      final reason = _nReason ?? 'aborted';
      _logMix(done: false, reason: reason);
      if (kDebugMode) debugPrint('TransitionEngine: native mix aborted before it started ($reason)');
      _nBlockedPair = '${ctx.currentId}>${ctx.nextId}';
      _legacyWhy = reason;
      unawaited(native?.restoreNext());
      _endNativeRun(completed: false);
      poke();
      return null;
    }
    if (!_nArmed) {
      // An attempt that began early must be over by [nativeDecideByMs] so the legacy engine has
      // its time; one that began late is given [nativeArmBudgetMs]; none outlives the takeover
      // by being slower than [nativeMinArmMs] allows. (12 s of wall clock is the paused-player
      // backstop, as before.)
      final speed = decks.userSpeed <= 0 ? 1.0 : decks.userSpeed;
      final left = ((plan.takeoverMs - decks.activePosition.inMilliseconds) / speed).round();
      if (left < _nArmDueMs || _nowMs() - _armedAt > 12000) {
        _nativeRefused(_token, 'arm-timeout');
        return null;
      }
      return _ms(nativeTickMs);
    }
    final pos = decks.activePosition.inMilliseconds;
    if (pos > plan.takeoverMs + nativeStartGraceMs) {
      // Armed, and the takeover has come and gone: the sink is not going to mix.
      _nativeRefused(_token, 'no-start');
      return null;
    }
    return _ms(nativeTickMs);
  }

  void _startNativeFade() {
    final plan = _nPlan!;
    final pos = decks.activePosition.inMilliseconds;
    _cancelRelease();
    _fadeStartPos = plan.takeoverMs;
    _nOutDurMs = decks.activeDuration?.inMilliseconds ?? 0;
    final overlap = plan.outGain.isNotEmpty ? plan.outGain.endMs : plan.mixEndMs;
    _fadeLen = math.max(1000, overlap.round());
    _nQuietMs = _outgoingQuietMs(plan);
    _nGone = false;
    _nHandoffP = handoffAt;
    _handedOff = false;
    _lastP = 0.0;
    _startedLateMs = math.max(0, pos - plan.takeoverMs);
    _ticks = 0;
    _maxGapMs = 0;
    _lastTickAt = _nowMs();
    _nPlayedMs = 0;
    final ctx = _ctx;
    if (ctx != null) {
      _logPairLine(ctx,
          engine: 'native',
          type: plan.type.code,
          startMs: plan.takeoverMs,
          endMs: plan.outEndMs ?? plan.takeoverMs + overlap.round(),
          leadMs: _nLeadMs,
          reason: 'ok');
    }
    _skipLogged = null;
    _phase = TransitionPhase.fading;
    _publish(phase: TransitionPhase.fading, progress: 0);
  }

  /// -55 dB as a gain: under this the outgoing song is not heard.
  static final double _inaudibleGain = math.pow(10, -55 / 20).toDouble();

  /// The mix time from which the outgoing song is gone: where its gain has dropped under -55 dB for
  /// good, or, when it feeds an echo that rings on after it, the end of the mix.
  static double _outgoingQuietMs(MixPlan plan) {
    final end = plan.mixEndMs;
    final gain = plan.outGain;
    if (plan.echoMs > 0 && plan.outEcho.isNotEmpty) return end;
    if (gain.isEmpty || gain.points.last.value > _inaudibleGain) return end;
    var i = gain.points.length - 1;
    while (i > 0 && gain.points[i - 1].value <= _inaudibleGain) {
      i--;
    }
    if (i == 0) return 0;
    var lo = gain.points[i - 1].tMs;
    var hi = gain.points[i].tMs;
    while (hi - lo > 1) {
      final mid = (lo + hi) / 2;
      if (gain.valueAt(mid) > _inaudibleGain) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return math.min(hi, end);
  }

  Duration? _tickNativeFading() {
    if (_nEnded) {
      unawaited(_nativeFinish());
      return null;
    }
    final plan = _nPlan;
    if (plan == null) {
      _endNativeRun(completed: false);
      return null;
    }
    final now = _nowMs();
    final pos = _nativeMixPos(plan);
    // The same number the legacy engine publishes: how far the outgoing song has come through
    // the overlap, from where the player is (so a pause freezes it, and a stall cannot run it on).
    final p = math.max(_lastP, ((pos - _fadeStartPos) / _fadeLen).clamp(0.0, 1.0));
    _lastP = p;
    // The plan says where the session moves over (the bass swap's downbeat); half when it says nothing.
    final handoffMs = plan.handoffMs > 0 ? math.min(plan.handoffMs, _fadeLen) : _fadeLen * handoffAt;
    if (!_handedOff && (pos - _fadeStartPos >= handoffMs || _nHandoffEvent)) {
      _handedOff = true;
      _nHandoffP = p;
      _setUpcoming(null); // it described the song that has just left
      _publishNativeHandoff();
    }
    _nGone = _nGone || pos - _fadeStartPos >= _nQuietMs;
    _publish(phase: TransitionPhase.fading, progress: p);
    if (_ticks > 0) {
      _maxGapMs = math.max(_maxGapMs, now - _lastTickAt);
      if (decks.activePlaying) _nPlayedMs += now - _lastTickAt;
    }
    _lastTickAt = now;
    _ticks++;
    // The sink always ends a mix with done or aborted; this is the guard against an event lost. It counts
    // the time the mix has been playing: a pause in the middle of the overlap (audio focus lost, the
    // headphones pulled out) freezes the render in the sink and must not look like a lost event, or the
    // window's clipped next item is put back under a mix that goes on when playback resumes.
    final speed = decks.userSpeed <= 0 ? 1.0 : decks.userSpeed;
    if (_nPlayedMs > (plan.mixMs / speed).round() + 20000) {
      _nEnded = true;
      _nCompleted = false;
      _nReason = 'no-end-event';
    }
    return _ms(fadeTickMs);
  }

  /// Where the mix is, on the outgoing song's clock. A mix can outlast that song's file: the player is on
  /// the incoming item then, whose clock starts at the resume point.
  int _nativeMixPos(MixPlan plan) {
    final pos = decks.activePosition.inMilliseconds;
    final armed = _nResult;
    final ctx = _ctx;
    if (armed == null || ctx == null || _nOutDurMs <= 0 || decks.currentId != ctx.nextId) return pos;
    return _nOutDurMs + pos - armed.resumeMs.round();
  }

  /// Tells the app the session is on the incoming song now (see [nativeHandoff]).
  void _publishNativeHandoff() {
    final ctx = _ctx;
    final plan = _nPlan;
    if (ctx == null || plan == null) return;
    final armed = _nResult;
    final mixMs = armed != null && armed.mixMs > 0 ? armed.mixMs : plan.mixMs;
    nativeHandoff.value = NativeHandoff(
      outgoingId: ctx.currentId,
      incomingId: ctx.nextId,
      takeoverMs: plan.takeoverMs,
      cueMs: plan.cueMs,
      resumeMs: armed?.resumeMs.round() ?? plan.cueMs + plan.inRate.integralTo(mixMs.toDouble(), whenEmpty: 1).round(),
      mixMs: mixMs,
      incomingDurationMs: ctx.nextDurationMs,
      outgoingDurationMs: _nOutDurMs,
      inRate: plan.inRate,
    );
  }

  Future<void> _nativeFinish() async {
    final completed = _nCompleted;
    _logMix(done: completed, reason: completed ? 'ok' : (_nReason ?? 'aborted'));
    if (kDebugMode) debugPrint('TransitionEngine: native mix ${completed ? 'done' : 'aborted ($_nReason)'}');
    _recordNativeTrace(completed: completed);
    final settledCtx = _ctx;
    if (settledCtx != null && (completed || _handedOff)) {
      // The pair is over: the UI is on the incoming song (or past the halfway where it switches). The
      // player has not moved its own index yet, so the context still says A->B for a tick or two; without
      // this that tick found "no time left" and logged a second arm and a pair line for the finished mix.
      _block(settledCtx);
    }
    if (!completed) {
      unawaited(native?.restoreNext());
      // The sink gave the mix up after it began: the legacy engine does not repeat it from the
      // same place, it joins the pair at the end of the song if there is still time for that.
      final ctx = _ctx;
      if (ctx != null) {
        _nBlockedPair = '${ctx.currentId}>${ctx.nextId}';
        _atEndPair = _nBlockedPair;
        _legacyWhy = _nReason ?? 'aborted';
      }
    }
    _endNativeRun(completed: completed);
    poke();
  }

  /// The listener (or the app) is about to change what is playing: abandon the native mix.
  void _nativeBail() {
    final port = native;
    final session = port?.sessionId;
    _token++;
    if (!_nAttemptLogged) {
      _logArm(armed: false, reason: 'bail');
    } else if (_nArmed || _phase == TransitionPhase.fading) {
      _logMix(done: false, reason: 'bail');
    }
    if (port != null && session != null) unawaited(port.abort(sessionId: session, reason: 'bail'));
    if (_phase == TransitionPhase.fading) _recordNativeTrace(completed: false);
    // The AudioService transport that raised this puts the original next item back before it moves.
    _endNativeRun(completed: false);
    poke();
  }

  /// Back to idle. [completed]: the mix played through (the session is on the incoming song).
  void _endNativeRun({required bool completed}) {
    _setUpcoming(null);
    _nativeRun = false;
    _nPlan = null;
    _nResult = null;
    _nArmed = false;
    _phase = TransitionPhase.idle;
    _publish(phase: TransitionPhase.idle);
    hooks.onSettled(completed: completed);
  }

  void _onNativeEvent(NativeMixEvent e) {
    final plan = _nPlan;
    if (!_nativeRun || plan == null || e.id != plan.id) return;
    switch (e.type) {
      case NativeMixEventType.started:
        _nStarted = true;
      case NativeMixEventType.handoff:
        _nHandoffEvent = true;
      case NativeMixEventType.done:
        _nEnded = true;
        _nCompleted = true;
      case NativeMixEventType.aborted:
        _nEnded = true;
        _nCompleted = false;
        _nReason = e.reason;
    }
    if (kDebugMode) debugPrint('TransitionEngine: native event $e');
    _reschedule(_ms(1));
  }

  /// The account of a native mix for the diagnostics card: the legacy trace's shape, filled from
  /// what is known here (the sink's own numbers are in the log line it writes per mix).
  void _recordNativeTrace({required bool completed}) {
    final plan = _nPlan;
    if (plan == null || _ticks == 0) return;
    final rate = plan.inRate.isEmpty ? 1.0 : plan.inRate.points.first.value;
    lastMix.value = MixTrace(
      plan: TransitionPlan(
        kind: plan.type == MixType.beat ? PlanKind.beatmatched : PlanKind.smart,
        reason: 'native ${plan.type.code}, resumes at ${_nResult?.resumeMs.round()} ms',
        startAtMs: plan.takeoverMs,
        endAtMs: plan.outEndMs ?? plan.takeoverMs + _fadeLen,
        cueMs: plan.cueMs,
        incomingRate: rate,
      ),
      level: LevelPlan.none,
      fadeMs: _fadeLen,
      startedLateMs: _startedLateMs,
      completed: completed,
      ticks: _ticks,
      maxTickGapMs: _maxGapMs,
    );
    if (!kReleaseMode) debugPrint('${lastMix.value}');
  }
}
