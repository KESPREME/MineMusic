import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_mix_port.dart';
import 'package:music_streaming_app/services/transition/native_mixer.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// AM4-A: THE NATIVE MIXER HANDLES ALMOST EVERY TRANSITION, SEEKS INCLUDED.
///
/// Device run 3 (the listener sought forward in every song): 6 of 7 pairs fell to the legacy engine
/// because the incoming song's WHOLE file was still downloading at the decision time. The native mixer
/// needs only the song's head (cue + overlap + margin, 45 s of audio) as a file; the player streams the
/// rest from the clipped item. These tests run on a fake clock with fake decks, a fake sink and a fake
/// head fetch whose speed is a number, like automix_every_pair_mixed_test.dart.
///
/// A 240 s song, music to 239.75 s; an unanalysed AutoMix pair fades over the Balanced mix length
/// (10 s, AM4-B; the crossfade slider is not read for AutoMix): the takeover is at 229.75 s.

const int _songMs = 240000;
const int _takeover = 229750;

/// Past the end of the mix (10 s) by a second: the fake sink has reported done.
const int _afterMix = _takeover + 11000;

class _Decks implements TransitionDecks {
  int pos = 0;
  bool playing = true;
  String? current = 'a';
  int? fadeStartedAt;
  final List<String> calls = <String>[];

  @override
  Duration? get activeDuration => const Duration(milliseconds: _songMs);
  @override
  Duration get activePosition => Duration(milliseconds: pos);
  @override
  bool get activePlaying => playing;
  @override
  String? get currentId => current;
  @override
  double get userSpeed => 1.0;
  @override
  Duration get standbyPosition => Duration.zero;
  @override
  bool get standbyAlive => true;

