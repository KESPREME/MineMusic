import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/thermal_service.dart';
import 'package:music_streaming_app/services/transition/analysis_service.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'transition_engine_test.dart' show FakeDecks, FakeHooks;

/// WHAT A HOT PHONE DOES TO A SONG TRANSITION.
///
/// At THERMAL_STATUS_SEVERE the analysis service starts no new analysis (see
/// analysis_service_test.dart). The engine must not notice anything but the
/// missing analysis: the songs are unmeasured, so it plans the plain crossfade
/// it plans whenever analysis is unavailable, and the mix still happens. Here
/// the real AnalysisService feeds the real engine through the same two hooks
/// the app uses (`lookup` and `request`); only the decks, the decoder and the
/// thermal status are fakes.

class _Hooks extends FakeHooks {
  _Hooks(super.decks, this.analysis);

  final AnalysisService analysis;

  @override
  TrackAnalysis? analysisFor(String trackId, int durationMs) =>
      analysis.lookup(trackId, durationMs);

  @override
  void requestAnalysis(String trackId) =>
      analysis.request(trackId, durationMs: decks.durationMs);
}

class _Rig {
  _Rig._(this.thermal, this.decoded, this.decks, this.hooks, this.settings,
      this.engine);

  final ValueNotifier<ThermalStatus> thermal;
  final List<String> decoded;
  final FakeDecks decks;
  final _Hooks hooks;
  final TransitionSettings settings;
  final TransitionEngine engine;
  int clock = 0;

  static Future<_Rig> make(ThermalStatus status) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = TransitionSettings();
    await settings.setEnabled(true);
    await settings.setCrossfadeSeconds(6);
    final thermal = ValueNotifier<ThermalStatus>(status);
    final decoded = <String>[];
    final decks = FakeDecks(durationMs: 100000);
    final service = AnalysisService(
      locate: (id) async => AnalysisSource.file('/songs/$id.m4a'),
      isEnabled: () => settings.wantsAnalysis,
      allowCellular: () => false,
      onResult: () {},
      store: MemoryAnalysisStore(),
      supported: true,
      thermal: thermal,
      decode: (path, rate) async {
        decoded.add(path);
        return DecodedAudio(Int16List(rate * 100)); // a 100 s song
      },
      run: (input) async => TrackAnalysis(
        trackId: input.trackId,
        durationMs: input.durationMs,
        bpm: 120,
        beatConfidence: 0.9,
      ),
    );
    final hooks = _Hooks(decks, service);
    late _Rig rig;
    final engine = TransitionEngine(
      decks: decks,
      hooks: hooks,
      settings: settings,
      nowMs: () => rig.clock,
      autoSchedule: false,
    );
    rig = _Rig._(thermal, decoded, decks, hooks, settings, engine);
    addTearDown(rig.close);
    return rig;
  }

  void close() {
    engine.dispose();
    settings.dispose();
    hooks.analysis.dispose();
    thermal.dispose();
  }

  Future<void> step(int ms) async {
    clock += ms;
    decks.advance(ms);
    engine.tick();
    await pumpEventQueue();
  }

  /// One tick with the song [pos] ms in, then the analysis job has time to run
  /// and the engine looks again at what it found.
  Future<void> seekTo(int pos) async {
    decks.activePos = pos;
    engine.tick();
    await pumpEventQueue();
    engine.tick();
  }

  Future<void> runUntil(bool Function() done,
      {int stepMs = 30, int maxSteps = 2000}) async {
    for (var i = 0; i < maxSteps && !done(); i++) {
      await step(stepMs);
    }
  }
}

void main() {
  test('a cool phone measures both songs, and the plan is made from them', () async {
    final r = await _Rig.make(ThermalStatus.moderate);

    await r.seekTo(15000); // past the ten seconds the engine waits first

    expect(r.decoded, unorderedEquals(['/songs/a.m4a', '/songs/b.m4a']));
    expect(r.engine.upcoming.value?.analysed, isTrue);
  });

  test('a severe phone measures nothing, and the songs still crossfade',
      () async {
    final r = await _Rig.make(ThermalStatus.severe);

    await r.seekTo(15000);
    expect(r.decoded, isEmpty, reason: 'no analysis was started');
    final upcoming = r.engine.upcoming.value;
    expect(upcoming, isNotNull);
    expect(upcoming!.analysed, isFalse);
    expect(upcoming.kind, PlanKind.crossfade, reason: 'the plain crossfade');

    // The mix itself: armed, faded, handed over once, as with any unmeasured pair.
    await r.seekTo(90000);
    await r.runUntil(() => r.engine.phase == TransitionPhase.fading);
    await r.runUntil(() => r.engine.phase == TransitionPhase.idle);
    expect(r.decks.swaps, 1, reason: 'exactly one handoff');
    expect(r.hooks.handoffs, ['b']);
    expect(r.decks.current, 'b');
    expect(r.hooks.settled.last, isTrue);
    expect(r.decoded, isEmpty, reason: 'and it stayed cool throughout');
  });

  test('once the phone cools the next tick measures them', () async {
    final r = await _Rig.make(ThermalStatus.severe);
    await r.seekTo(15000);
    expect(r.decoded, isEmpty);

    r.thermal.value = ThermalStatus.light;
    await r.seekTo(16000);

    expect(r.decoded, unorderedEquals(['/songs/a.m4a', '/songs/b.m4a']));
    expect(r.engine.upcoming.value?.analysed, isTrue);
  });
}
