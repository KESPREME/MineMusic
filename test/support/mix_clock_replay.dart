// A native mix on a simulated timeline: what the player would report, and where
// the sound is, fed through the real provider, its handoff view, the lyric feed
// and the lyric clock.
//
// The shape is the splice trace measured on the emulator. The player's clock on
// the incoming item starts off the sound by how much the outgoing file had left
// after the mix ([ReplayMix.trailingMs], negative when the mix outlasts it), and
// steps onto it at the splice, about a second later. With PositionClock that
// step arrives as a reading of its own.

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/lyrics/lyric_clock.dart';
import 'package:music_streaming_app/services/lyrics/lyric_clock_feed.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_handoff.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_lyrics_world.dart';
import 'fake_playback.dart';

Duration _ms(int v) => Duration(milliseconds: v);

class ReplayMix {
  const ReplayMix({
    this.trailingMs = 300,
    this.inRate = 1.0,
    this.knownDuration = true,
    this.durationErrorMs = 0,
    this.spliceAfterMs = 800,
  });

  /// The outgoing file's length past the end of the mix. Negative: the mix
  /// outlasts the file by that much.
  final int trailingMs;

  /// The incoming song's tempo while it is mixed in.
  final double inRate;

  /// Whether the player knew the outgoing song's length.
  final bool knownDuration;

  /// How far that length was off the file's real one.
  final int durationErrorMs;

  /// The splice, after the later of the item change and the end of the mix.
  final int spliceAfterMs;

  static const int takeoverMs = 200000;
  static const int mixMs = 6000;

  int get resumeMs => (mixMs * inRate).round();
  int get outDurMs => takeoverMs + mixMs + trailingMs;

  /// Where the incoming song is when the outgoing clock (real or run on past its
  /// file's end) reads [outgoing].
  int heard(int outgoing) {
    final t = outgoing - takeoverMs;
    if (t <= mixMs) return (t * inRate).round().clamp(0, resumeMs);
    return resumeMs + t - mixMs;
  }
}

class Words {
  Words(this.t, this.words, this.truth, this.position);
  final int t, words, truth, position;
}

/// The provider on a fake player, its lyric feed and clock, on simulated time,
/// and how far the words were from the song at each frame.
class ReplayStage {
  final Track a = song('A', durationMs: 210000), b = song('B', durationMs: 180000);

  int now = 0;

  late final FakeAudio audio;
  late final MusicProvider provider;
  late LyricClock clock;
  late LyricClockFeed feed;
  final List<Duration> announced = <Duration>[];
  final List<Words> samples = <Words>[];

  FakeAudio createAudio() => FakeAudio();

  /// What the seek bar was last given.
  int bar = 0;

  /// Song [a] is playing, with [b] next in the window.
  Future<void> open({required int durationMs}) async {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
    audio = createAudio();
    provider = MusicProvider(
      audioService: audio,
      streamResolution: FakeResolver().service,
      innerTubeService: QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
    );
    await settle(400); // init subscribes to the player
    provider.debugNowMs = () => now;
    audio
      ..window.addAll([a.id, b.id])
      ..loaded = true
      ..playing = true;
    provider
      ..debugSetCurrentTrack(a)
      ..debugRegisterWindowed(a)
      ..debugRegisterWindowed(b)
      ..debugSetDuration(_ms(durationMs))
      ..debugSetPlaying(true);
    provider.seekEvents.listen(announced.add);
    provider.positionStream.listen((p) => bar = p.inMilliseconds);
    _openWords();
  }

  void _openWords() {
    clock = LyricClock(vsync: const TestVSync(), now: () => now.toDouble());
    clock.addListener(() {});
    feed = LyricClockFeed(clock: clock, provider: provider)..start();
  }

  /// The lyrics page closed and opened again: a new clock and feed.
  void reopenLyrics() {
    feed.dispose();
    clock.dispose();
    _openWords();
  }

  void dispose() {
    feed.dispose();
    clock.dispose();
    provider.dispose();
  }

  /// A frame as the app draws one: the clock runs none while it is stopped.
  void tick() {
    if (clock.isPlaying) clock.advanceFrame();
  }

  void frame(int truth) {
    tick();
    samples.add(Words(now, clock.positionMs, truth, provider.position.inMilliseconds));
  }

  /// The widest the words were off the song between [from] and [to].
  int worst({int from = 0, int? to}) {
    var worst = 0;
    for (final s in samples) {
      if (s.t < from || (to != null && s.t > to)) continue;
      final off = (s.words - s.truth).abs();
      if (off > worst) worst = off;
    }
    return worst;
  }