  @override
  Future<void> prepareStandby(IndexedAudioSource source, {required Duration cue, required double rate}) async {
    calls.add('prepare cue=${cue.inMilliseconds}');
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
  Future<void> swap() async => calls.add('swap');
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
  final List<bool> settled = <bool>[];
  final Map<String, TrackAnalysis> analyses = <String, TrackAnalysis>{};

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

/// A pending fetch: completes when the clock gets to [readyAt].
class _Fetch {
  _Fetch(this.id, this.readyAt, this.result);
  final String id;
  final int readyAt;
  final NativePrefetch result;
  final Completer<NativePrefetch> done = Completer<NativePrefetch>();
}

class _Native implements NativeMixPort, NativeHeadPort {
  _Native(this._clock);
  final int Function() _clock;

  bool on = true;
  int? session = 7;

  /// The incoming song's COMPLETE file, when there is one (the player cached it, or the whole-file fetch finished).
  String? whole;

  // The head fetch: how many bytes, how fast, how much of the song they cover, and how it ends.
  int headBytes = 1000 * 1024;
  int headKBps = 1000; // KB/s: 250 means a megabyte in 4 s
  int headCoverMs = 45000;
  String headWhy = 'done';

  /// The whole-file fetch (what the engine did before head files, and still does when a head cannot be used).
  int fullMs = 3000;

  NativeArmResult? armResult = const NativeArmResult(resumeMs: 9123.4, mixMs: 6000, handoffMs: 3000);
  String? armFailure; // what lastArmFailure says after a refused arm
  String? headArmFailure; // armFromHead is refused with this
  Completer<void>? armGate;
  bool clipOk = true;

  final List<String> headFetches = <String>[];
  final List<String> fullFetches = <String>[];
  final List<String> calls = <String>[];
  final List<_Fetch> _pending = <_Fetch>[];
  MixPlan? armedPlan;
  String? armedFile;
  bool armed = false;
  final StreamController<NativeMixEvent> controller = StreamController<NativeMixEvent>.broadcast(sync: true);

  /// Completes every fetch whose time has come.
  void tickFetches() {
    for (final f in List<_Fetch>.of(_pending)) {
      if (_clock() >= f.readyAt) {
        _pending.remove(f);
        if (f.result.file != null && f.result.fetch?.isHead != true) whole = f.result.file;
        f.done.complete(f.result);
      }
    }
  }

  /// A fetch that finishes only when the test says so.
  final Map<String, Completer<NativePrefetch>> heldHeads = <String, Completer<NativePrefetch>>{};

  @override
  bool get enabled => on;
  @override
  int? get sessionId => session;
  @override
  Future<String?> incomingFile(String trackId) async => whole;

  @override
  Future<NativePrefetch> prefetchHead(String trackId, {required int wantMs, Duration? timeout}) {
    headFetches.add(trackId);
    calls.add('prefetchHead $trackId');
    final held = heldHeads[trackId];
    if (held != null) return held.future;
    if (headWhy != 'done') return Future<NativePrefetch>.value(NativePrefetch(null, headWhy));
    final ms = (headBytes * 1000 / (headKBps * 1024)).round();
    final f = _Fetch(
      trackId,
      _clock() + ms,
      NativePrefetch(
        '/cache/$trackId.m4a.head',
        'done',
        fetch: NativeFetch(
            kind: 'head', bytes: headBytes, ms: ms, ttfbMs: 120, ranged: true, chunks: 4, coverMs: headCoverMs),
      ),
    );
    _pending.add(f);
    return f.done.future;
  }

  @override
  Future<NativePrefetch> prefetchIncoming(String trackId, {Duration? timeout}) {
    fullFetches.add(trackId);
    calls.add('prefetchIncoming $trackId');
    final f = _Fetch(
      trackId,
      _clock() + fullMs,
      NativePrefetch('/music/$trackId.m4a', 'done',
          fetch: NativeFetch(kind: 'full', bytes: 4 * 1024 * 1024, ms: fullMs, chunks: 1, coverMs: _songMs)),
    );
    _pending.add(f);
    return f.done.future;
  }

  @override
  String? get lastArmFailure => armFailure;

  @override
  Future<NativeArmResult?> arm(MixPlan plan, {required int sessionId, required String inFile}) async {
    calls.add('arm $inFile');
    armedPlan = plan;
    await armGate?.future;
    armed = armResult != null;
    armFailure = armResult == null ? 'timeout' : null;
    return armResult;
  }

  @override
  Future<NativeArmResult?> armFromHead(MixPlan plan, {required int sessionId, required String headFile}) async {
    calls.add('armFromHead $headFile');
    armedPlan = plan;
    armedFile = headFile;
    await armGate?.future;
    if (headArmFailure != null) {
      armFailure = headArmFailure;
      return null;
    }
    armed = armResult != null;
    armFailure = armResult == null ? 'timeout' : null;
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
  Future<bool> clipNext({required String nextId, required String file, required Duration start}) async {
    calls.add('clipNext $nextId');
    return clipOk;
  }

  @override
  Future<bool> clipNextFromStream({required String nextId, required Duration start}) async {
    calls.add('clipNextFromStream $nextId');
    return clipOk;
  }

  @override
  Future<void> restoreNext() async => calls.add('restoreNext');

  void forgetSong() {
    armed = false;
    armedPlan = null;
    armedFile = null;
    whole = null;
    headFetches.clear();
    fullFetches.clear();
    calls.clear();
    _pending.clear();
  }
}

class _Rig {
  _Rig._(this.decks, this.hooks, this.native, this.engine);

  final _Decks decks;
  final _Hooks hooks;
  final _Native native;
  final TransitionEngine engine;
  int clock = 0;
  final List<String> log = <String>[];

  bool started = false;
  bool _done = false;
  int handoffs = 0;

  static Future<_Rig> make() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = TransitionSettings();
    await settings.setEnabled(true);
    await settings.setCrossfadeSeconds(6);
    await settings.setStyle(TransitionStyle.automix);
    late _Rig rig;
    final decks = _Decks();
    final hooks = _Hooks();
    final native = _Native(() => rig.clock);
    final engine = TransitionEngine(
      decks: decks,
      hooks: hooks,
      settings: settings,
      nowMs: () => rig.clock,
      autoSchedule: false,
      native: native,
      decisionLog: (line) => rig.log.add(line),
    );
    return rig = _Rig._(decks, hooks, native, engine);
  }

  /// One step of time: the clock, the playhead (when playing), the fetches, the sink, the engine.
  Future<void> step(int ms) async {
    clock += ms;
    if (decks.playing) decks.pos += ms;
    native.tickFetches();
    _sink();
    engine.tick();
    await pumpEventQueue();
    if (hooks.settled.contains(true) || (started && _done)) hooks.ctx = null;
  }

  /// The playhead runs from [from] to [to].
  Future<void> run(int from, int to, {int stepMs = 100, FutureOr<void> Function(int pos)? at}) async {
    decks.pos = from;
    engine.tick();
    await pumpEventQueue();
    while (decks.pos < to) {
      await step(stepMs);
      if (at != null) await at(decks.pos);
    }
  }

  /// The listener sought: the transport tells the engine, the playhead jumps.
  Future<void> seek(int pos) async {
    engine.bail();
    decks.pos = pos;
    engine.tick();
    await pumpEventQueue();
  }

  void _sink() {
    final plan = native.armedPlan;
    if (plan == null || !native.armed) return;
    if (!started && decks.pos >= plan.takeoverMs) {
      started = true;
      native.controller.add(NativeMixEvent(type: NativeMixEventType.started, id: plan.id));
    }
    if (started && !_done && decks.pos >= plan.takeoverMs + plan.mixMs) {
      _done = true;
      native.controller.add(NativeMixEvent(type: NativeMixEventType.done, id: plan.id));
    }
  }

  void newSong(String id, String next) {
    native.forgetSong();
    hooks.settled.clear();
    started = false;
    _done = false;
    decks.current = id;
    decks.fadeStartedAt = null;
    decks.pos = 0;
    hooks.ctx = TransitionContext(currentId: id, nextId: next, nextDurationMs: _songMs);
  }

  bool get mixed => started || decks.fadeStartedAt != null;

  List<String> get armLines => [for (final l in log) if (l.startsWith('AUTOMIX arm')) l];
  List<String> get pairLines => [for (final l in log) if (l.startsWith('AUTOMIX pair')) l];
}

void main() {
  group('the head of the incoming song, not the whole of it', () {
    test('is fetched once the playing song has played 10 s, not 120 s before the takeover', () async {
      final r = await _Rig.make();
      await r.run(0, 9000);
      expect(r.native.headFetches, isEmpty, reason: 'a song\'s first seconds are the busiest frames the app draws');
      await r.run(9000, 12000);
      expect(r.native.headFetches, <String>['b']);
      expect(r.native.fullFetches, isEmpty, reason: 'a megabyte of head, not the song');
      await r.run(12000, 20000);
      expect(r.native.headFetches, <String>['b'], reason: 'once per pair');
    });

    test('a seek to 25 s before the takeover with the head arriving at 250 KB/s: the native mixer arms', () async {
      final r = await _Rig.make();
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      r.native.headKBps = 250; // a megabyte in 4 s
      await r.run(_takeover - 25000, _afterMix);

      expect(r.started, isTrue, reason: 'the sink began the mix (legacy fade started: ${r.decks.fadeStartedAt})');
      expect(r.decks.fadeStartedAt, isNull);
      expect(r.native.calls.where((c) => c.startsWith('armFromHead')).length, 1);
      expect(r.native.calls, contains('clipNextFromStream b'), reason: 'the player streams the rest of B');
      expect(r.native.calls.any((c) => c.startsWith('clipNext ')), isFalse);
      expect(r.native.armedFile, '/cache/b.m4a.head');
      expect(r.armLines.single, contains('result=armed'));
      expect(r.armLines.single, contains('path=head'));
      expect(r.armLines.single, contains('fetch=head bytes=1024000'));
      expect(r.armLines.single, contains('ranged=y chunks=4'));
    });

    test('a seek to 10 s before the takeover with a slow head: the legacy engine mixes at the same place, and says why',
        () async {
      // Where the native mixer would have placed the pair.
      final base = await _Rig.make();
      await base.run(0, 12000);
      await base.seek(_takeover - 25000);
      await base.run(_takeover - 25000, _takeover + 100);
      final nativeStart = base.native.armedPlan!.takeoverMs;

      final r = await _Rig.make();
      r.native.headKBps = 100; // 10 s for the megabyte
      await r.run(0, 12000);
      await r.seek(_takeover - 10000);
      await r.run(_takeover - 10000, _takeover + 2000);

      expect(r.started, isFalse);
      expect(r.decks.fadeStartedAt, isNotNull, reason: 'the legacy engine mixed it');
      expect(r.armLines.single, contains('result=refused reason=b_not_cached'));
      final pair = r.pairLines.single;
      expect(pair, contains('engine=legacy'));
      expect(pair, contains('reason=b_not_cached'));
      expect(pair, contains('startMs=$nativeStart'), reason: 'the legacy engine uses the native plan\'s placement');
    });

    test('a head that ends before the mix does is refused as b_short, at the arm, and the legacy engine mixes',
        () async {
      final r = await _Rig.make();
      r.native.headCoverMs = 5000; // the mix needs the first 7.5 s of B
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _takeover + 2000);

      expect(r.native.calls.any((c) => c.startsWith('armFromHead')), isFalse, reason: 'refused before the sink was asked');
      expect(r.armLines.single, contains('result=refused reason=b_short'));
      expect(r.pairLines.single, contains('engine=legacy'));
      expect(r.pairLines.single, contains('reason=b_short'));
      expect(r.decks.fadeStartedAt, isNotNull);
    });

    test('the native side finding the head short is refused the same way', () async {
      final r = await _Rig.make();
      r.native.headArmFailure = 'b_short';
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _takeover + 2000);

      expect(r.armLines.single, contains('result=refused reason=b_short'));
      expect(r.pairLines.single, contains('reason=b_short'));
      expect(r.native.calls, contains('restoreNext'));
      expect(r.decks.fadeStartedAt, isNotNull);
    });

    test('a head that cannot be decoded falls back to the whole file, and the log says which path ran', () async {
      final r = await _Rig.make();
      r.native.headArmFailure = 'decode';
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _afterMix);

      expect(r.native.fullFetches, <String>['b'], reason: 'the whole song is fetched after all');
      expect(r.started, isTrue);
      expect(r.armLines.length, 2);
      expect(r.armLines.first, contains('result=refused reason=decode_head'));
      expect(r.armLines.first, contains('path=head'));
      expect(r.armLines.last, contains('result=armed'));
      expect(r.armLines.last, contains('path=fallback'));
      expect(r.native.calls, contains('arm /music/b.m4a'));
      expect(r.native.calls, contains('clipNext b'), reason: 'a whole file is clipped as before');
      expect(r.native.calls, isNot(contains('clipNextFromStream b')) /* the first attempt never got that far */);
    });

    test('a host that ignores Range is fetched whole, as before', () async {
      final r = await _Rig.make();
      r.native.headWhy = 'no_range';
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _afterMix);

      expect(r.native.fullFetches, <String>['b']);
      expect(r.started, isTrue);
      expect(r.armLines.single, contains('path=fallback'));
    });

