import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/analysis_service.dart';
import 'package:music_streaming_app/services/transition/audio_analyzer.dart';

/// THE ANALYSIS OFF THE UI ISOLATE.
///
/// The decoder writes the interleaved 16-bit PCM of the NEXT song to a file;
/// one background isolate reads it, splits it into mid and side and measures it,
/// and only the small analysis comes back. Nothing of the song's ~10 MB crosses
/// the UI isolate. What this file pins: the answer is exactly the one the old
/// path (a 10 MB message, a Dart loop on the UI isolate, a second copy into
/// `compute`) produced, and the temporary file never outlives the job.

/// The loop this change moved off the UI isolate, verbatim: the oracle.
({Int16List mid, Int16List side}) _oldLoop(Int16List st) {
  final frames = st.length ~/ 2;
  final mid = Int16List(frames);
  final side = Int16List(frames);
  for (var i = 0; i < frames; i++) {
    final l = st[2 * i];
    final r = st[2 * i + 1];
    mid[i] = (l + r) >> 1;
    side[i] = (l - r) >> 1;
  }
  return (mid: mid, side: side);
}

/// Interleaved stereo: a click track at 120 bpm on the left, a quieter,
/// offset one on the right, so mid and side both carry something.
Int16List _stereoClicks(int seconds) {
  final n = seconds * AudioAnalyzer.sampleRate;
  final st = Int16List(n * 2);
  final period = (AudioAnalyzer.sampleRate * 60 / 120).round();
  for (var t = 0; t < n; t += period) {
    for (var j = 0; j < 400 && t + j < n; j++) {
      final v = (j.isEven ? 1 : -1) * 20000 * (1 - j / 400);
      st[2 * (t + j)] = v.round();
      st[2 * (t + j) + 1] = (v * 0.4).round() + 3;
    }
  }
  return st;
}

