import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/thermal_service.dart';
import 'package:music_streaming_app/services/transition/analysis_service.dart';
import 'package:music_streaming_app/services/transition/audio_analyzer.dart';
import 'package:music_streaming_app/services/transition/loudness.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';

import 'audio_analyzer_test.dart' as signals;

/// AM4-A step 3: a fast first pass over PART of a song (the incoming song's head, the outgoing song's
/// last 75 s), so a mix can be planned while the full analyses are still waiting for their downloads.
///
/// The one change to the analyser is an offset: a part that starts at `regionStartMs` returns every
/// time on the SONG's timeline.

void main() {
  group('the analyser puts a part of a song on the song\'s timeline', () {
    final part = signals.drums(bpm: 120, seconds: 40);

    test('every time is shifted by the start, and a zero (none) stays zero', () {
      final whole = AudioAnalyzer.analyze(part, trackId: 's', durationMs: 240000);
      final tail = AudioAnalyzer.analyze(part, trackId: 's', durationMs: 240000, regionStartMs: 165000);

      expect(tail.durationMs, 240000, reason: 'the song\'s duration, not the part\'s');
      expect(tail.bpm, whole.bpm);
      expect(tail.beatsMs, [for (final b in whole.beatsMs) b + 165000]);
      expect(tail.downbeatsMs, [for (final b in whole.downbeatsMs) b + 165000]);
      expect(whole.beatsMs, isNotEmpty, reason: 'the signal has a pulse to shift');
      expect(tail.audibleStartMs, whole.audibleStartMs > 0 ? whole.audibleStartMs + 165000 : 0);
      expect(tail.contentEndMs, whole.contentEndMs > 0 ? whole.contentEndMs + 165000 : 0);
      expect(tail.mixOutMs, whole.mixOutMs > 0 ? whole.mixOutMs + 165000 : 0);
      expect(tail.mixInMs, whole.mixInMs > 0 ? whole.mixInMs + 165000 : 0);
      expect(tail.key, whole.key);
      expect(tail.integratedLufs, whole.integratedLufs);
    });

    test('the per-second levels are padded so index n is second n of the SONG', () {
      final whole = AudioAnalyzer.analyze(part, trackId: 's', durationMs: 240000);
      final tail = AudioAnalyzer.analyze(part, trackId: 's', durationMs: 240000, regionStartMs: 165000);
      expect(tail.levelsLufs.length, whole.levelsLufs.length + 165);
      expect(tail.levelsLufs.take(165), everyElement(LoudnessProfile.silent));
      expect(tail.levelsLufs.skip(165).toList(), whole.levelsLufs);
      expect(tail.lufsBetween(170000, 180000), whole.lufsBetween(5000, 15000));
    });

    test('a start of 0 is the analysis it always was', () {
      final a = AudioAnalyzer.analyze(part, trackId: 's', durationMs: 240000);
      final b = AudioAnalyzer.analyze(part, trackId: 's', durationMs: 240000, regionStartMs: 0);
      expect(b.encode(), a.encode());
    });
  });

  group('a region row', () {
    TrackAnalysis part({int audibleStartMs = 1200, int mixOutMs = 200000}) => TrackAnalysis(
          trackId: 's',
          durationMs: 240000,
          audibleStartMs: audibleStartMs,
          outroStartMs: 210000,
          contentEndMs: 236000,
          mixOutMs: mixOutMs,
          mixInMs: 2000,
          bpm: 120,
          beatConfidence: 0.9,
          beatsMs: List<int>.generate(20, (i) => 500 * i),
          downbeatsMs: <int>[0, 2000, 4000, 6000],
          integratedLufs: -12,
          levelsLufs: List<double>.filled(60, -12),
          key: '8A',
          keyConf: 0.7,
        );

    test('a head knows nothing of the end of the song, a tail nothing of its start', () {
      final head = regionRowOf(part(), tail: false, fromMs: 0, toMs: 45000);
      expect(head.src, 'region');
      expect(head.isRegion, isTrue);
      expect(head.lufsApprox, isTrue);
      expect([head.outroStartMs, head.contentEndMs, head.mixOutMs], [0, 0, 0]);
      expect([head.audibleStartMs, head.mixInMs], [1200, 2000]);
      expect(head.coversHead, isTrue);
      expect(head.coversTail, isFalse);

      final tail = regionRowOf(part(), tail: true, fromMs: 165000, toMs: 240000);
      expect([tail.audibleStartMs, tail.mixInMs], [0, 0]);
      expect([tail.outroStartMs, tail.contentEndMs, tail.mixOutMs], [210000, 236000, 200000]);
      expect(tail.coversHead, isFalse);
      expect(tail.coversTail, isTrue);
    });

    test('a full row covers both ends, and is not approximate', () {
      final full = part();
      expect(full.isRegion, isFalse);
      expect(full.lufsApprox, isFalse);
      expect(full.coversHead && full.coversTail, isTrue);
    });

    test('survives the store, and a row from before regions reads as it did', () {
      final tail = regionRowOf(part(), tail: true, fromMs: 165000, toMs: 240000);
      final back = TrackAnalysis.decode(tail.encode())!;
      expect(back.src, 'region');
      expect([back.regionFromMs, back.regionToMs], [165000, 240000]);
      expect(back.coversTail, isTrue);
      expect(back.isUsable, isTrue);

      final old = TrackAnalysis.decode(part().encode())!;
      expect(old.src, 'dsp');
      expect(old.isRegion, isFalse);
    });
  });

  group('AnalysisService.requestRegion', () {
    late AnalysisService service;
    late MemoryAnalysisStore store;
    late ValueNotifier<ThermalStatus> thermal;
    var results = 0;
    final regionCalls = <({String path, int startMs, int maxSeconds})>[];
    final fullCalls = <String>[];
    Completer<void>? gate;
    bool regionFails = false;

    setUp(() {
      results = 0;
      regionCalls.clear();
      fullCalls.clear();
      gate = null;
      regionFails = false;
      store = MemoryAnalysisStore();
      thermal = ValueNotifier<ThermalStatus>(ThermalStatus.none);
      service = AnalysisService(
        locate: (id) async => const AnalysisSource.file('/songs/a.m4a'),
        isEnabled: () => true,
        allowCellular: () => false,
        onResult: () => results++,
        store: store,
        supported: true,
        thermal: thermal,
        analyzeFile: (path, rate, id, durationMs, {logits}) async {
          fullCalls.add(id);
          return TrackAnalysis(trackId: id, durationMs: durationMs, bpm: 100, beatConfidence: 0.8);
        },
        analyzeRegion: (path, rate, id, durationMs, {required startMs, required maxSeconds, logits}) async {
          regionCalls.add((path: path, startMs: startMs, maxSeconds: maxSeconds));
          await gate?.future;
          if (regionFails) return null;
          return TrackAnalysis(
            trackId: id,
            durationMs: durationMs,
            audibleStartMs: 900,
            mixOutMs: startMs > 0 ? 200000 : 0,
            contentEndMs: startMs > 0 ? 236000 : 0,
            bpm: 120,
            beatConfidence: 0.9,
            beatsMs: List<int>.generate(20, (i) => startMs + 500 * i),
            integratedLufs: -13,
            levelsLufs: List<double>.filled(30, -13),
          );
        },
        network: ({required bool allowCellular}) async => true,
      );
    });

    Future<void> settle() async {
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('the head of the incoming song becomes a src=region row, usable as the incoming song only', () async {
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();

      expect(regionCalls.single.path, '/cache/b.m4a.head');
      expect(regionCalls.single.startMs, 0);
      expect(regionCalls.single.maxSeconds, 45);
      final row = service.lookup('b', 240000)!;
      expect(row.src, 'region');
      expect(row.coversHead, isTrue);
      expect(row.coversTail, isFalse);
      expect(row.mixOutMs, 0, reason: 'a head cannot say where the song should be left');
      expect(results, 1, reason: 'the engine is told');
      expect((await store.read('b'))!.isRegion, isTrue);
    });

    test('the tail of the playing song: the last 75 s, from a whole second, on the song\'s timeline', () async {
      service.requestRegion('a', path: '/cache/a.m4a', tail: true, durationMs: 240500);
      await settle();

      expect(regionCalls.single.startMs, 165000);
      expect(regionCalls.single.maxSeconds, 76, reason: 'the 75.5 s that are left, rounded up');
      final row = service.lookup('a', 240500)!;
      expect(row.coversTail, isTrue);
      expect(row.coversHead, isFalse);
      expect(row.mixOutMs, 200000);
      expect([row.regionFromMs, row.regionToMs], [165000, 240500]);
    });

    test('a song that already has a full row is not measured from a part', () async {
      service.request('b', durationMs: 240000);
      await settle();
      expect(fullCalls, <String>['b']);

      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();
      expect(regionCalls, isEmpty);
      expect(service.lookup('b', 240000)!.src, isNot('region'));
    });

    test('the full analysis replaces a region row, and is asked for as if there were none', () async {
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();
      expect(service.lookup('b', 240000)!.isRegion, isTrue);

      service.request('b', durationMs: 240000);
      await settle();
      expect(fullCalls, <String>['b'], reason: 'a region row does not satisfy the request');
      final row = service.lookup('b', 240000)!;
      expect(row.isRegion, isFalse);
      expect((await store.read('b'))!.isRegion, isFalse);
    });

    test('a full request queued behind a region job still replaces its row', () async {
      gate = Completer<void>();
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();
      service.request('b', durationMs: 240000);
      await settle();
      expect(fullCalls, isEmpty, reason: 'one at a time: the full job waits for the region job');

      gate!.complete();
      await settle();
      expect(regionCalls.length, 1);
      expect(fullCalls, <String>['b']);
      expect(service.lookup('b', 240000)!.isRegion, isFalse);
    });

    test('the same part asked twice is measured once', () async {
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();
      expect(regionCalls.length, 1);
    });

    test('a phone at THERMAL_STATUS_SEVERE is left alone', () async {
      thermal.value = ThermalStatus.severe;
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();
      expect(regionCalls, isEmpty);
      expect(service.lookup('b', 240000), isNull);
    });

    test('an undecodable part is not retried at once', () async {
      regionFails = true;
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();
      service.requestRegion('b', path: '/cache/b.m4a.head', tail: false, durationMs: 240000);
      await settle();
      expect(regionCalls.length, 1);
      expect(service.lookup('b', 240000), isNull);
    });

  });
}