  /// The largest single step backwards the words took since [from].
  int backwards({int from = 0}) {
    var worst = 0;
    for (var i = 1; i < samples.length; i++) {
      if (samples[i].t < from) continue;
      final back = samples[i - 1].words - samples[i].words;
      if (back > worst) worst = back;
    }
    return worst;
  }
}

class MixReplay extends ReplayStage {
  MixReplay(this.mix);

  final ReplayMix mix;

  int _nextReading = 0;

  /// On the incoming item: the player's clock and the sound.
  int? _switchedAt, _splicedAt;

  /// Whether the song is advancing, and how far it has been moved and held.
  bool playing = true;
  int _songMs = 0;

  bool _handedOff = false;

  /// Set once the app moved the player: the reading is the song again from
  /// there (the sink was flushed).
  int? _movedTo;
  int _movedAt = 0;

  @override
  FakeAudio createAudio() => _DeckAudio();

  /// The player was moved to [to] on the incoming item.
  void _moved(int to) {
    _movedTo = to;
    _movedAt = _songMs;
    _switchedAt ??= _songMs;
    _splicedAt ??= _songMs;
    (audio as _DeckAudio).heard = _ms(to);
  }

  int? get _sinceMove => _movedTo == null ? null : _movedTo! + _songMs - _movedAt;

  /// The player's clock steps onto the sound now.
  void spliceNow() => _splicedAt = _songMs;

  Future<void> pause() async {
    await report();
    await provider.pauseTrack();
    playing = false;
    await pumpEventQueue(times: 5);
  }

  Future<void> resume() async {
    await provider.resumeTrack();
    playing = true;
    await pumpEventQueue(times: 5);
  }

  Future<void> seek(int to) async {
    // The provider moves the player off the outgoing item first; this is where
    // it lands.
    (audio as _DeckAudio).heard = _ms(mix.resumeMs);
    await provider.seekTo(_ms(to));
    _moved(to);
    await report();
  }

  /// "Next" just after the handoff: meant for the song leaving, so it lands on
  /// the incoming one's clipped item, at its resume point.
  Future<void> skipAsItHandsOver() async {
    (audio as _DeckAudio).heard = _ms(mix.resumeMs);
    await provider.skipToNext();
    _moved(mix.resumeMs);
    await report(); // a player says where it landed, paused or not
    await pumpEventQueue(times: 5);
  }

  /// The outgoing item's reading the run starts at, and the one the handoff is
  /// published at.
  static const int _start = ReplayMix.takeoverMs - 500;
  static const int _handoffAt = ReplayMix.takeoverMs + ReplayMix.mixMs ~/ 4;

  Future<void> start() => open(durationMs: mix.outDurMs);

  /// The player's real outgoing length, which the view may have been told wrong.
  int get _fileMs => mix.outDurMs + mix.durationErrorMs;

  bool get onIncoming => _switchedAt != null;
  bool get spliced => _splicedAt != null;
  int get sinceSwitch => _switchedAt == null ? -1 : _songMs - _switchedAt!;
  int get sinceSplice => _splicedAt == null ? -1 : _songMs - _splicedAt!;

  /// What the player says.
  int get raw {
    if (_movedTo != null) return _sinceMove!;
    if (!onIncoming) return (_start + _songMs).clamp(0, _fileMs);
    return spliced ? truth : mix.resumeMs + sinceSwitch;
  }

  /// Where the sound is, on the clock the listener is shown.
  int get truth {
    if (_movedTo != null) return _sinceMove!;
    if (!onIncoming) {
      return _handedOff ? mix.heard(raw) : raw;
    }
    final change = _fileMs - _start;
    return mix.heard(_fileMs + (_songMs - change));
  }

  Future<void> report() async {
    audio.reportPosition(_ms(raw));
    await pumpEventQueue(times: 5);
  }

