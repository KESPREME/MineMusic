import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/beat_this_postprocess.dart';

/// THE BEAT THIS! POSTPROCESSING, CHECKED AGAINST THE REFERENCE.
///
/// test/fixtures/beat_this_postprocess.json holds logits and the beat and downbeat times (seconds)
/// that CPJKU/beat_this' "minimal" postprocessor gives for them: tool/beat_this/gen_fixtures.py
/// re-implements that reference in numpy and writes the file. The port must agree to a
/// microsecond, with refinement off (refinement is ours, and tested below).
void main() {
  final fixture = jsonDecode(File('test/fixtures/beat_this_postprocess.json').readAsStringSync())
      as Map<String, dynamic>;
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

  List<double> doubles(Object? v) => [for (final x in v! as List) (x as num).toDouble()];

  test('the fixture is the one the port was written against', () {
    expect(fixture['fps'], BeatThisPostprocess.fps);
    expect(cases.map((c) => c['name']), contains('steady_120bpm_4_4'));
    expect(cases.length, greaterThanOrEqualTo(9));
  });

  for (final c in cases) {
    test('reference case ${c['name']}', () {
      final got = BeatThisPostprocess.minimal(doubles(c['beat']), doubles(c['downbeat']));
      final beats = doubles(c['beats']);
      final downbeats = doubles(c['downbeats']);
      expect(got.beats.length, beats.length, reason: 'beat count');
      for (var i = 0; i < beats.length; i++) {
        expect(got.beats[i], closeTo(beats[i], 1e-9), reason: 'beat $i');
      }
      expect(got.downbeats.length, downbeats.length, reason: 'downbeat count');
      for (var i = 0; i < downbeats.length; i++) {
        expect(got.downbeats[i], closeTo(downbeats[i], 1e-9), reason: 'downbeat $i');
      }
    });
  }

  group('refinement', () {
    /// Logits of a smooth pulse train: a parabola-topped bump centred on each (fractional) frame.
    List<double> pulses(int frames, List<double> centres) {
      final out = List<double>.filled(frames, -6.0);
      for (final c in centres) {
        for (var i = (c - 3).floor(); i <= (c + 3).ceil(); i++) {
          if (i < 0 || i >= frames) continue;
          final v = 6.0 - 4.0 * (i - c) * (i - c);
          if (v > out[i]) out[i] = v;
        }
      }
      return out;
    }

    test('a peak between two frames is put back where it was, to under 1 ms', () {
      final centres = [for (var k = 0; k < 20; k++) 10.0 + k * 23.4375]; // 128 BPM at 50 fps
      final logits = pulses(520, centres);
      final none = BeatThisPostprocess.minimal(logits, const <double>[]);
      final refined = BeatThisPostprocess.minimal(logits, const <double>[], refine: true);
      expect(refined.beats.length, 20);
      for (var k = 0; k < 20; k++) {
        final truth = centres[k] / 50;
        expect(refined.beats[k], closeTo(truth, 0.001), reason: 'refined beat $k');
        // The lattice alone cannot do better than a frame.
        expect((none.beats[k] - truth).abs(), lessThanOrEqualTo(0.0101));
      }
      final errNone = [for (var k = 0; k < 20; k++) (none.beats[k] - centres[k] / 50).abs()];
      final errRef = [for (var k = 0; k < 20; k++) (refined.beats[k] - centres[k] / 50).abs()];
      expect(errRef.reduce(math.max), lessThan(errNone.reduce(math.max)));
    });

    test('refinement moves a peak by at most half a frame and not at the ends', () {
      final l = List<double>.filled(30, -6.0);
      l[0] = 5;
      l[1] = 4.9;
      l[28] = 4.9;
      l[29] = 5;
      final r = BeatThisPostprocess.minimal(l, const <double>[], refine: true);
      expect(r.beats, [0.0, 29 / 50]);
      final m = List<double>.filled(30, -6.0);
      m[10] = 5;
      m[11] = 4.99;
      m[9] = -5.9;
      final r2 = BeatThisPostprocess.minimal(m, const <double>[], refine: true);
      expect((r2.beats.single - 10 / 50).abs(), lessThanOrEqualTo(0.5 / 50 + 1e-12));
    });

    test('a merged plateau stays on its mean (refinement only moves single peaks)', () {
      final l = List<double>.filled(30, -6.0);
      l[10] = l[11] = 4.0;
      final r = BeatThisPostprocess.minimal(l, const <double>[], refine: true);
      expect(r.beats, [10.5 / 50]);
    });

    test('picks() gives whole milliseconds, downbeats among the beats', () {
      final beat = pulses(300, [10.3, 35.1, 60.2, 85.0, 110.4, 135.2]);
      final down = pulses(300, [10.3, 110.4]);
      final p = BeatThisPostprocess.picks(beat, down);
      expect(p.beatsMs.length, 6);
      expect(p.downbeatsMs.length, 2);
      for (final d in p.downbeatsMs) {
        expect(p.beatsMs, contains(d));
      }
      expect(p.beatsMs, orderedEquals([...p.beatsMs]..sort()));
    });
  });
}
