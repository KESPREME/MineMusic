import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/thermal_service.dart';
import 'package:music_streaming_app/services/transition/analysis_service.dart';
import 'package:music_streaming_app/services/transition/audio_analyzer.dart';
import 'package:music_streaming_app/services/transition/beat_logits_source.dart';
import 'package:music_streaming_app/services/transition/beat_this_postprocess.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';

/// WHERE THE BEAT THIS! NETWORK FITS INTO THE ANALYSIS JOB (AM3).
///
/// The network is a [BeatLogitsSource] here: a fake that is ready or not, and answers or not. What
/// is pinned: it is asked only when its model is on the device; its logits go to the analyser; the
/// Dart tracker is the answer whenever it is absent or failed; a row measured without it is
/// measured again, lazily, once it is there - once, and without losing the old row on the way.

class _Source implements BeatLogitsSource {
  bool ready = false;

  /// What the next ask answers.
  BeatLogitsResult next = BeatLogitsResult.ok(
      BeatLogits(Float32List(100), Float32List(100)));
  final List<String> asked = <String>[];

  @override
  bool get isReady => ready;

  @override
  Future<BeatLogitsResult> logitsFor(String audioPath, {int maxSeconds = 0}) async {
    asked.add(audioPath);
    return next;
  }
}

class _Rig {
  _Rig({AnalysisStore? store, bool withSource = true})
      : store = store ?? MemoryAnalysisStore() {
    source = withSource ? _Source() : null;
    service = AnalysisService(
      locate: (id) async => const AnalysisSource.file('/songs/a.m4a'),
      isEnabled: () => true,
      allowCellular: () => false,
      onResult: () => results++,
      store: this.store,
      supported: true,
      thermal: ValueNotifier<ThermalStatus>(ThermalStatus.none),
      now: () => clock,
      beats: source,
      decode: (path, rate) async {
        decoded.add(path);
        return DecodedAudio(Int16List(rate * 3));
      },
      run: (input) async {
        inputs.add(input);
        return TrackAnalysis(
          trackId: input.trackId,
          durationMs: input.durationMs,
          bpm: input.beatLogits != null ? 128 : 120,
          beatConfidence: 0.9,
          src: input.beatLogits != null ? TrackAnalysis.srcBeatThis : TrackAnalysis.srcDsp,
        );
      },
      network: ({required bool allowCellular}) async => true,
    );
  }

  late final AnalysisService service;
  late final _Source? source;
  final AnalysisStore store;
  int results = 0;
  DateTime clock = DateTime(2026, 11, 24, 12);
  final List<String> decoded = <String>[];
  final List<AnalysisInput> inputs = <AnalysisInput>[];

