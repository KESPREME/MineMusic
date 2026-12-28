import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_mix_port.dart';
import 'package:music_streaming_app/services/transition/native_mixer.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mix_planner_fixtures.dart' show fixtureAnalysis;

/// AM2b: EVERY PAIR THE SETTINGS SAY TO MIX IS MIXED, BY ONE OF THE ENGINES. NO SILENT SKIP.
///
/// The native path holds a pair while it prefetches, waits for the analysis and arms; the legacy
/// two-deck engine takes over when it refuses. These tests run whole songs on a hand-stepped clock
/// with a fake sink and fake decks, and for each pair do one of the things a phone does to it:
/// the download never finishes, finishes late, the arm is refused, the sink aborts as `late`, the
/// analysis is missing or comes in late, the song has a mix-out cue or not. Whatever happens, the
/// pair must end up faded: the sink says it started, or the legacy engine started its standby deck.

const int _songMs = 100000;

class _Decks implements TransitionDecks {
  _Decks(this._clock);
  final int Function() _clock;

  int pos = 0;
  bool playing = true;
  String? current = 'a';
  int songMs = _songMs;

  /// How long the standby deck takes to load, ms (a stream lookup and a first buffer).
  int loadMs = 0;
  final List<String> calls = <String>[];
  int? fadeStartedAt;
  int _cue = 0;
  Completer<void>? _loading;
  int _loadAsked = 0;

  @override
  Duration? get activeDuration => Duration(milliseconds: songMs);
  @override
  Duration get activePosition => Duration(milliseconds: pos);
  @override
  bool get activePlaying => playing;
  @override
  String? get currentId => current;
  @override
  double get userSpeed => 1.0;
  @override
  Duration get standbyPosition =>
      Duration(milliseconds: fadeStartedAt == null ? _cue : _cue + pos - fadeStartedAt!);
  @override
  bool get standbyAlive => true;

  @override
  Future<void> prepareStandby(IndexedAudioSource source, {required Duration cue, required double rate}) {
    calls.add('prepare cue=${cue.inMilliseconds}');
    _cue = cue.inMilliseconds;
    _loadAsked = _clock();
    final c = _loading = Completer<void>();
    if (loadMs == 0) c.complete();
    return c.future;
  }

  void tickLoad() {
    final c = _loading;
    if (c != null && !c.isCompleted && _clock() - _loadAsked >= loadMs) c.complete();
  }

  @override
  void playStandby() {
    calls.add('playStandby');
    fadeStartedAt ??= pos;
  }

  @override
  void setGains({required double active, required double standby}) {}
  @override
  void mirror() {}
  @override
  Future<void> swap() async {}
  @override
  Future<void> retireStandby() async => calls.add('retire');
  @override
  Future<void> settleActive({bool resetSpeed = true}) async {}
  @override
  Future<void> setActiveRate(double rate) async {}
  @override
  Future<void> setStandbyRate(double rate) async {}
}

class _Hooks implements TransitionHooks {
  TransitionContext? ctx = const TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: _songMs);
  final Map<String, TrackAnalysis> analyses = <String, TrackAnalysis>{};
  final List<bool> settled = <bool>[];

  @override
  TransitionContext? context() => ctx;
  @override
  bool get stopAfterTrack => false;
  @override
  Future<IndexedAudioSource?> buildIncoming(String trackId) async =>
      AudioSource.uri(Uri.parse('https://example.com/$trackId.m4a'));
  @override
  TrackAnalysis? analysisFor(String trackId, int durationMs) => analyses[trackId];
  @override
  void requestAnalysis(String trackId) {}
  @override
  void onHandoff(String incomingId) {}
  @override
  void onSettled({required bool completed}) => settled.add(completed);
  @override
  void onSleepFadeDone() {}
}

class _Native implements NativeMixPort {
  bool on = true;
  String? file = '/music/b.m4a';
  NativeArmResult? armResult = const NativeArmResult(resumeMs: 9123.4, mixMs: 6000, handoffMs: 3000);
  Completer<String?>? prefetchGate;
  bool prefetchOk = true;
  MixPlan? armedPlan;

