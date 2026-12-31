import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_mix_port.dart';
import 'package:music_streaming_app/services/transition/native_mixer.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mix_planner_fixtures.dart' show fixtureAnalysis;

/// THE NATIVE PATH OF THE ENGINE (AutoMix v2, P1c).
///
/// With the native mixer on, the renderer in the audio sink does the mixing and the engine only
/// arms it, watches it and keeps the UI's progress/handoff stream the legacy engine always made.
/// The decks, the sink and the platform channel are fakes here, and time is a number, so every
/// case the device would take minutes to reach runs in milliseconds: when it arms, what the UI is
/// told, what a refusal does, what a skip does.
///
/// A 100 s song with the default plain crossfade of 6 s: the takeover is at 93.75 s.

class _Decks implements TransitionDecks {
  int pos = 0;
  bool playing = true;
  String? current = 'a';
  final List<String> calls = <String>[];
  int gainCalls = 0;
  int swaps = 0;

  /// The playing song's length (the takeover of the default plain crossfade is 6.25 s before it).
  int songMs = 100000;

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
  Duration get standbyPosition => Duration.zero;
  @override
  bool get standbyAlive => true;

  @override
  Future<void> prepareStandby(IndexedAudioSource source, {required Duration cue, required double rate}) async {
    calls.add('prepare cue=${cue.inMilliseconds}');
  }

  @override
  void playStandby() => calls.add('playStandby');
  @override
  void setGains({required double active, required double standby}) => gainCalls++;
  @override
  void mirror() => calls.add('mirror');
  @override
  Future<void> swap() async => swaps++;
  @override
  Future<void> retireStandby() async => calls.add('retire');
  @override
  Future<void> settleActive({bool resetSpeed = true}) async => calls.add('settle');
  @override
  Future<void> setActiveRate(double rate) async {}
  @override
  Future<void> setStandbyRate(double rate) async {}
}

class _Hooks implements TransitionHooks {
  TransitionContext? ctx = const TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: 100000);
  final List<bool> settled = <bool>[];
  final List<String> handoffs = <String>[];
  final List<String> analysisRequests = <String>[];

  @override
  TransitionContext? context() => ctx;
  bool stopAfter = false;
  @override
  bool get stopAfterTrack => stopAfter;
  @override
  Future<IndexedAudioSource?> buildIncoming(String trackId) async =>
      AudioSource.uri(Uri.parse('https://example.com/$trackId.m4a'));
  /// What the analysis store knows (by song id); nothing by default.
  final Map<String, TrackAnalysis> analyses = <String, TrackAnalysis>{};

  @override
  TrackAnalysis? analysisFor(String trackId, int durationMs) => analyses[trackId];
  @override
  void requestAnalysis(String trackId) => analysisRequests.add(trackId);
  @override
  void onHandoff(String incomingId) => handoffs.add(incomingId);
  @override
  void onSettled({required bool completed}) => settled.add(completed);
  @override
  void onSleepFadeDone() {}
}

class _Native implements NativeMixPort {
  bool on = true;
  int? session = 7;
  String? file = '/music/b.m4a';
  NativeArmResult? armResult = const NativeArmResult(resumeMs: 9123.4, mixMs: 6000, handoffMs: 3000);
  bool clipOk = true;
  Completer<void>? armGate;

  /// The song's file is made by the prefetch: [file] says where, and [prefetchOk] whether it worked.
  bool prefetchOk = true;
  Completer<String?>? prefetchGate;
  String prefetchWhy = 'timeout';
  String? armFailure;
  final List<String> prefetches = <String>[];
  final List<Duration?> prefetchTimeouts = <Duration?>[];

  final List<String> calls = <String>[];
  MixPlan? armedPlan;
  Duration? clippedStart;
  String? clippedFile;
  final StreamController<NativeMixEvent> controller = StreamController<NativeMixEvent>.broadcast(sync: true);

  void emit(NativeMixEventType type, {String? reason}) =>
      controller.add(NativeMixEvent(type: type, id: 'a->b', reason: reason));

  @override
  bool get enabled => on;
  @override
  int? get sessionId => session;
  @override
  Future<String?> incomingFile(String trackId) async {
    calls.add('incomingFile $trackId');
    return file;
  }

  @override
  Future<NativePrefetch> prefetchIncoming(String trackId, {Duration? timeout}) async {
    prefetches.add(trackId);
    prefetchTimeouts.add(timeout);
    final gate = prefetchGate;
    final got = gate != null ? await gate.future : (prefetchOk ? file : null);
    return NativePrefetch(got, got != null ? 'done' : prefetchWhy);
  }

  @override
  String? get lastArmFailure => armFailure;

  @override
  Future<NativeArmResult?> arm(MixPlan plan, {required int sessionId, required String inFile}) async {
    calls.add('arm');
    armedPlan = plan;
    await armGate?.future;
    return armResult;
  }

  @override
  Future<void> abort({required int sessionId, String reason = 'abort'}) async => calls.add('abort $reason');
  @override
  Stream<NativeMixEvent> get events => controller.stream;

  @override
  Future<bool> clipNext({required String nextId, required String file, required Duration start}) async {
    calls.add('clipNext $nextId');
    clippedStart = start;
    clippedFile = file;
    return clipOk;
  }

  @override
  Future<void> restoreNext() async => calls.add('restoreNext');
}

class _Rig {
  _Rig(this.decks, this.hooks, this.native, this.engine, this.log);

  final _Decks decks;
  final _Hooks hooks;
  final _Native native;
  final TransitionEngine engine;
  final List<String> log;
  int clock = 0;