    test('a complete cache file is preferred to a head', () async {
      final r = await _Rig.make();
      r.native.whole = '/music/b.m4a';
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _afterMix);

      expect(r.started, isTrue);
      expect(r.native.calls.any((c) => c.startsWith('armFromHead')), isFalse);
      expect(r.native.calls, contains('arm /music/b.m4a'));
      expect(r.native.calls, contains('clipNext b'));
      expect(r.armLines.single, contains('path=file'));
    });

    test('ten songs in a row, no seeks, the head arriving at 100 KB/s: the native mixer takes at least nine pairs',
        () async {
      final r = await _Rig.make();
      r.native.headKBps = 100;
      var native = 0;
      var legacy = 0;
      for (var i = 0; i < 10; i++) {
        r.newSong('s$i', 's${i + 1}');
        await r.run(0, _afterMix, stepMs: 250);
        if (r.started) {
          native++;
        } else if (r.decks.fadeStartedAt != null) {
          legacy++;
        }
      }
      expect(native, greaterThanOrEqualTo(9), reason: '$native native, $legacy legacy');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('one engine: when the legacy engine is used, the pair line says why', () {
    test('an arm the sink refused', () async {
      final r = await _Rig.make();
      r.native.armResult = null;
      r.native.headArmFailure = 'timeout';
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _takeover + 2000);
      expect(r.pairLines.single, contains('engine=legacy'));
      expect(r.pairLines.single, contains('reason=timeout'));
    });

    test('too little time to arm', () async {
      final r = await _Rig.make();
      await r.run(0, 12000);
      await r.seek(_takeover - 2000);
      await r.run(_takeover - 2000, _takeover + 2000);
      expect(r.pairLines.single, contains('engine=legacy'));
      expect(r.pairLines.single, contains('reason=too_late'));
    });

    test('casting, repeat one and album-gapless pairs are not the native mixer\'s and say so', () async {
      for (final (ctx, why) in <(TransitionContext, String)>[
        (const TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: _songMs, casting: true), 'casting'),
        (const TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: _songMs, repeatOne: true), 'repeat_one'),
        (
          const TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: _songMs, albumSequential: true),
          'album_gapless'
        ),
      ]) {
        final r = await _Rig.make();
        r.hooks.ctx = ctx;
        await r.run(0, 12000);
        expect(r.pairLines.single, contains('reason=$why'), reason: why);
        expect(r.pairLines.single, isNot(contains('native_not_armed')));
      }
    });

    test('no pair that is mixed by the legacy engine is explained as native_not_armed', () async {
      for (final failure in <String>['timeout', 'sink_resetting', 'no-sink', 'latency', 'plan']) {
        final r = await _Rig.make();
        r.native.headArmFailure = failure;
        await r.run(0, 12000);
        await r.seek(_takeover - 25000);
        await r.run(_takeover - 25000, _takeover + 2000);
        expect(r.pairLines.single, contains('reason=$failure'), reason: failure);
      }
    });

    TrackAnalysis region(String id, {required bool tail}) => TrackAnalysis(
          trackId: id,
          durationMs: _songMs,
          bpm: 120,
          beatConfidence: tail ? 0.9 : 0.85,
          beatsMs: List<int>.generate(40, (i) => (tail ? 170000 : 0) + 500 * i),
          downbeatsMs: List<int>.generate(10, (i) => (tail ? 170000 : 0) + 2000 * i),
          key: tail ? '8A' : '9A',
          keyConf: 0.7,
          integratedLufs: -13,
          levelsLufs: List<double>.filled(30, -13),
          src: TrackAnalysis.srcRegion,
          regionFromMs: tail ? 165000 : 0,
          regionToMs: tail ? _songMs : 45000,
        );

    test('region rows are used as the role they cover, and the log says src=region', () async {
      final r = await _Rig.make();
      r.hooks.analyses['a'] = region('a', tail: true);
      r.hooks.analyses['b'] = region('b', tail: false);
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _afterMix);
      expect(r.armLines.first, contains('src=region/region conf=0.90/0.85 key=8A/9A'));
      expect(r.started, isTrue);
    });

    test('a region row is no row at all for the role it does not cover', () async {
      final r = await _Rig.make();
      r.hooks.analyses['a'] = region('a', tail: false); // the playing song's HEAD says nothing of its end
      r.hooks.analyses['b'] = region('b', tail: true); // the incoming song's TAIL says nothing of its start
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _afterMix);
      expect(r.armLines.first, contains('src=none/none conf=-/-'));
    });

    test('the AUTOMIX lines carry the analysis fields', () async {
      final r = await _Rig.make();
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _takeover - 15000);
      final arm = r.armLines.single;
      expect(arm, matches(RegExp(r'path=head src=none/none conf=-/- key=-/- cue=n analysisLeadMs=-?\d+ seekedMs=\d+')));
      expect(arm, matches(RegExp(r'fetch=head bytes=\d+ kbps=\d+ ttfbMs=\d+ ranged=y chunks=\d+')));
    });
  });

  group('edge cases of the native path', () {
    Future<_Rig> armed() async {
      final r = await _Rig.make();
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _takeover - 15000);
      expect(r.native.armed, isTrue, reason: 'precondition: armed');
      return r;
    }

    test('a seek while the arm is in flight: the arm that finishes late is taken back, nothing is clipped', () async {
      final r = await _Rig.make();
      r.native.armGate = Completer<void>();
      await r.run(0, 12000);
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _takeover - 16000); // the arm begins 17 s out for a pair not yet measured
      expect(r.native.calls.where((c) => c.startsWith('armFromHead')).length, 1);
      expect(r.engine.phase, TransitionPhase.arming);

      await r.seek(_takeover - 30000); // the listener sought again, mid-arm
      r.native.armGate!.complete();
      await pumpEventQueue();
      expect(r.native.calls, contains('abort bail'));
      expect(r.native.calls.where((c) => c == 'clipNextFromStream b'), isEmpty,
          reason: 'the stale arm clipped nothing');
    });

    test('a seek after the arm, before the takeover: abort, the next item is put back, and the pair is armed again',
        () async {
      final r = await armed();
      r.native.calls.clear();
      await r.seek(_takeover - 20000);
      expect(r.native.calls, contains('abort bail'));
      await r.run(_takeover - 20000, _takeover - 12000);
      expect(r.native.calls.where((c) => c.startsWith('armFromHead')).length, 1, reason: 'armed again');
      expect(r.native.calls.where((c) => c == 'clipNextFromStream b').length, 1);
      await r.run(_takeover - 12000, _afterMix);
      expect(r.started, isTrue);
    });

    test('next or previous while armed: abort and restore, no stale mix', () async {
      final r = await armed();
      r.native.calls.clear();
      r.decks.current = 'x';
      await r.step(300);
      expect(r.native.calls, containsAll(<String>['abort bail', 'restoreNext']));
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.started, isFalse);
    });

    test('a seek in the middle of the mix, before the handoff: the sink is told, the legacy engine does not start',
        () async {
      final r = await armed();
      await r.run(_takeover - 15000, _takeover + 1000);
      expect(r.engine.phase, TransitionPhase.fading);
      expect(r.engine.ui.value.handedOff, isFalse);
      r.native.calls.clear();
      await r.seek(_takeover - 30000);
      expect(r.native.calls, contains('abort bail'));
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.hooks.settled.last, isFalse);
      expect(r.decks.fadeStartedAt, isNull);
    });

    test('a seek after the handoff: the sink is told, the engine goes idle', () async {
      final r = await armed();
      await r.run(_takeover - 15000, _takeover + 3500);
      r.native.controller.add(NativeMixEvent(type: NativeMixEventType.handoff, id: r.native.armedPlan!.id));
      await r.step(100);
      expect(r.engine.ui.value.handedOff, isTrue);
      r.native.calls.clear();
      await r.seek(40000);
      expect(r.native.calls, contains('abort bail'));
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.decks.calls, isNot(contains('playStandby')));
    });

    test('the queue changes under an armed mix: abort, restore, and the NEW pair is armed, never the stale B', () async {
      final r = await armed();
      r.native.calls.clear();
      r.hooks.ctx = const TransitionContext(currentId: 'a', nextId: 'c', nextDurationMs: _songMs);
      await r.step(300);
      expect(r.native.calls, containsAll(<String>['abort bail', 'restoreNext']));

      await r.run(r.decks.pos, _afterMix);
      expect(r.native.headFetches, <String>['b', 'c'], reason: 'the new next song has its own head fetched');
      expect(r.native.armedPlan!.inId, 'c');
      expect(r.native.armedFile, '/cache/c.m4a.head');
      expect(r.native.calls, contains('clipNextFromStream c'));
      expect(r.native.calls, isNot(contains('clipNextFromStream b')));
      expect(r.started, isTrue);
    });

    test('a queue reorder while B\'s head is still coming: B\'s late head is ignored, C is armed', () async {
      final r = await _Rig.make();
      final held = Completer<NativePrefetch>();
      r.native.heldHeads['b'] = held;
      await r.run(0, 12000);
      expect(r.native.headFetches, <String>['b']);

      r.hooks.ctx = const TransitionContext(currentId: 'a', nextId: 'c', nextDurationMs: _songMs);
      await r.run(12000, 20000);
      expect(r.native.headFetches, <String>['b', 'c']);

      held.complete(const NativePrefetch('/cache/b.m4a.head', 'done',
          fetch: NativeFetch(kind: 'head', bytes: 1000, ms: 10, ranged: true, chunks: 1, coverMs: 45000)));
      await r.seek(_takeover - 25000);
      await r.run(_takeover - 25000, _afterMix);
      expect(r.native.armedFile, '/cache/c.m4a.head');
      expect(r.native.armedPlan!.inId, 'c');
      expect(r.started, isTrue);
    });

    test('a pause in the middle of the overlap freezes the mix and playback resumes it: no abort, no double audio',
        () async {
      final r = await armed();
      await r.run(_takeover - 15000, _takeover + 2000);
      expect(r.engine.phase, TransitionPhase.fading);
      final progress = r.engine.ui.value.progress;
      r.native.calls.clear();

      r.decks.playing = false; // audio focus lost, or the headphones came out
      for (var i = 0; i < 2400; i++) {
        await r.step(25); // a minute
      }
      expect(r.engine.phase, TransitionPhase.fading, reason: 'the sink holds the render; the engine waits');
      expect(r.engine.ui.value.progress, progress);
      expect(r.native.calls, isNot(contains('restoreNext')), reason: 'B\'s clip stays where the render will land');
      expect(r.native.calls.any((c) => c.startsWith('abort')), isFalse);

      r.decks.playing = true;
      await r.run(r.decks.pos, _afterMix);
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.hooks.settled.last, isTrue, reason: 'the mix completed');
      expect(r.decks.calls, isEmpty, reason: 'no legacy deck was ever involved');
    });

    test('a pause before the takeover: the mix still starts at the takeover after the resume', () async {
      final r = await armed();
      r.decks.playing = false;
      for (var i = 0; i < 2400; i++) {
        await r.step(25);
      }
      expect(r.engine.phase, TransitionPhase.arming);
      expect(r.started, isFalse);
      r.decks.playing = true;
      await r.run(r.decks.pos, _afterMix);
      expect(r.started, isTrue);
      expect(r.hooks.settled.last, isTrue);
    });

    test('the engine\'s timers are not frame-driven, so a backgrounded or locked app arms on time', () {
      final source = File('lib/services/transition/transition_engine.dart').readAsStringSync();
      for (final frame in <String>[
        'SchedulerBinding',
        'WidgetsBinding',
        'Ticker',
        'addPostFrameCallback',
        'AnimationController',
        'scheduleFrame',
      ]) {
        expect(source.contains(frame), isFalse, reason: 'the engine must not wait for a frame ($frame)');
      }
      expect(source.contains('Timer('), isTrue, reason: 'it runs on dart:async timers, which a locked screen keeps');
    });
  });
}