  /// Armed and not taken back: the sink would start this plan at its takeover.
  bool armed = false;
  final List<String> calls = <String>[];
  final StreamController<NativeMixEvent> controller = StreamController<NativeMixEvent>.broadcast(sync: true);

  @override
  bool get enabled => on;
  @override
  int? get sessionId => 7;
  @override
  Future<String?> incomingFile(String trackId) async => file;
  @override
  Future<NativePrefetch> prefetchIncoming(String trackId, {Duration? timeout}) async {
    final gate = prefetchGate;
    final got = gate != null ? await gate.future : (prefetchOk ? file : null);
    return NativePrefetch(got, got != null ? 'done' : 'timeout');
  }

  @override
  String? get lastArmFailure => null;
  @override
  Future<NativeArmResult?> arm(MixPlan plan, {required int sessionId, required String inFile}) async {
    armedPlan = plan;
    armed = armResult != null;
    return armResult;
  }

  @override
  Future<void> abort({required int sessionId, String reason = 'abort'}) async {
    armed = false;
    calls.add('abort $reason');
  }
  @override
  Stream<NativeMixEvent> get events => controller.stream;
  @override
  Future<bool> clipNext({required String nextId, required String file, required Duration start}) async => true;
  @override
  Future<void> restoreNext() async => calls.add('restoreNext');
}

class _Rig {
  _Rig._(this.decks, this.hooks, this.native, this.engine);

  final _Decks decks;
  final _Hooks hooks;
  final _Native native;
  final TransitionEngine engine;
  int clock = 0;

  /// Each decision line with the playhead it was written at.
  final List<({int pos, String line})> log = <({int pos, String line})>[];
  bool nativeStarted = false;
  int? nativeStartedAt;

  /// The sink's behaviour: starts the mix at the takeover, unless told otherwise.
  bool sinkStarts = true;
  String? sinkAbortsAs; // `late`: aborts [sinkAbortAtMsBefore] before the takeover
  int sinkAbortAtMsBefore = 2000;

  /// The sink gives the mix up this long after it began, saying [abortsAfterStartAs].
  String? abortsAfterStartAs;
  int abortsAfterStartMs = 2000;
  bool _aborted = false;