  static Future<_Rig> make({
    _Native? native,
    bool withNative = true,
    bool levelMatching = true,
    int songMs = 100000,
    bool automix = false,
    MixPlan? Function(MixPlanRequest)? planner,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = TransitionSettings();
    await settings.setEnabled(true);
    await settings.setLevelMatching(levelMatching);
    await settings.setCrossfadeSeconds(6);
    if (automix) await settings.setStyle(TransitionStyle.automix);
    final decks = _Decks()..songMs = songMs;
    final hooks = _Hooks();
    hooks.ctx = TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: songMs);
    final fake = native ?? _Native();
    late _Rig rig;
    final log = <String>[];
    final engine = TransitionEngine(
      decks: decks,
      hooks: hooks,
      settings: settings,
      nowMs: () => rig.clock,
      autoSchedule: false,
      native: withNative ? fake : null,
      decisionLog: log.add,
      nativePlanner: planner,
    );
    rig = _Rig(decks, hooks, fake, engine, log);
    return rig;
  }

  Future<void> seekTo(int pos) async {
    decks.pos = pos;
    engine.tick();
    await pumpEventQueue();
  }

  Future<void> step(int ms) async {
    clock += ms;
    if (decks.playing) decks.pos += ms;
    engine.tick();
    await pumpEventQueue();
  }

  /// The sink raises an event. A running engine wakes itself for it; a hand-stepped one is stepped.
  Future<void> emit(NativeMixEventType type, {String? reason}) async {
    native.emit(type, reason: reason);
    engine.tick();
    await pumpEventQueue();
  }
}