  /// Runs [forMs] of simulated time: readings every 200 ms while playing, a
  /// frame every 16.
  Future<void> run(int forMs, {Future<void> Function()? each}) async {
    for (final end = now + forMs; now < end;) {
      now += 8;
      if (playing) _songMs += 8;
      if (!_handedOff && raw >= _handoffAt) {
        _handedOff = true;
        provider.transitions.ui.value = TransitionUiState(
          phase: TransitionPhase.fading,
          outgoingId: a.id,
          incomingId: b.id,
        );
        provider.transitions.nativeHandoff.value = NativeHandoff(
          outgoingId: a.id,
          incomingId: b.id,
          takeoverMs: ReplayMix.takeoverMs,
          cueMs: 0,
          resumeMs: mix.resumeMs,
          mixMs: ReplayMix.mixMs,
          incomingDurationMs: 180000,
          outgoingDurationMs: mix.knownDuration ? mix.outDurMs : 0,
          inRate: mix.inRate == 1.0 ? MixEnvelope.empty : MixEnvelope([MixPoint(0, mix.inRate)]),
        );
        await pumpEventQueue(times: 20);
        provider.debugSetPlaying(playing);
      }
      var due = playing && now >= _nextReading;
      if (!onIncoming && playing && _start + _songMs >= _fileMs) {
        _switchedAt = _songMs;
        audio.index = 1;
        provider.debugOnWindowItem(b.id);
        due = true;
      }
      if (onIncoming && !spliced && playing) {
        final mixEnd = ReplayMix.mixMs + ReplayMix.takeoverMs - _fileMs;
        if (sinceSwitch >= (mixEnd > 0 ? mixEnd : 0) + mix.spliceAfterMs) {
          _splicedAt = _songMs;
          due = true; // PositionClock sends the step at once
        }
      }
      if (due) {
        _nextReading = now + 200;
        await report();
      }
      if (now % 16 == 0) {
        _handedOff ? frame(truth) : tick();
      }
      await each?.call();
    }
  }

  /// When the player's clock was stepped onto the sound, in [now]'s terms.
  int? get splicedNow => _splicedAt == null ? null : now - (_songMs - _splicedAt!);
  int? get switchedNow => _switchedAt == null ? null : now - (_songMs - _switchedAt!);
}

class _DeckAudio extends FakeAudio {
  Duration heard = Duration.zero;
  @override
  Duration get activePosition => heard;
}

/// The two-deck engine: the incoming song runs on its own deck, tempo-bent; at
/// the midpoint the decks trade roles and the readings are the incoming deck's;
/// after the overlap its speed walks back to 1.0 in twelve half-second steps.
class DeckReplay extends ReplayStage {
  DeckReplay({this.rate = 1.04, this.staleMs = 0, this.notifyEveryMs});

  /// The incoming deck's speed during the overlap.
  final double rate;

  /// How old the position is that the app holds at the handover.
  final int staleMs;

  /// How often the provider notifies anyway (queue top-ups, artwork), which
  /// tells the clock the app's speed again.
  final int? notifyEveryMs;

  static const int overlapMs = 8000, handoverMs = overlapMs ~/ 2;
  static const int easeMs = 6000;

  /// When the speed is back to 1.0.
  static const int settledMs = overlapMs + easeMs;

  double _incoming = 0;
  bool _swapped = false;

  Future<void> start() => open(durationMs: 204000);

  @override
  FakeAudio createAudio() => _DeckAudio();

  double get _speed {
    if (now < overlapMs) return rate;
    final k = (now - overlapMs) ~/ 500;
    return k >= 12 ? 1.0 : rate + (1.0 - rate) * (k / 12);
  }

  Future<void> run(int forMs) async {
    for (final end = now + forMs; now < end;) {
      now += 8;
      _incoming += 8 * _speed;
      final outgoing = 196000 + now;
      var due = now % 200 == 0;
      if (!_swapped && now >= handoverMs) {
        _swapped = true;
        // The relay replays the new deck's position at once; with a stale one held, the next
        // reading is a period away.
        due = staleMs == 0;
        (audio as _DeckAudio).heard = _ms(_incoming.round() - staleMs);
        provider.transitions.ui.value = TransitionUiState(
          phase: TransitionPhase.fading,
          progress: 0.5,
          outgoingId: a.id,
          incomingId: b.id,
          handedOff: true,
        );
        audio
          ..window.clear()
          ..window.add(b.id)
          ..index = 0;
        provider.debugOnWindowItem(b.id);
        await pumpEventQueue(times: 20);
        provider.debugSetPlaying(true);
      }
      if (due) {
        audio.reportPosition(_ms(_swapped ? _incoming.round() : outgoing));
        await pumpEventQueue(times: 5);
      }
      final every = notifyEveryMs;
      if (every != null && now % every == 0) {
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        provider.notifyListeners();
      }
      if (now % 16 == 0) {
        _swapped ? frame(_incoming.round()) : tick();
      }
    }
  }
}