Uint8List _bytes(Int16List st) =>
    st.buffer.asUint8List(st.offsetInBytes, st.lengthInBytes);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('analysis_pcm'));
  tearDown(() => dir.deleteSync(recursive: true));

  File pcmFile(Uint8List bytes) =>
      File('${dir.path}${Platform.pathSeparator}song.pcm')..writeAsBytesSync(bytes);

  group('splitting the stereo samples', () {
    test('is the old loop to the sample, floor shift and full range included', () {
      final rnd = math.Random(42);
      final st = Int16List(2 * 5000);
      for (var i = 0; i < st.length; i++) {
        st[i] = rnd.nextInt(65536) - 32768;
      }
      // The corners: the sums that round differently if `>> 1` becomes `~/ 2`.
      st.setAll(0, [-32768, 32767, 32767, -32768, -32768, -32768, 32767, 32767, -1, 0, 0, -1]);

      final got = DecodedAudio.fromInterleavedStereo(st);
      final want = _oldLoop(st);

      expect(got.mid, want.mid);
      expect(got.side, want.side);
      expect(got.mid[0], -1, reason: '(-32768 + 32767) >> 1 floors to -1, not 0');
    });

    test('drops a trailing half frame, as the old loop did', () {
      final st = Int16List(7)..setAll(0, [1, 2, 3, 4, 5, 6, 7]);
      final got = DecodedAudio.fromInterleavedStereo(st);
      expect(got.mid, hasLength(3));
      expect(got.mid, _oldLoop(st).mid);
    });
  });

  group('analysing a decoded file', () {
    test('equals the analysis of the old path for the same samples', () {
      final st = _stereoClicks(30);
      final file = pcmFile(_bytes(st));

      final got = analyzePcmFile(file.path, 'click', 30000);

      final old = _oldLoop(st);
      final want = analyzeInput(AnalysisInput(
        pcm: old.mid,
        side: old.side,
        trackId: 'click',
        durationMs: 30000,
      ));
      expect(got, isNotNull);
      expect(got!.encode(), want.encode());
      // Not a vacuous pass: a click track at 120 bpm has a tempo to find.
      expect(got.bpm, closeTo(120, 2));
    });

    test('uses the song duration when given, else the length of what it decoded',
        () {
      final file = pcmFile(_bytes(_stereoClicks(3)));
      expect(analyzePcmFile(file.path, 'a', 123456)!.durationMs, 123456);
      expect(analyzePcmFile(file.path, 'a', 0)!.durationMs, 3000);
    });

    test('a file with less than one frame in it cannot be analysed', () {
      for (final n in [0, 1, 2, 3]) {
        final file = pcmFile(Uint8List(n));
        expect(analyzePcmFile(file.path, 'a', 1000), isNull, reason: '$n bytes');
      }
    });

    test('a file that is not there is an error, not an empty answer', () {
      expect(
        () => analyzePcmFile('${dir.path}${Platform.pathSeparator}none.pcm', 'a', 1),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  test('working copies a killed run left behind are cleared, nothing else is',
      () async {
    final dir = Directory.systemTemp.createTempSync('automix_sweep');
    addTearDown(() => dir.deleteSync(recursive: true));
    File put(String name, {bool old = true}) {
      final f = File('${dir.path}/$name')..writeAsBytesSync([0]);
      if (old) {
        f.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
      }
      return f;
    }

    final audio = put('automix_1.audio');
    final pcm = put('automix_2.pcm');
    final running = put('automix_3.audio', old: false);
    final others = [put('song.audio'), put('automix_notes.json')];

    await AnalysisPlatform.sweepLeftovers(dir);

    expect(audio.existsSync() || pcm.existsSync(), isFalse);
    expect(running.existsSync(), isTrue);
    expect(others.every((f) => f.existsSync()), isTrue);
  });

  group('the platform path', () {
    const channel = MethodChannel('mine_music/audio_decode');
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    final calls = <MethodCall>[];

    /// What the Java side would do: write [pcm] to `out`, answer with its size.
    void nativeWrites(Uint8List pcm, {int? answer, bool andFail = false}) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        final out = (call.arguments as Map)['out'] as String;
        File(out).writeAsBytesSync(pcm);
        if (andFail) throw PlatformException(code: 'DECODE', message: 'stalled');
        return answer ?? pcm.length;
      });
    }

    setUp(() {
      calls.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(pathProvider, (call) async => dir.path);
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(pathProvider, null);
    });

    List<String> leftovers() =>
        dir.listSync().map((e) => e.path.split(Platform.pathSeparator).last).toList();

    test('asks the decoder for a file, gets the analysis, and cleans up', () async {
      final st = _stereoClicks(30);
      nativeWrites(_bytes(st));

      final got = await AnalysisPlatform.analyzeFile('/songs/a.m4a', 11025, 'click', 30000);

      final old = _oldLoop(st);
      final want = analyzeInput(AnalysisInput(
          pcm: old.mid, side: old.side, trackId: 'click', durationMs: 30000));
      expect(got!.encode(), want.encode());

      expect(calls, hasLength(1));
      expect(calls.single.method, 'decodeToFile');
      final args = calls.single.arguments as Map;
      expect(args['path'], '/songs/a.m4a');
      expect(args['rate'], 11025);
      expect(args['maxSeconds'], AnalysisService.maxSongMs ~/ 1000);
      expect(args['channels'], 2);
      expect((args['out'] as String).startsWith(dir.path), isTrue,
          reason: 'in the temp directory the app was given');
      expect(leftovers(), isEmpty, reason: 'the PCM file is gone once analysed');
    });

    test('a decoder failure is "undecodable", and its partial file is deleted',
        () async {
      nativeWrites(Uint8List(5000), andFail: true);
      expect(await AnalysisPlatform.analyzeFile('/x', 11025, 'a', 1000), isNull);
      expect(leftovers(), isEmpty);
    });

    test('a decoder that wrote nothing is "undecodable", and the file is deleted',
        () async {
      nativeWrites(Uint8List(1), answer: 0);
      expect(await AnalysisPlatform.analyzeFile('/x', 11025, 'a', 1000), isNull);
      expect(leftovers(), isEmpty);
    });

    test('a file the analysis cannot use is deleted too', () async {
      nativeWrites(Uint8List(3)); // under one frame
      expect(await AnalysisPlatform.analyzeFile('/x', 11025, 'a', 1000), isNull);
      expect(leftovers(), isEmpty);
    });

    test('a file the decoder claimed but never wrote throws, leaving nothing',
        () async {
      messenger.setMockMethodCallHandler(channel, (call) async => 4096);
      await expectLater(
        AnalysisPlatform.analyzeFile('/x', 11025, 'a', 1000),
        throwsA(isA<FileSystemException>()),
      );
      expect(leftovers(), isEmpty);
    });

    test('a platform without a decoder never calls the channel', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      nativeWrites(_bytes(_stereoClicks(3)));
      expect(await AnalysisPlatform.analyzeFile('/x', 11025, 'a', 1000), isNull);
      expect(calls, isEmpty);
    });
  });
}