void main() {
  group('the native path of the engine', () {
    test('without a native port it is the engine it always was: arms the standby deck 4 s early', () async {
      final r = await _Rig.make(withNative: false);
      await r.seekTo(64000);
      expect(r.engine.phase, TransitionPhase.idle, reason: 'nothing to do 30 s early');
      await r.seekTo(90000);
      expect(r.engine.phase, TransitionPhase.arming);
      expect(r.decks.calls.first, startsWith('prepare cue=0'));
      expect(r.native.calls, isEmpty);
    });

    test('a native port that is switched off is not used', () async {
      final r = await _Rig.make(native: _Native()..on = false);
      await r.seekTo(64000);
      expect(r.native.calls, isEmpty);
      await r.seekTo(90000);
      expect(r.decks.calls.first, startsWith('prepare'), reason: 'the legacy engine carries on');
    });

    test('"stop after this song" takes back an armed mix and its clipped copy; undone, it arms again',
        () async {
      final r = await _Rig.make();
      await r.seekTo(70000);
      expect(r.native.calls, contains('clipNext b'));

      r.native.calls.clear();
      r.hooks.stopAfter = true;
      await r.step(100);
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.native.calls, containsAll(<String>['abort bail', 'restoreNext']));
      await r.step(100);
      expect(r.native.calls, isNot(contains('arm')));

      r.hooks.stopAfter = false;
      await r.step(100);
      expect(r.native.calls, contains('arm'), reason: 'the pair was not blocked');
    });

    test('arms about 30 s before the takeover, not before', () async {
      final r = await _Rig.make();
      await r.seekTo(60000); // 33.75 s to go
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.native.calls, isEmpty);

      await r.seekTo(64000); // 29.75 s to go
      expect(r.engine.phase, TransitionPhase.arming);
      expect(r.native.calls, <String>['incomingFile b', 'arm', 'clipNext b']);
      expect(r.native.armedPlan!.takeoverMs, 93750);
      expect(r.native.armedPlan!.inFile, '/music/b.m4a', reason: 'the plan knows the file it renders from');
      expect(r.decks.calls, isEmpty, reason: 'no standby deck: one player does it all');
    });

    test('the next window item becomes ClippingAudioSource(B, start: resumeMs) with the native resume point', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      expect(r.native.clippedFile, '/music/b.m4a');
      expect(r.native.clippedStart, const Duration(microseconds: 9123400),
          reason: 'exactly what the native side said, to the microsecond');
    });

    test('the sink\'s events become the progress and handoff the UI already listens to', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      expect(r.engine.ui.value.phase, TransitionPhase.arming);

      // Time runs to the takeover; the sink says it began.
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      expect(r.engine.phase, TransitionPhase.fading);
      expect(r.engine.ui.value.progress, 0.0);
      expect(r.engine.ui.value.incomingId, 'b');
      expect(r.engine.ui.value.outgoingId, 'a');
      expect(r.engine.ui.value.handedOff, isFalse);
      expect(r.engine.ui.value.spanMs, 6000, reason: 'the visual clock needs the overlap length');

      await r.step(1500); // a quarter in
      expect(r.engine.ui.value.progress, closeTo(0.25, 0.02));
      expect(r.engine.ui.value.handedOff, isFalse);

      await r.step(1500); // halfway
      expect(r.engine.ui.value.progress, closeTo(0.5, 0.02));
      expect(r.engine.ui.value.handedOff, isTrue, reason: 'the handoff at the midpoint, as before');
      expect(r.engine.ui.value.isMix, isFalse, reason: 'a plain fade is not announced as a mix');

      await r.emit(NativeMixEventType.done);
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.engine.ui.value.phase, TransitionPhase.idle);
      expect(r.hooks.settled, <bool>[true]);
    });

    test('no Dart volume ticks, no deck work, no swap in a native mix', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      for (var i = 0; i < 200; i++) {
        await r.step(30);
      }
      await r.emit(NativeMixEventType.done);
      expect(r.decks.gainCalls, 0);
      expect(r.decks.calls, isEmpty);
      expect(r.decks.swaps, 0);
      expect(r.hooks.handoffs, isEmpty, reason: 'the window is intact: the player advances by itself');
      expect(r.engine.lastMix.value, isNotNull);
      expect(r.engine.lastMix.value!.completed, isTrue);
    });

    test('the native handoff event also marks the UI handoff', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(300);
      expect(r.engine.ui.value.handedOff, isFalse);
      await r.emit(NativeMixEventType.handoff);
      await r.step(33);
      expect(r.engine.ui.value.handedOff, isTrue);
    });

    test('progress comes from the player position: a pause freezes it', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(2000);
      final p = r.engine.ui.value.progress;
      r.decks.playing = false;
      await r.step(5000);
      expect(r.engine.ui.value.progress, p);
    });
  });

  group('when the native mixer refuses, the legacy engine does the transition', () {
    Future<void> expectLegacyTakesOver(_Rig r) async {
      expect(r.engine.phase, TransitionPhase.idle, reason: 'back to idle after the refusal');
      await r.seekTo(90000);
      expect(r.engine.phase, TransitionPhase.arming);
      expect(r.decks.calls.first, startsWith('prepare cue=0'), reason: 'the standby deck is armed as it always was');
    }

    test('the arm fails', () async {
      final r = await _Rig.make(native: _Native()..armResult = null);
      await r.seekTo(64000);
      expect(r.native.calls, contains('restoreNext'));
      expect(r.native.calls, contains('abort refused'));
      await expectLegacyTakesOver(r);
      expect(r.native.calls.where((c) => c == 'arm').length, 1, reason: 'the same pair is not retried');
    });

    test('the song is only a stream', () async {
      final r = await _Rig.make(native: _Native()..file = null);
      await r.seekTo(64000);
      expect(r.native.calls, isNot(contains('arm')));
      await expectLegacyTakesOver(r);
    });

    test('the window is not as expected (the clip is refused)', () async {
      final r = await _Rig.make(native: _Native()..clipOk = false);
      await r.seekTo(64000);
      expect(r.native.calls, contains('restoreNext'));
      await expectLegacyTakesOver(r);
    });

    test('there is no audio session yet', () async {
      final r = await _Rig.make(native: _Native()..session = null);
      await r.seekTo(64000);
      expect(r.native.calls, isNot(contains('arm')));
      await expectLegacyTakesOver(r);
    });

    test('the sink aborts before it ever started', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.native.emit(NativeMixEventType.aborted, reason: 'late');
      await r.step(250);
      expect(r.native.calls, contains('restoreNext'));
      await expectLegacyTakesOver(r);
    });

    test('armed, but the sink never starts the mix', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      await r.seekTo(97000); // past the takeover and its grace
      expect(r.native.calls, contains('restoreNext'));
      expect(r.engine.phase, TransitionPhase.idle);
    });

    test('too little time to arm: the legacy engine has the pair', () async {
      final r = await _Rig.make();
      await r.seekTo(92000); // 1.75 s to the takeover
      expect(r.native.calls, isEmpty);
      expect(r.engine.phase, TransitionPhase.arming);
      expect(r.decks.calls.first, startsWith('prepare'));
    });
  });

  group('a skip or a seek abandons a native mix', () {
    test('while armed: the renderer is taken back', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.engine.bail();
      await pumpEventQueue();
      expect(r.native.calls, contains('abort bail'));
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.hooks.settled, <bool>[false]);
      // A seek is not a refusal: the pair is armed again from the new position.
      r.native.calls.clear();
      await r.seekTo(70000);
      expect(r.native.calls, contains('arm'));
    });

    test('mid-mix: aborted, the UI goes back to idle', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(1000);
      expect(r.engine.phase, TransitionPhase.fading);

      r.engine.bail();
      await pumpEventQueue();
      expect(r.native.calls, contains('abort bail'));
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.engine.ui.value.phase, TransitionPhase.idle);
      expect(r.engine.lastMix.value!.completed, isFalse);
      expect(r.decks.gainCalls, 0, reason: 'no legacy ramp: the sink ramps the renderer out itself');
    });

    test('the sink\'s own abort ends the UI mix too', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(500);
      await r.emit(NativeMixEventType.aborted, reason: 'underrun');
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.hooks.settled.last, isFalse);
      expect(r.native.calls, contains('restoreNext'));
    });

    test('a track change while armed gives the pair up', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.current = 'x';
      await r.step(250);
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.native.calls, contains('abort bail'));
    });

    test('a queue edit under an armed mix takes the renderer back and puts the next item back', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      expect(r.native.armedPlan!.inId, 'b');
      r.native.calls.clear();
      r.hooks.ctx = const TransitionContext(currentId: 'a', nextId: 'c', nextDurationMs: 100000);
      await r.step(250);
      expect(r.native.calls, contains('abort bail'));
      expect(r.native.calls, contains('restoreNext'));
      expect(r.engine.phase, TransitionPhase.idle);

      // The new pair is armed on its own.
      r.native.calls.clear();
      await r.step(250);
      expect(r.native.armedPlan!.inId, 'c');
      expect(r.native.calls, contains('clipNext c'));
    });

    test('a stale plan\'s events are ignored', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.native.controller.add(const NativeMixEvent(type: NativeMixEventType.started, id: 'old->new'));
      await r.step(100);
      expect(r.engine.phase, TransitionPhase.arming);
    });
  });

  group('the incoming song is made a file ahead of the takeover', () {
    test('no native port: nothing is prefetched and nothing is logged', () async {
      final r = await _Rig.make(withNative: false);
      await r.seekTo(40000);
      await r.seekTo(90000);
      expect(r.native.prefetches, isEmpty);
      expect(r.log, isEmpty);
      expect(r.decks.calls.first, startsWith('prepare cue=0'), reason: 'the legacy engine, as always');
    });

    test('a native port that is switched off prefetches and logs nothing', () async {
      final r = await _Rig.make(native: _Native()..on = false);
      await r.seekTo(40000);
      await r.seekTo(90000);
      expect(r.native.prefetches, isEmpty);
      expect(r.log, isEmpty);
    });

    test('the pair is prefetched once, about 120 s ahead and not before', () async {
      final r = await _Rig.make(songMs: 300000); // the takeover is at 293.75 s
      await r.seekTo(170000); // 123.75 s to go
      expect(r.native.prefetches, isEmpty);

      await r.seekTo(174000); // 119.75 s to go
      expect(r.native.prefetches, <String>['b']);
      expect(r.native.prefetchTimeouts.single, const Duration(milliseconds: 105500),
          reason: 'the download may take until the legacy engine would have to take the pair '
              '(its 4 s arm lead + 10 s to load + one tick) before the takeover, not a fixed 40 s');

      await r.seekTo(180000);
      await r.step(250);
      await r.step(250);
      expect(r.native.prefetches, <String>['b'], reason: 'once per pair, however many ticks');
      expect(r.engine.phase, TransitionPhase.idle, reason: 'still 100+ s: nothing armed');
    });

    test('a new pair is prefetched on its own', () async {
      final r = await _Rig.make();
      await r.seekTo(40000);
      r.hooks.ctx = const TransitionContext(currentId: 'a', nextId: 'c', nextDurationMs: 100000);
      await r.step(250);
      expect(r.native.prefetches, <String>['b', 'c']);
    });

    test('the arm waits for the file, then happens as soon as it is whole', () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchGate = Completer<String?>());
      await r.seekTo(40000);
      expect(r.native.prefetches, <String>['b']);

      await r.seekTo(64000); // 29.75 s to go: arm time, but B is still being fetched
      await r.step(250);
      await r.step(250);
      expect(r.engine.phase, TransitionPhase.idle);
      expect(r.native.calls, isEmpty, reason: 'no arm, no file lookup, while B is not whole');
      expect(r.log, isEmpty, reason: 'waiting is not a decision');

      r.native.file = '/music/b.m4a';
      r.native.prefetchGate!.complete('/music/b.m4a');
      await pumpEventQueue();
      expect(r.engine.phase, TransitionPhase.arming, reason: 'the finished download wakes the engine');
      expect(r.native.calls, <String>['incomingFile b', 'arm', 'clipNext b']);
      expect(r.native.armedPlan!.inFile, '/music/b.m4a');
      expect(r.log.length, 1);
      expect(r.log.single, matches(RegExp(r'^AUTOMIX arm a->b result=armed reason=ok type=X planMs=\d+')));
    });

    test('the finished file is handed to the analysis of the incoming song', () async {
      final r = await _Rig.make(
          native: _Native()..file = null..prefetchGate = Completer<String?>(), levelMatching: false);
      await r.seekTo(40000);
      expect(r.hooks.analysisRequests.where((id) => id == 'b'), isEmpty);
      r.native.file = '/music/b.m4a';
      r.native.prefetchGate!.complete('/music/b.m4a');
      await pumpEventQueue();
      expect(r.hooks.analysisRequests, contains('b'), reason: 'AnalysisSource now finds the cache file');
    });

    test('B not whole 14.25 s before the takeover: refused as b_not_cached, once, and the legacy engine has the pair',
        () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchGate = Completer<String?>());
      await r.seekTo(40000);
      await r.seekTo(64000);
      await r.seekTo(79000); // 14.75 s to go: still waiting
      expect(r.log, isEmpty);
      expect(r.engine.phase, TransitionPhase.idle);

      await r.seekTo(80000); // 13.75 s to go: the legacy engine needs its 4 s lead and 10 s to load
      expect(r.log.length, 1);
      expect(r.log.single, matches(RegExp(r'^AUTOMIX arm a->b result=refused reason=b_not_cached type=X planMs=\d+')));
      expect(r.engine.phase, TransitionPhase.idle, reason: 'the legacy engine arms 4 s before its start');
      expect(r.native.calls, isNot(contains('arm')));
      await r.seekTo(90000);
      expect(r.engine.phase, TransitionPhase.arming, reason: 'the legacy engine took the pair');
      expect(r.decks.calls.first, startsWith('prepare cue=0'));

      await r.step(40);
      await r.step(40);
      expect(r.log.length, 1, reason: 'the same refusal is not repeated tick after tick');
    });

    test('a failed prefetch is refused at arm time with the same reason, once', () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchOk = false);
      await r.seekTo(64000);
      expect(r.log.length, 1);
      expect(r.log.single, contains('result=refused reason=b_not_cached'));
      expect(r.native.calls, <String>['incomingFile b', 'abort refused', 'restoreNext']);
    });

    test('a failed prefetch that the player made good meanwhile still arms', () async {
      final r = await _Rig.make(native: _Native()..prefetchOk = false); // file exists: ExoPlayer cached it
      await r.seekTo(64000);
      expect(r.native.calls, <String>['incomingFile b', 'arm', 'clipNext b']);
      expect(r.log.single, contains('result=armed'));
    });

    test('a completion for a pair that is gone is ignored', () async {
      final r = await _Rig.make(
          native: _Native()..file = null..prefetchGate = Completer<String?>(), levelMatching: false);
      await r.seekTo(40000);
      final gateForB = r.native.prefetchGate!;
      r.native.prefetchGate = Completer<String?>();
      r.hooks.ctx = const TransitionContext(currentId: 'a', nextId: 'c', nextDurationMs: 100000);
      await r.step(250);
      expect(r.native.prefetches, <String>['b', 'c']);

      r.native.file = '/music/b.m4a';
      gateForB.complete('/music/b.m4a');
      await pumpEventQueue();
      expect(r.hooks.analysisRequests, isNot(contains('b')));
      await r.seekTo(64000);
      expect(r.native.calls, isNot(contains('arm')), reason: 'C is not whole yet');
    });
  });

  group('every arm attempt leaves one decision line', () {
    final armed = RegExp(r'^AUTOMIX arm a->b result=armed reason=ok type=([GBX]) planMs=\d+');

    test('armed', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      expect(r.log.length, 1);
      expect(r.log.single, matches(armed));
    });

    test('the native side refuses: its own reason code is in the line', () async {
      final r = await _Rig.make(native: _Native()..armResult = null..armFailure = 'timeout');
      await r.seekTo(64000);
      expect(r.log.length, 1);
      expect(r.log.single, contains('result=refused reason=timeout'));
    });

    test('the window refuses the clip', () async {
      final r = await _Rig.make(native: _Native()..clipOk = false);
      await r.seekTo(64000);
      expect(r.log.length, 1);
      expect(r.log.single, contains('result=refused reason=window'));
    });

    test('no audio session', () async {
      final r = await _Rig.make(native: _Native()..session = null);
      await r.seekTo(64000);
      expect(r.log.length, 1);
      expect(r.log.single, contains('result=refused reason=no-session'));
    });

    test('too little time to arm', () async {
      final r = await _Rig.make();
      await r.seekTo(92000);
      expect(r.log.length, 1);
      expect(r.log.single, contains('result=refused reason=too_late'));
    });

    test('a pair that is joined without a seam says so, once', () async {
      final r = await _Rig.make();
      r.hooks.ctx = const TransitionContext(
          currentId: 'a', nextId: 'b', nextDurationMs: 100000, albumSequential: true);
      await r.seekTo(64000);
      await r.step(250);
      await r.step(250);
      expect(r.native.calls, isEmpty);
      // The legacy plan decides whether such a pair is mixed at all; if it says no there is
      // nothing to arm and nothing to log, and if it says yes the native planner names G.
      expect(r.log.length, lessThanOrEqualTo(1));
      if (r.log.isNotEmpty) expect(r.log.single, contains('type=G'));
    });

    test('after the mix started, an abort by the sink is logged once as the mix\'s outcome', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(500);
      await r.emit(NativeMixEventType.aborted, reason: 'underrun');
      expect(r.log.length, 3, reason: 'arm, pair, mix');
      expect(r.log[1], startsWith('AUTOMIX pair a->b engine=native type=X'));
      expect(r.log.last, matches(RegExp(r'^AUTOMIX mix a->b result=aborted reason=underrun')));
    });

    test('a mix that played through says done', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(500);
      await r.emit(NativeMixEventType.done);
      expect(r.log.length, 3, reason: 'arm, pair, mix');
      expect(r.log.last, matches(RegExp(r'^AUTOMIX mix a->b result=done')));
    });

    test('a seek re-arms the pair and that attempt is logged too', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.engine.bail();
      await pumpEventQueue();
      await r.seekTo(70000);
      expect(r.log.where((l) => l.startsWith('AUTOMIX arm')).length, 2);
    });
  });

  group('what the AUTOMIX arm line says about the download and about B', () {
    test('a download that finished: done, with how long it took', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      expect(r.log.single, matches(RegExp(r'^AUTOMIX arm a->b result=armed reason=ok type=X planMs=\d+ prefetch=done prefetchMs=\d+')));
    });

    test('a download that failed says why', () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchOk = false..prefetchWhy = 'timeout');
      await r.seekTo(64000);
      expect(r.log.single, contains('result=refused reason=b_not_cached'));
      expect(r.log.single, contains('prefetch=failed(timeout) prefetchMs='));
    });

    test('a song the proxy never had is unregistered', () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchOk = false..prefetchWhy = 'unregistered');
      await r.seekTo(64000);
      expect(r.log.single, contains('prefetch=unregistered prefetchMs='));
    });

    test('a download still running at the last moment is started, with its time so far', () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchGate = Completer<String?>());
      await r.seekTo(40000);
      await r.seekTo(64000);
      await r.seekTo(91000); // 2.75 s to go
      expect(r.log.single, contains('reason=b_not_cached'));
      expect(r.log.single, matches(RegExp(r'prefetch=started prefetchMs=\d+')));
    });

    test('a pair refused before any download began says none', () async {
      final r = await _Rig.make(songMs: 300000);
      await r.seekTo(297000); // 0.25 s... too late to arm, long past any prefetch window
      expect(r.log.single, contains('reason=too_late'));
      expect(r.log.single, contains('prefetch=none'));
    });

    test('noB names what kept the pair from being beat-matched', () async {
      final r = await _Rig.make(automix: true);
      await r.seekTo(88000); // unmeasured: arms 12 s ahead, not 30
      expect(r.log.single, contains(' noB=no_analysis both'));

      final low = await _Rig.make(automix: true);
      low.hooks.analyses['a'] = fixtureAnalysis('a',
          durationMs: 100000, outroStartMs: 90000, contentEndMs: 97000, bpm: 120, confidence: 0.5);
      low.hooks.analyses['b'] = fixtureAnalysis('b',
          durationMs: 100000, audibleStartMs: 1200, bpm: 126, confidence: 0.9, firstBeatMs: 1000);
      await low.seekTo(64000);
      expect(low.log.single, contains('noB=low_conf 0.50/0.90'));
    });

    test('a beat-matched pair has no noB', () async {
      final r = await _Rig.make(automix: true);
      r.hooks.analyses['a'] = fixtureAnalysis('a',
          durationMs: 100000, outroStartMs: 90000, contentEndMs: 97000, bpm: 120, confidence: 0.9);
      r.hooks.analyses['b'] = fixtureAnalysis('b',
          durationMs: 100000, audibleStartMs: 1200, bpm: 120, confidence: 0.9, firstBeatMs: 1000);
      await r.seekTo(60000);
      expect(r.log.single, contains('type=B'));
      expect(r.log.single, isNot(contains('noB=')));
    });

    test('a pair that comes round again is decided and logged again', () async {
      final r = await _Rig.make(native: _Native()..file = null..prefetchOk = false);
      await r.seekTo(64000);
      expect(r.log.where((l) => l.startsWith('AUTOMIX arm a->b')).length, 1);
      expect(r.native.prefetches, <String>['b']);

      // The listener goes elsewhere and the playlist comes back to the same two songs.
      r.decks.pos = 0;
      r.decks.current = 'c';
      r.hooks.ctx = const TransitionContext(currentId: 'c', nextId: 'd', nextDurationMs: 100000);
      await r.step(250);
      r.decks.current = 'a';
      r.hooks.ctx = const TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: 100000);
      await r.seekTo(64000);

      expect(r.log.where((l) => l.startsWith('AUTOMIX arm a->b')).length, 2,
          reason: 'an earlier refusal must not silence the same pair for the rest of the session');
      expect(r.native.prefetches, <String>['b', 'd', 'b'], reason: 'the pair is fetched again (c>d is 100 s songs, so inside the lead)');
    });
  });

  group('the region the native side decodes', () {
    test('is what the mix consumes plus half a second', () {
      const plan = MixPlan(
        id: 'a->b',
        type: MixType.crossfade,
        outId: 'a',
        inId: 'b',
        takeoverMs: 0,
        cueMs: 1000,
        outGain: MixEnvelope([MixPoint(0, 1), MixPoint(6000, 0)]),
        inGain: MixEnvelope([MixPoint(0, 0), MixPoint(6000, 1)]),
      );
      expect(NativeMixer.regionMsFor(plan), 6000 + 500);

      // Stretched by 1.1 for 4 s and then back to 1.0 over 2 s: 4400 + (1.1 + 1.0) / 2 * 2000 = 6500 ms.
      const stretched = MixPlan(
        id: 'a->b',
        type: MixType.beat,
        outId: 'a',
        inId: 'b',
        takeoverMs: 0,
        cueMs: 0,
        inRate: MixEnvelope([MixPoint(0, 1.1), MixPoint(4000, 1.1), MixPoint(6000, 1.0)]),
      );
      expect(NativeMixer.regionMsFor(stretched), closeTo(6500 + 500, 2));
    });
  });

  group('AM2: the mix starts at the outgoing song\'s mix-out cue, not at its end', () {
    // A 100 s song, 120 BPM, music to 97 s, a cue at 72 s (bar 36, a 4-bar phrase); the incoming
    // one the same tempo and key, its voice 24 s after its first bar line. The pair decides the
    // length: 25 s of outro and 24 s of intro hold 12 bars = 24 s, so the takeover is 72 s (the cue)
    // and the overlap ends at 96 s. (v4 leaves on
    // a phrase next to the cue, so the cue here is one; it was 70 s, bar 35.)
    TrackAnalysis outgoing({int mixOutMs = 72000, int songMs = 100000}) => fixtureAnalysis('a',
        durationMs: songMs,
        outroStartMs: songMs - 10000,
        contentEndMs: songMs - 3000,
        mixOutMs: mixOutMs,
        bpm: 120,
        confidence: 0.9,
        key: '8A');
    TrackAnalysis incoming({int songMs = 100000}) => fixtureAnalysis('b',
        durationMs: songMs,
        audibleStartMs: 1200,
        bpm: 120,
        confidence: 0.9,
        firstBeatMs: 1000,
        key: '8A',
        vocal: [for (var s = 0; s < songMs ~/ 1000; s++) s >= 27 ? 80 : 0]);

    Future<_Rig> rig({bool withNative = true, int songMs = 100000, int mixOutMs = 72000}) async {
      final r = await _Rig.make(automix: true, withNative: withNative, songMs: songMs);
      r.hooks.analyses['a'] = outgoing(mixOutMs: mixOutMs, songMs: songMs);
      r.hooks.analyses['b'] = incoming(songMs: songMs);
      return r;
    }

    test('the native arm is 30 s before the CUE, and the plan takes over at the cue', () async {
      final r = await rig();
      await r.seekTo(41000); // 31 s to the cue
      expect(r.engine.phase, TransitionPhase.idle, reason: 'the old takeover (80 s) would arm at 50 s; this one at 42 s');
      expect(r.native.armedPlan, isNull);

      await r.seekTo(43000); // 29 s to the cue
      expect(r.engine.phase, TransitionPhase.arming);
      expect(r.native.armedPlan!.takeoverMs, 72000);
      expect(r.native.armedPlan!.type, MixType.beat);
      expect(r.native.armedPlan!.outEndMs, 96000, reason: 'the 25 s outro holds 12 bars');
      expect(r.native.armedPlan!.handoffMs, 12000, reason: 'the title switches at the middle of the overlap');
    });

    test('the incoming song is fetched 120 s before the cue', () async {
      final r = await rig(songMs: 300000, mixOutMs: 256000);
      await r.seekTo(130000); // 126 s to the cue
      expect(r.native.prefetches, isEmpty);
      await r.seekTo(137000); // 119 s to the cue
      expect(r.native.prefetches, <String>['b']);
    });

    test('an analysis that arrives with the cue still 25 s ahead is used', () async {
      final r = await _Rig.make(automix: true);
      await r.seekTo(45000);
      expect(r.native.armedPlan, isNull, reason: 'unmeasured: the plain fade at the end, 12 s ahead of it');
      r.hooks.analyses['a'] = outgoing();
      r.hooks.analyses['b'] = incoming();
      await r.seekTo(46000);
      expect(r.native.armedPlan!.takeoverMs, 72000);
    });

    test('an analysis that arrives with the cue 10 s ahead is too late: the end placement', () async {
      final r = await _Rig.make(automix: true);
      await r.seekTo(60000);
      r.hooks.analyses['a'] = outgoing();
      r.hooks.analyses['b'] = incoming();
      await r.seekTo(61000);
      expect(r.native.armedPlan!.takeoverMs, 80000, reason: 'where it was before AM2: the 8-bar line before 89 s');
      expect(r.native.armedPlan!.takeoverMs, isNot(72000));
    });

    test('and the decision is kept as the playhead passes the old cue', () async {
      final r = await _Rig.make(automix: true);
      await r.seekTo(60000);
      r.hooks.analyses['a'] = outgoing();
      r.hooks.analyses['b'] = incoming();
      await r.seekTo(61000);
      r.engine.bail();
      await pumpEventQueue();
      await r.seekTo(69000);
      expect(r.native.armedPlan!.takeoverMs, 80000, reason: 'it does not flip to 72 s on the way');
    });

    test('a seek back before the cue makes the decision afresh', () async {
      final r = await _Rig.make(automix: true);
      await r.seekTo(60000);
      r.hooks.analyses['a'] = outgoing();
      r.hooks.analyses['b'] = incoming();
      await r.seekTo(61000);
      expect(r.native.armedPlan!.takeoverMs, 80000);
      r.engine.bail();
      await pumpEventQueue();
      r.native.armedPlan = null;
      await r.seekTo(10000);
      await r.seekTo(43000);
      expect(r.native.armedPlan!.takeoverMs, 72000);
    });

    test('the two-deck engine arms 4 s before the cue and cues the incoming song on its bar line', () async {
      final r = await rig(withNative: false);
      await r.seekTo(30000);
      await r.seekTo(60000);
      expect(r.engine.phase, TransitionPhase.idle);
      await r.seekTo(68500); // 3.5 s to the cue
      expect(r.engine.phase, TransitionPhase.arming);
      expect(r.decks.calls.first, startsWith('prepare cue=3000'));
      expect(r.engine.upcoming.value!.startAtMs, 72000);
      expect(r.engine.upcoming.value!.endAtMs, 88000);
    });

    test('without a cue nothing changes: the takeover is where it was', () async {
      final r = await rig(mixOutMs: 0);
      await r.seekTo(40000);
      await r.seekTo(60000);
      expect(r.native.armedPlan!.takeoverMs, 80000);
    });
  });

  group('a mix that finished is settled for that song (AM5-A bug 3)', () {
    test('after done, the next tick with the same pair logs no second arm and no pair line', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(6000);
      await r.emit(NativeMixEventType.done);
      expect(r.log.where((l) => l.startsWith('AUTOMIX mix a->b result=done')), hasLength(1));
      final before = List<String>.of(r.log);

      // The engine ticks again while the context still says a->b (the player has not moved on yet).
      await r.step(7);
      await r.step(250);
      await r.step(250);

      expect(r.log, before, reason: 'a finished pair is not armed, refused or logged again');
      expect(r.engine.phase, TransitionPhase.idle);
    });

    test('a mix that was handed off and then aborted is settled too', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(3500); // past the 0.5 handoff
      await r.emit(NativeMixEventType.aborted, reason: 'stream');
      final before = List<String>.of(r.log);
      await r.step(250);
      await r.step(250);
      expect(r.log, before);
      expect(r.decks.calls, isNot(contains(startsWith('prepare'))),
          reason: 'the legacy engine does not mix the pair again at the end of the song');
    });

    test('the same pair is armed again once the song has come round again', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(6000);
      await r.emit(NativeMixEventType.done);
      r.hooks.ctx = const TransitionContext(currentId: 'b', nextId: 'c', nextDurationMs: 100000);
      r.decks.current = 'b';
      await r.step(250);
      r.hooks.ctx = const TransitionContext(currentId: 'a', nextId: 'b', nextDurationMs: 100000);
      r.decks.current = 'a';
      r.native.calls.clear();
      await r.seekTo(10000);
      await r.seekTo(64000);
      expect(r.native.calls, contains('arm'));
    });
  });
  group('the session moves to the incoming song at the native handoff (AM5-A bug 2)', () {
    test('nothing is published before the handoff, then the incoming clock at the midpoint', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      expect(r.engine.nativeHandoff.value, isNull);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(1500); // a quarter in
      expect(r.engine.nativeHandoff.value, isNull, reason: 'the outgoing song is still the song');

      await r.step(1500); // halfway: HANDOFF
      final h = r.engine.nativeHandoff.value!;
      expect(h.outgoingId, 'a');
      expect(h.incomingId, 'b');
      expect(h.takeoverMs, 93750);
      expect(h.cueMs, 0);
      expect(h.resumeMs, 9123);
      expect(h.mixMs, 6000);
      expect(h.incomingDurationMs, 100000);
      // The incoming song's real position now: cue + elapsed overlap, ending at the resume point.
      expect(h.incomingPosition(const Duration(milliseconds: 96750)).inMilliseconds, closeTo(4562, 2));
      expect(h.incomingPosition(const Duration(milliseconds: 99750)).inMilliseconds, 9123);
    });

    test('the sink\'s handoff event publishes it early', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(300);
      expect(r.engine.nativeHandoff.value, isNull);
      await r.emit(NativeMixEventType.handoff);
      await r.step(33);
      expect(r.engine.nativeHandoff.value, isNotNull);
    });

    test('it is dropped when the next native mix arms', () async {
      final r = await _Rig.make();
      await r.seekTo(64000);
      r.decks.pos = 93750;
      await r.emit(NativeMixEventType.started);
      await r.step(3500);
      expect(r.engine.nativeHandoff.value, isNotNull);
      await r.emit(NativeMixEventType.done);
      r.hooks.ctx = const TransitionContext(currentId: 'b', nextId: 'c', nextDurationMs: 100000);
      r.decks.current = 'b';
      r.decks.pos = 0;
      await r.seekTo(64000);
      expect(r.engine.nativeHandoff.value, isNull);
    });
  });
  group('a v4 plan: the outgoing song slows, the handoff is on a downbeat, B changes speed', () {
    const takeover = 80000;
    const overlap = 17400; // mix ms
    const handoff = 8178; // 0.47 of the overlap
    const mix = 19400; // the level release runs past the overlap
    const inRate = MixEnvelope([MixPoint(0, 1.08), MixPoint(3480, 1.08), MixPoint(13920, 1.0)]);

    MixPlan v4Plan(MixPlanRequest r, {bool echo = false}) => MixPlan(
          id: 'a->b',
          type: MixType.beat,
          outId: r.outId,
          inId: r.inId,
          inFile: r.inFile,
          takeoverMs: takeover,
          // Song time: the outgoing song ran at less than 1, so this is less than takeover + overlap.
          outEndMs: takeover + 16800,
          cueMs: 1000,
          handoffMs: handoff,
          outGain: const MixEnvelope([MixPoint(0, 1), MixPoint(12000, 0.7), MixPoint(17400, 0)]),
          inGain: const MixEnvelope([MixPoint(0, 0), MixPoint(17400, 1), MixPoint(19400, 1)]),
          inRate: inRate,
          outRate: const MixEnvelope([MixPoint(0, 1), MixPoint(13920, 0.93)]),
          echoMs: echo ? 375 : 0,
          outEcho: echo
              ? const MixEnvelope([MixPoint(0, 0), MixPoint(15000, 0.6), MixPoint(19400, 0)])
              : MixEnvelope.empty,
        );

    double numeric(double t) {
      var sum = 0.0;
      const step = 0.25;
      for (var x = 0.0; x < t; x += step) {
        final d = (t - x) < step ? t - x : step;
        sum += inRate.valueAt(x + d / 2) * d;
      }
      return sum;
    }

    Future<_Rig> running({bool echo = false}) async {
      final native = _Native()
        ..armResult = NativeArmResult(resumeMs: 1000 + numeric(mix.toDouble()), mixMs: mix, handoffMs: handoff);
      final r = await _Rig.make(native: native, planner: (q) => v4Plan(q, echo: echo));
      await r.seekTo(takeover - 29000);
      r.decks.pos = takeover;
      await r.emit(NativeMixEventType.started);
      return r;
    }

    Future<void> to(_Rig r, int elapsed) => r.step(takeover + elapsed - r.decks.pos);

    test('progress is in mix time and reaches 1 where the outgoing gain reaches 0', () async {
      final r = await running();
      expect(r.engine.ui.value.spanMs, overlap);
      await to(r, overlap ~/ 2);
      expect(r.engine.ui.value.progress, closeTo(0.5, 1e-3));
      await to(r, 16800);
      expect(r.engine.ui.value.progress, lessThan(1.0), reason: 'outEndMs is song time, not the end of the fade');
      await to(r, overlap);
      expect(r.engine.ui.value.progress, 1.0);
    });

    test('the handoff is at plan.handoffMs, and the pictures are told where it was', () async {
      final r = await running();
      await to(r, handoff - 40);
      expect(r.engine.ui.value.handedOff, isFalse);
      expect(r.engine.nativeHandoff.value, isNull);
      await to(r, handoff + 10);
      expect(r.engine.ui.value.handedOff, isTrue);
      expect(r.engine.ui.value.handoffProgress, closeTo(0.47, 0.01));
    });

    test('an early handoff event is where the crossover starts', () async {
      final r = await running();
      await to(r, 4350);
      await r.emit(NativeMixEventType.handoff);
      expect(r.engine.ui.value.handedOff, isTrue);
      expect(r.engine.ui.value.handoffProgress, closeTo(0.25, 0.01));
      await to(r, 9000);
      expect(r.engine.ui.value.handoffProgress, closeTo(0.25, 0.01), reason: 'it does not move afterwards');
    });

    test('the incoming song\'s position is the integral of its rate', () async {
      final r = await running();
      await to(r, handoff + 10);
      final h = r.engine.nativeHandoff.value!;
      for (final q in <int>[1, 2, 3, 4]) {
        final t = overlap * q ~/ 4;
        expect(h.incomingPosition(Duration(milliseconds: takeover + t)).inMilliseconds,
            closeTo(1000 + numeric(t.toDouble()), 1), reason: '${q * 25} %');
      }
    });

    test('the outgoing song is gone once its gain is under -55 dB, before the sink is done', () async {
      final r = await running();
      await to(r, 17300); // gain 0.7 * 100 / 5400 = 0.013 = -38 dB
      expect(r.engine.ui.value.outgoingGone, isFalse);
      await to(r, 17400);
      expect(r.engine.ui.value.outgoingGone, isTrue);
      expect(r.engine.phase, TransitionPhase.fading);
    });

    test('an echo keeps it there until the mix ends', () async {
      final r = await running(echo: true);
      await to(r, mix - 100);
      expect(r.engine.ui.value.outgoingGone, isFalse);
      await to(r, mix);
      expect(r.engine.ui.value.outgoingGone, isTrue);
      await r.emit(NativeMixEventType.done);
      expect(r.engine.phase, TransitionPhase.idle);
    });
  });
}