  Future<void> settle() async {
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> ask([String id = 'a']) async {
    service.request(id, durationMs: 200000);
    await settle();
  }
}

void main() {
  group('a song measured for the first time', () {
    test('with the model on the device its logits go to the analyser, and the row says so', () async {
      final r = _Rig();
      r.source!.ready = true;
      await r.ask();
      expect(r.source!.asked, ['/songs/a.m4a']);
      expect(r.inputs.single.beatLogits, isNotNull);
      final got = r.service.lookup('a', 200000)!;
      expect(got.src, TrackAnalysis.srcBeatThis);
      expect(got.bpm, 128);
    });

    test('FALLBACK: without the model the network is not asked and the Dart tracker answers', () async {
      final r = _Rig();
      r.source!.ready = false;
      await r.ask();
      expect(r.source!.asked, isEmpty);
      expect(r.inputs.single.beatLogits, isNull);
      expect(r.service.lookup('a', 200000)!.src, TrackAnalysis.srcDsp);
    });

    test('FALLBACK: with no network source at all (iOS, tests) nothing changes', () async {
      final r = _Rig(withSource: false);
      await r.ask();
      expect(r.inputs.single.beatLogits, isNull);
      expect(r.service.lookup('a', 200000)!.src, TrackAnalysis.srcDsp);
    });

    test('FALLBACK: the network failed on this song: the Dart tracker answers, as if it were not there',
        () async {
      for (final why in ['MODEL_RUN', 'TOO_LONG', 'DECODE', 'OOM', 'BUSY', 'THERMAL', 'STOPPED']) {
        final r = _Rig();
        r.source!
          ..ready = true
          ..next = BeatLogitsResult.refused(why);
        await r.ask();
        expect(r.source!.asked.length, 1, reason: why);
        expect(r.inputs.single.beatLogits, isNull, reason: why);
        expect(r.service.lookup('a', 200000)!.src, TrackAnalysis.srcDsp, reason: why);
      }
    });
  });

  group('a row measured without the network is measured again once it is there', () {
    TrackAnalysis dspRow() => const TrackAnalysis(
        trackId: 'a', durationMs: 200000, bpm: 120, beatConfidence: 0.8);

    test('lazily, on the next ask, and the new row replaces it', () async {
      final store = MemoryAnalysisStore();
      await store.write(dspRow());
      final r = _Rig(store: store);
      r.source!.ready = false;
      await r.ask();
      expect(r.inputs, isEmpty, reason: 'no model yet: the saved row is simply used');
      expect(r.service.lookup('a', 200000)!.src, TrackAnalysis.srcDsp);

      r.source!.ready = true; // the model finished downloading
      await r.ask();
      expect(r.inputs.length, 1);
      expect(r.inputs.single.beatLogits, isNotNull);
      final now = r.service.lookup('a', 200000)!;
      expect(now.src, TrackAnalysis.srcBeatThis);
      expect((await store.read('a'))!.src, TrackAnalysis.srcBeatThis);
    });

    test('the old row stays in use while the new one is being made, and when it cannot be made', () async {
      final store = MemoryAnalysisStore();
      await store.write(dspRow());
      final r = _Rig(store: store);
      r.source!
        ..ready = true
        ..next = BeatLogitsResult.refused('MODEL_RUN');
      await r.ask();
      final got = r.service.lookup('a', 200000)!;
      expect(got.src, TrackAnalysis.srcDsp);
      expect(got.bpm, 120, reason: 'the row that was there');
      expect((await store.read('a'))!.src, TrackAnalysis.srcDsp);
      expect(r.inputs, isEmpty, reason: 'no second measurement by the Dart tracker for nothing');
    });

    test('ONCE per session: a refusal is not asked again on every tick', () async {
      final store = MemoryAnalysisStore();
      await store.write(dspRow());
      final r = _Rig(store: store);
      r.source!
        ..ready = true
        ..next = BeatLogitsResult.refused('MODEL_RUN');
      for (var i = 0; i < 6; i++) {
        await r.ask();
      }
      expect(r.source!.asked.length, 1);
    });

    test('BUSY (a mix is running) or THERMAL is retried, after a minute, not on every tick', () async {
      final store = MemoryAnalysisStore();
      await store.write(dspRow());
      final r = _Rig(store: store);
      r.source!
        ..ready = true
        ..next = BeatLogitsResult.refused('BUSY');
      await r.ask();
      await r.ask();
      expect(r.source!.asked.length, 1);

      r.clock = r.clock.add(const Duration(seconds: 61));
      r.source!.next = BeatLogitsResult.ok(BeatLogits(Float32List(100), Float32List(100)));
      await r.ask();
      expect(r.source!.asked.length, 2);
      expect(r.service.lookup('a', 200000)!.src, TrackAnalysis.srcBeatThis);
    });

    test('a row the network made is final: it is not measured again', () async {
      final store = MemoryAnalysisStore();
      await store.write(const TrackAnalysis(
          trackId: 'a',
          durationMs: 200000,
          bpm: 128,
          beatConfidence: 0.9,
          src: TrackAnalysis.srcBeatThis));
      final r = _Rig(store: store);
      r.source!.ready = true;
      await r.ask();
      await r.ask();
      expect(r.source!.asked, isEmpty);
      expect(r.inputs, isEmpty);
      expect(r.service.lookup('a', 200000)!.src, TrackAnalysis.srcBeatThis);
    });

    test('a row measured in this session is upgraded too, not only a saved one', () async {
      final r = _Rig();
      r.source!.ready = false;
      await r.ask();
      expect(r.service.lookup('a', 200000)!.src, TrackAnalysis.srcDsp);
      r.source!.ready = true;
      await r.ask();
      expect(r.service.lookup('a', 200000)!.src, TrackAnalysis.srcBeatThis);
      expect(r.inputs.length, 2);
    });

    test('the engine is told when the better row is in', () async {
      final store = MemoryAnalysisStore();
      await store.write(dspRow());
      final r = _Rig(store: store);
      r.source!.ready = true;
      await r.ask();
      expect(r.results, greaterThanOrEqualTo(2), reason: 'once for the saved row, once for the new');
    });
  });
}