  static Future<_Rig> make({
    bool automix = true,
    bool withNative = true,
    _Native? native,
    int loadMs = 0,
    MixLength length = MixLength.balanced,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = TransitionSettings();
    await settings.setEnabled(true);
    await settings.setCrossfadeSeconds(6);
    await settings.setMixLength(length);
    if (automix) await settings.setStyle(TransitionStyle.automix);
    late _Rig rig;
    final decks = _Decks(() => rig.clock)..loadMs = loadMs;
    final hooks = _Hooks();
    final fake = native ?? _Native();
    final engine = TransitionEngine(
      decks: decks,
      hooks: hooks,
      settings: settings,
      nowMs: () => rig.clock,
      autoSchedule: false,
      native: withNative ? fake : null,
      decisionLog: (line) => rig.log.add((pos: decks.pos, line: line)),
    );
    rig = _Rig._(decks, hooks, fake, engine);
    return rig;
  }

  /// Time runs from [from] to [to] (the playhead, ms) in [stepMs] steps; [at] may act at each.
  Future<void> run(int from, int to,
      {int stepMs = 100, FutureOr<void> Function(int pos)? at}) async {
    decks.pos = from;
    engine.tick();
    await pumpEventQueue();
    while (decks.pos < to) {
      clock += stepMs;
      decks.pos += stepMs;
      decks.tickLoad();
      await _sink();
      if (at != null) await at(decks.pos);
      engine.tick();
      await pumpEventQueue();
      // The pair is done: the fakes do not move on to the next song, so stop offering this one.
      if (hooks.settled.contains(true) || (nativeStarted && _nativeDone)) hooks.ctx = null;
    }
  }

  bool _nativeDone = false;

  Future<void> _sink() async {
    final plan = native.armedPlan;
    if (plan == null || !native.armed) return;
    if (!_aborted && sinkAbortsAs != null && decks.pos >= plan.takeoverMs - sinkAbortAtMsBefore) {
      _aborted = true;
      native.controller.add(NativeMixEvent(type: NativeMixEventType.aborted, id: plan.id, reason: sinkAbortsAs));
      return;
    }
    if (!_aborted && sinkStarts && !nativeStarted && decks.pos >= plan.takeoverMs) {
      nativeStarted = true;
      nativeStartedAt = decks.pos;
      native.controller.add(NativeMixEvent(type: NativeMixEventType.started, id: plan.id));
    }
    if (nativeStarted &&
        !_aborted &&
        abortsAfterStartAs != null &&
        decks.pos >= nativeStartedAt! + abortsAfterStartMs) {
      _aborted = true;
      native.controller.add(
          NativeMixEvent(type: NativeMixEventType.aborted, id: plan.id, reason: abortsAfterStartAs));
      return;
    }
    if (nativeStarted && !_aborted && !_nativeDone && decks.pos >= plan.takeoverMs + plan.mixMs) {
      _nativeDone = true;
      native.controller.add(NativeMixEvent(type: NativeMixEventType.done, id: plan.id));
    }
  }

  /// A fade happened: the sink began a mix, or the legacy engine started its standby deck.
  bool get mixed => nativeStarted || decks.fadeStartedAt != null;

  List<String> get pairLines =>
      [for (final e in log) if (e.line.startsWith('AUTOMIX pair')) e.line];

  String get how => nativeStarted
      ? 'native at $nativeStartedAt'
      : (decks.fadeStartedAt != null ? 'legacy at ${decks.fadeStartedAt}' : 'NOT MIXED');

  /// The playhead at which the native path refused the pair (null: it never did).
  int? get refusedAt {
    for (final e in log) {
      if (e.line.contains('result=refused')) return e.pos;
    }
    return null;
  }
}

// The cue is bar 36, a 4-bar phrase: v4 leaves on a phrase next to the cue (it was 70 s, bar 35).
TrackAnalysis _out({int mixOutMs = 72000}) => fixtureAnalysis('a',
    durationMs: _songMs,
    outroStartMs: _songMs - 10000,
    contentEndMs: _songMs - 3000,
    mixOutMs: mixOutMs,
    bpm: 120,
    confidence: 0.9);
TrackAnalysis _in() => fixtureAnalysis('b',
    durationMs: _songMs, audibleStartMs: 1200, bpm: 120, confidence: 0.9, firstBeatMs: 1000);

void main() {
  const decideBy = TransitionEngine.armLeadMs + TransitionEngine.legacyArmBudgetMs;

  group('the native path decides in time for the legacy engine to have the pair', () {
    test('the download never finishes: native gives the pair up while legacy still has its arm time',
        () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchGate = Completer<String?>());
      await r.run(30000, 99000);
      expect(r.mixed, isTrue, reason: r.how);
      const start = 93750; // the plain fade of a 100 s song
      expect(r.refusedAt, isNotNull);
      expect(start - r.refusedAt!, greaterThanOrEqualTo(decideBy),
          reason: 'refused at ${r.refusedAt}, the legacy start is $start: it needs '
              '${TransitionEngine.armLeadMs} + ${TransitionEngine.legacyArmBudgetMs} ms');
    });

    test('the download finishes 5 s before the takeover: mixed, by whoever has the pair', () async {
      final gate = Completer<String?>();
      final r = await _Rig.make(native: _Native()..file = null..prefetchGate = gate);
      await r.run(30000, 99000, at: (pos) {
        if (pos >= 93750 - 5000 && !gate.isCompleted) {
          r.native.file = '/music/b.m4a';
          gate.complete('/music/b.m4a');
        }
      });
      expect(r.mixed, isTrue, reason: r.how);
    });

    test('the arm is refused: the legacy engine mixes', () async {
      final r = await _Rig.make(native: _Native()..armResult = null);
      await r.run(30000, 99000);
      expect(r.mixed, isTrue, reason: r.how);
      expect(r.nativeStarted, isFalse);
    });

    test('the sink aborts as late 2 s before the takeover: the legacy engine mixes', () async {
      final r = await _Rig.make();
      r.sinkAbortsAs = 'late';
      await r.run(30000, 99000);
      expect(r.mixed, isTrue, reason: r.how);
      expect(r.nativeStarted, isFalse);
    });

    test('the sink never starts the mix: the legacy engine mixes', () async {
      final r = await _Rig.make();
      r.sinkStarts = false;
      await r.run(30000, 99000);
      expect(r.mixed, isTrue, reason: r.how);
    });
  });

  group('a late hand-over still ends in a fade', () {
    // The mix-out cue is at 70 s: the overlap is 70-78 s (Quick, 4 bars: Balanced is 16 s since
    // AM5-B and the standby deck gets at most 12 s to load, so it could never be late for it).
    // The sink aborts 2 s before it, the standby deck then takes 9 s to load (a cold stream
    // lookup): the legacy plan is over before the deck is ready. Before AM2b the engine gave the pair up ('too-late') and the song played
    // on, unmixed, to its end.
    test('the legacy deck is ready after the planned overlap is over: the mix moves to the end',
        () async {
      final r = await _Rig.make(loadMs: 9000, length: MixLength.quick);
      r.hooks.analyses['a'] = _out();
      r.hooks.analyses['b'] = _in();
      r.sinkAbortsAs = 'late';
      await r.run(30000, 99500);
      expect(r.mixed, isTrue, reason: r.how);
      expect(r.decks.fadeStartedAt, greaterThan(78000), reason: 'after the old overlap, at the end of the song');
      expect(r.decks.fadeStartedAt, lessThan(99000));
      expect(r.log.any((e) => e.line.startsWith('AUTOMIX pair a->b engine=legacy')), isTrue);
    });

    test('without the native mixer: a slow deck load past the planned overlap moves it to the end',
        () async {
      final r = await _Rig.make(withNative: false, loadMs: 11000, length: MixLength.quick);
      r.hooks.analyses['a'] = _out();
      r.hooks.analyses['b'] = _in();
      await r.run(30000, 99500);
      expect(r.mixed, isTrue, reason: r.how);
      expect(r.decks.fadeStartedAt, greaterThan(78000));
    });
  });

  group('a mix the sink gives up halfway is finished by the legacy engine at the end', () {
    test('a plain fade: the rest of the song is faded by the legacy engine', () async {
      final r = await _Rig.make();
      r.abortsAfterStartAs = 'underrun';
      await r.run(30000, 99500);
      expect(r.nativeStarted, isTrue);
      expect(r.decks.fadeStartedAt, isNotNull, reason: r.how);
      expect(r.pairLines.last, contains('engine=legacy'));
      expect(r.pairLines.last, contains('reason=underrun'));
    });

    test('a mix at the cue: the legacy engine does not repeat it, it fades at the end of the song',
        () async {
      final r = await _Rig.make();
      r.hooks.analyses['a'] = _out();
      r.hooks.analyses['b'] = _in();
      r.abortsAfterStartAs = 'underrun';
      await r.run(30000, 99500);
      expect(r.nativeStartedAt, closeTo(72000, 200));
      expect(r.decks.fadeStartedAt, greaterThan(78000), reason: r.how);
      expect(r.pairLines.last, contains('engine=legacy'));
    });
  });

  group('a pair first seen late', () {
    test('a song resumed 17 s before its end: the file is awaited until 3 s before, then legacy',
        () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchGate = Completer<String?>());
      await r.run(83000, 99500);
      expect(r.mixed, isTrue, reason: r.how);
      // The fade (no analysis: the Mix length, 10 s) starts at 89.75 s; 3 s before it the file stops being awaited.
      expect(r.refusedAt, greaterThan(86000), reason: 'nothing better to wait for than the old 3 s');
    });

    test('a seek into the last second is the one pair no engine can fade, and it says so', () async {
      final r = await _Rig.make();
      await r.run(98700, 99900);
      expect(r.mixed, isFalse);
      expect(r.pairLines.single, contains('engine=none'));
      expect(r.pairLines.single, contains('reason=no_time_left'));
    });
  });

  group('analysis and the mix-out cue', () {
    test('no analysis at all: a plain fade, and it is mixed', () async {
      final r = await _Rig.make();
      await r.run(30000, 99500);
      expect(r.mixed, isTrue, reason: r.how);
      expect(r.native.armedPlan?.type, MixType.crossfade);
    });

    test('analysis with a mix-out cue: the overlap starts at the cue', () async {
      final r = await _Rig.make();
      r.hooks.analyses['a'] = _out();
      r.hooks.analyses['b'] = _in();
      await r.run(30000, 99500);
      expect(r.nativeStarted, isTrue, reason: r.how);
      expect(r.nativeStartedAt, closeTo(72000, 200));
    });

    test('analysis without a cue: the overlap is where it was, at the end', () async {
      final r = await _Rig.make();
      r.hooks.analyses['a'] = _out(mixOutMs: 0);
      r.hooks.analyses['b'] = _in();
      await r.run(30000, 99500);
      expect(r.mixed, isTrue, reason: r.how);
      expect(r.nativeStartedAt, greaterThan(79000));
    });

    test('analysis arriving 15 s before the cue is mixed (at the end, not the cue)', () async {
      final r = await _Rig.make();
      await r.run(30000, 99500, at: (pos) {
        if (pos == 55000) {
          r.hooks.analyses['a'] = _out();
          r.hooks.analyses['b'] = _in();
        }
      });
      expect(r.mixed, isTrue, reason: r.how);
    });

    test('analysis arriving after the native arm is mixed', () async {
      final r = await _Rig.make();
      await r.run(30000, 99500, at: (pos) {
        if (pos == 85000) {
          r.hooks.analyses['a'] = _out();
          r.hooks.analyses['b'] = _in();
        }
      });
      expect(r.mixed, isTrue, reason: r.how);
    });

    test('analysis for the pair is unusable (an old version): a fade, never nothing', () async {
      final r = await _Rig.make(withNative: false);
      r.hooks.analyses['a'] = const TrackAnalysis(trackId: 'a', durationMs: _songMs, version: 2);
      r.hooks.analyses['b'] = const TrackAnalysis(trackId: 'b', durationMs: _songMs, version: 2);
      await r.run(30000, 99500);
      expect(r.mixed, isTrue, reason: r.how);
    });
  });

  group('one placement: the legacy engine starts where the native mixer would', () {
    final cases = <String, ({TrackAnalysis? out, TrackAnalysis? inc})>{
      'unmeasured': (out: null, inc: null),
      'beat-matched with a cue': (out: _out(), inc: _in()),
      'beat-matched without a cue': (out: _out(mixOutMs: 0), inc: _in()),
      'tempos too far apart (a smart fade)': (
        out: _out(),
        inc: fixtureAnalysis('b',
            durationMs: _songMs, audibleStartMs: 1200, bpm: 150, confidence: 0.9, firstBeatMs: 1000)
      ),
      'a grid that is only trusted for bar lines': (
        out: fixtureAnalysis('a',
            durationMs: _songMs,
            outroStartMs: 90000,
            contentEndMs: 97000,
            mixOutMs: 71234,
            bpm: 120,
            confidence: 0.4),
        inc: fixtureAnalysis('b',
            durationMs: _songMs, audibleStartMs: 1200, bpm: 120, confidence: 0.4, firstBeatMs: 1000)
      ),
      'no grid at all, with a cue': (
        out: fixtureAnalysis('a',
            durationMs: _songMs, outroStartMs: 90000, contentEndMs: 97000, mixOutMs: 71234),
        inc: fixtureAnalysis('b', durationMs: _songMs, audibleStartMs: 1200)
      ),
    };
    for (final MapEntry(key: name, value: c) in cases.entries) {
      test(name, () async {
        final r = await _Rig.make();
        if (c.out != null) r.hooks.analyses['a'] = c.out!;
        if (c.inc != null) r.hooks.analyses['b'] = c.inc!;
        int? legacyStart;
        await r.run(30000, 99500, at: (pos) {
          final u = r.engine.upcoming.value;
          if (u != null) legacyStart = u.startAtMs;
        });
        final armed = r.native.armedPlan;
        expect(armed, isNotNull);
        expect(legacyStart, armed!.takeoverMs,
            reason: 'the two engines place the same pair differently');
      });
    }
  });

  group('the decision line', () {
    final pair = RegExp(r'^AUTOMIX pair a->b engine=(native|legacy|gapless|none) type=\S+ '
        r'startMs=-?\d+ endMs=-?\d+ lead=-?\d+ reason=\S+( \S+=\S*)*$');

    test('a native mix says so, once', () async {
      final r = await _Rig.make();
      await r.run(30000, 99500);
      final lines = r.log.map((e) => e.line).where((l) => l.startsWith('AUTOMIX pair')).toList();
      expect(lines.length, 1);
      expect(lines.single, matches(pair));
      expect(lines.single, contains('engine=native'));
      expect(lines.single, contains('reason=ok'));
    });

    test('a legacy mix says why native was not used', () async {
      final r = await _Rig.make(native: _Native()..armResult = null);
      await r.run(30000, 99500);
      final lines = r.log.map((e) => e.line).where((l) => l.startsWith('AUTOMIX pair')).toList();
      expect(lines.length, 1);
      expect(lines.single, matches(pair));
      expect(lines.single, contains('engine=legacy'));
      expect(lines.single, contains('reason=arm'));
    });

    test('an album pair that stays gapless says so, once', () async {
      final r = await _Rig.make();
      r.hooks.ctx = const TransitionContext(
          currentId: 'a', nextId: 'b', nextDurationMs: _songMs, albumSequential: true);
      await r.run(30000, 99500);
      final lines = r.log.map((e) => e.line).where((l) => l.startsWith('AUTOMIX pair')).toList();
      expect(lines.length, 1);
      expect(lines.single, matches(pair));
      expect(lines.single, contains('engine=gapless'));
      expect(lines.single, contains('reason=album_gapless'));
    });

    test('no engine=none for a pair the settings say to mix', () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchGate = Completer<String?>());
      await r.run(30000, 99500);
      expect(r.log.any((e) => e.line.contains('engine=none')), isFalse);
      expect(r.mixed, isTrue, reason: r.how);
    });
  });

  group('a pair that was given up on is tried again when the song comes round', () {
    test('an aborted legacy arm blocks the pair for this song only', () async {
      final r = await _Rig.make(withNative: false);
      r.decks.current = 'a';
      await r.run(80000, 88000); // the fade is the Mix length (10 s) now: it starts at 89.75 s
      expect(r.engine.phase, TransitionPhase.arming);
      r.decks.current = 'x'; // the song changed under the arm
      await r.run(88000, 88200);
      expect(r.engine.phase, TransitionPhase.idle);

      // The playlist comes back to the same two songs.
      r.decks.current = 'a';
      r.decks.pos = 0;
      r.decks.fadeStartedAt = null;
      r.hooks.ctx = const TransitionContext(currentId: 'x', nextId: 'y', nextDurationMs: _songMs);
      r.decks.current = 'x';
      await r.run(0, 200);
      r.hooks.ctx = const TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: _songMs);
      r.decks.current = 'a';
      await r.run(85000, 99000);
      expect(r.decks.fadeStartedAt, isNotNull, reason: 'the pair is not silenced for the session');
    });
  });
}
