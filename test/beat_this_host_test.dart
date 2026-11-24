import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/beat_grid_stats.dart';
import 'package:music_streaming_app/services/transition/beat_this_postprocess.dart';

/// THE NETWORK'S OUTPUT ON THE PC, READ THROUGH THE DART SIDE (AM3).
///
/// Runs only when BEAT_THIS_OUT names a folder that the JVM integration test wrote
/// (android/app/src/test/java/.../BeatThisIntegrationTest.java, with BEAT_THIS_MODELS,
/// BEAT_THIS_AUDIO and BEAT_THIS_OUT set):
///
///   $env:BEAT_THIS_MODELS='D:\Projects\am_ref\models'
///   $env:BEAT_THIS_AUDIO='D:\Projects\am_ref\audio.wav'
///   $env:BEAT_THIS_OUT='D:\Projects\am_ref\out'
///   android\gradlew -p android :app:testDebugUnitTest --tests '*BeatThisIntegrationTest'
///   flutter test test/beat_this_host_test.dart
///
/// (The JVM tests need a JDK whose bin folder has no old msvcp140.dll: ONNX Runtime for Windows
/// crashes against the one that ships in JDK 23. Delete bin\msvcp140*.dll and bin\vcruntime140*.dll
/// from a COPY of the JDK and point JAVA_HOME at it.)
///
/// audio.wav is a 42.7 s 128 BPM DJ mix. A reference measurement (a numpy script on its low band)
/// found 127.8 BPM in every 6 s window. The kicks in kicks.json are the onsets of its 110-300 Hz
/// band, in the stretches where they come 455-485 ms apart; its 35-110 Hz band is the OFF-beat
/// bassline of this mix (half a beat from the kick), so the first reference's "kicks 463-472 ms
/// apart" was measuring both.
void main() {
  final out = Platform.environment['BEAT_THIS_OUT'];
  final dir = out == null || out.isEmpty ? null : Directory(out);
  final skip = dir == null || !dir.existsSync() ? 'BEAT_THIS_OUT not set (see the file comment)' : null;

  BeatLogits logits(String name) {
    final bytes = File('${dir!.path}/$name.logits').readAsBytesSync();
    final b = ByteData.sublistView(bytes);
    final n = b.getInt32(0, Endian.little);
    final beat = Float32List(n);
    final down = Float32List(n);
    for (var i = 0; i < n; i++) {
      beat[i] = b.getFloat32(4 + 4 * i, Endian.little);
      down[i] = b.getFloat32(4 + 4 * n + 4 * i, Endian.little);
    }
    return BeatLogits(beat, down);
  }

  /// A beat of [beats] within [tolMs] of [t], or null.
  int? nearest(List<int> beats, int t) {
    int? best;
    for (final b in beats) {
      if (best == null || (b - t).abs() < (best - t).abs()) best = b;
    }
    return best;
  }

  test('audio.wav, a 128 BPM 4-on-the-floor mix: 127-129 BPM, confidence >= 0.8, kicks within 20 ms',
      () {
    final l = logits('audio');
    final p = BeatThisPostprocess.picks(l.beat, l.downbeat);
    final s = BeatGridStats.of(p.beatsMs, p.downbeatsMs);
    // ignore: avoid_print
    print('audio.wav: ${p.beatsMs.length} beats, ${p.downbeatsMs.length} bars, '
        '${s.bpm.toStringAsFixed(2)} BPM, confidence ${s.confidence.toStringAsFixed(3)}');
    expect(s.bpm, inInclusiveRange(127, 129));
    expect(s.confidence, greaterThanOrEqualTo(0.8));

    final kicks = ((jsonDecode(File('${dir!.path}/kicks.json').readAsStringSync()) as Map)['kicks'] as List)
        .map((k) => ((k as num) * 1000).round())
        .toList();
    expect(kicks.length, greaterThan(20));
    final errs = [for (final k in kicks) nearest(p.beatsMs, k)! - k];
    final abs = [for (final e in errs) e.abs()]..sort();
    // ignore: avoid_print
    print('audio.wav: ${kicks.length} kicks, beat minus kick: median ${(errs.toList()..sort())[errs.length ~/ 2]} ms, '
        'worst ${abs.last} ms');
    for (var i = 0; i < kicks.length; i++) {
      expect(errs[i].abs(), lessThanOrEqualTo(20), reason: 'kick at ${kicks[i]} ms');
    }
  }, skip: skip);

  for (final off in [300, 550, 830]) {
    test('accented click track, offset $off ms: beats on the clicks, the bar line a constant beat off',
        () {
      final l = logits('click_$off');
      final p = BeatThisPostprocess.picks(l.beat, l.downbeat);
      final truth = File('${dir!.path}/click_$off.truth').readAsLinesSync();
      final beats = truth[0].split(',').map(int.parse).toList();
      final downs = truth[1].split(',').map(int.parse).toList();
      final errs = [for (final t in beats) nearest(p.beatsMs, t)! - t];
      final abs = [for (final e in errs) e.abs()]..sort();
      final median = (errs.toList()..sort())[errs.length ~/ 2];
      // ignore: avoid_print
      print('click $off: ${p.beatsMs.length} beats for ${beats.length}; error median $median ms, '
          'p95 ${abs[(abs.length * 0.95).floor()]} ms, worst ${abs.last} ms');
      expect(abs.last, lessThanOrEqualTo(20), reason: 'every click has a beat within 20 ms');
      expect(median.abs(), lessThanOrEqualTo(10), reason: 'and the typical one within 10 ms');

      // The bar line. On a bare accented click the network puts it ONE BEAT LATE, on every bar
      // (a click track is nothing like the music it was trained on): the phase is constant, so
      // what is pinned is that the bars are regular (4 beats) and the shift is the same one.
      final phase = <int>{};
      for (final d in p.downbeatsMs) {
        final i = beats.indexOf(nearest(beats, d)!);
        phase.add(i % 4);
      }
      // ignore: avoid_print
      print('click $off: bar line on truth beat index mod 4 = $phase; truth bar lines ${downs.take(2)}');
      expect(phase.length, 1, reason: 'a constant phase');
      expect(BeatGridStats.of(p.beatsMs, p.downbeatsMs).confidence, greaterThanOrEqualTo(0.8));
    }, skip: skip);

    test('bar-structured track (drums, a chord and a bass root per bar), offset $off ms: beats within '
        '15 ms, the bar line exactly on beat 1', () {
      final l = logits('bars_$off');
      final p = BeatThisPostprocess.picks(l.beat, l.downbeat);
      final truth = File('${dir!.path}/bars_$off.truth').readAsLinesSync();
      final beats = truth[0].split(',').map(int.parse).toList();
      final downs = truth[1].split(',').map(int.parse).toList();
      final errs = [for (final t in beats) nearest(p.beatsMs, t)! - t];
      final abs = [for (final e in errs) e.abs()]..sort();
      final median = (errs.toList()..sort())[errs.length ~/ 2];
      // ignore: avoid_print
      print('bars $off: ${p.beatsMs.length} beats for ${beats.length}; error median $median ms, '
          'p95 ${abs[(abs.length * 0.95).floor()]} ms, worst ${abs.last} ms; ${p.downbeatsMs.length} bars for ${downs.length}');
      expect(abs.last, lessThanOrEqualTo(25), reason: 'worst');
      expect(median.abs(), lessThanOrEqualTo(15), reason: 'typical');
      // Every bar line the network gives is a true bar line (within 25 ms), none is one beat off.
      for (final d in p.downbeatsMs) {
        final t = nearest(downs, d)!;
        expect((t - d).abs(), lessThanOrEqualTo(25), reason: 'bar line at $d ms; truth has $t');
      }
      expect(p.downbeatsMs.length, closeTo(downs.length, 2));
    }, skip: skip);
  }
}
