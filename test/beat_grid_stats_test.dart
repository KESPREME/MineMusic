import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/beat_grid_stats.dart';

/// WHAT "THE GRID CAN BE TRUSTED" MEANS (AM3).
///
/// The planner beat-matches from 0.55. These grids are built from known beat times, so the answer
/// is known by construction. The calibration targets of the brief: a steady 4/4 track lands at or
/// above 0.8, a rubato track under 0.3. How the number lands on real songs is not measured.

/// [bars] bars of [perBar] beats; beat k is at k x beatMs(k) accumulated.
({List<int> beats, List<int> downbeats}) grid(
  double Function(int beat) beatMs, {
  required int beats,
  int perBar = 4,
  double jitterMs = 0,
  int seed = 7,
  int startMs = 500,
  int Function(int bar)? beatsInBar,
}) {
  final rng = math.Random(seed);
  final b = <int>[];
  final d = <int>[];
  var t = startMs.toDouble();
  var inBar = 0;
  var bar = 0;
  var thisBar = beatsInBar?.call(0) ?? perBar;
  for (var k = 0; k < beats; k++) {
    final j = jitterMs == 0 ? 0.0 : (rng.nextDouble() * 2 - 1) * jitterMs;
    b.add((t + j).round());
    if (inBar == 0) d.add((t + j).round());
    inBar++;
    if (inBar == thisBar) {
      inBar = 0;
      bar++;
      thisBar = beatsInBar?.call(bar) ?? perBar;
    }
    t += beatMs(k);
  }
  return (beats: b, downbeats: d);
}

BeatGridStats stats(({List<int> beats, List<int> downbeats}) g) =>
    BeatGridStats.of(g.beats, g.downbeats);

void main() {
  group('tempo', () {
    test('a steady 128 BPM grid reads 128', () {
      final g = grid((_) => 60000 / 128, beats: 200);
      expect(BeatGridStats.tempo(g.beats), closeTo(128, 0.1));
    });

    test('is read from 8-beat spans, so a 20 ms frame lattice does not smear it', () {
      // 468.75 ms beats rounded to the 20 ms lattice of the network: 460/480 alternating.
      final lattice = <int>[];
      for (var k = 0; k < 120; k++) {
        lattice.add((k * 468.75 / 20).round() * 20);
      }
      expect(BeatGridStats.tempo(lattice), closeTo(128, 0.8));
      // The median single interval would say 130.4 or 125.
      final iv = [for (var i = 1; i < lattice.length; i++) lattice[i] - lattice[i - 1]];
      expect(iv.toSet().length, greaterThan(1));
    });

    test('is folded into 70-180 BPM', () {
      expect(BeatGridStats.fold(64), 128);
      expect(BeatGridStats.fold(256), 128);
      expect(BeatGridStats.fold(200), 100);
      expect(BeatGridStats.fold(60), 120);
      expect(BeatGridStats.fold(70), 70);
      expect(BeatGridStats.fold(180), 180);
      expect(BeatGridStats.fold(0), 0);
      final slow = grid((_) => 60000 / 60, beats: 80);
      expect(BeatGridStats.tempo(slow.beats), closeTo(120, 0.1));
    });

    test('needs at least two beats', () {
      expect(BeatGridStats.tempo(const <int>[]), 0);
      expect(BeatGridStats.tempo(const <int>[1000]), 0);
      expect(BeatGridStats.tempo(const [1000, 1500]), closeTo(120, 1e-9));
    });
  });

  group('confidence', () {
    test('a steady 4/4 track at 128 BPM is trusted (>= 0.8)', () {
      final s = stats(grid((_) => 60000 / 128, beats: 240, jitterMs: 3));
      expect(s.bpm, closeTo(128, 0.3));
      expect(s.confidence, greaterThanOrEqualTo(0.8));
    });

    test('is as good at 90 and at 170 BPM', () {
      for (final bpm in [90.0, 170.0]) {
        final s = stats(grid((_) => 60000 / bpm, beats: 240, jitterMs: 3));
        expect(s.confidence, greaterThanOrEqualTo(0.8), reason: '$bpm BPM');
      }
    });

    test('a slow drift (a live drummer easing 120 to 126 BPM over the song) is still locked', () {
      final s = stats(grid((k) => 60000 / (120 + 6 * k / 240), beats: 240, jitterMs: 3));
      expect(s.confidence, greaterThanOrEqualTo(0.8));
    });

    test('a 3/4 track whose bars are all three beats is as trusted as a 4/4 one', () {
      final s = stats(grid((_) => 60000 / 120, beats: 180, perBar: 3, jitterMs: 3));
      expect(s.confidence, greaterThanOrEqualTo(0.8));
    });

    test('swing (long-short beats, 62 %) does not break the grid of the beats themselves', () {
      // Swing lives between the beats; the beats of a swung 4/4 groove stay even.
      final s = stats(grid((_) => 60000 / 100, beats: 200, jitterMs: 6));
      expect(s.confidence, greaterThanOrEqualTo(0.8));
      // A grid that follows the swung off-beats (alternating 62 % / 38 % of a beat) is not locked.
      final swungBeats = stats(grid((k) => (k.isEven ? 0.62 : 0.38) * 2 * 60000 / 100, beats: 200));
      expect(swungBeats.confidence, lessThan(0.3));
    });

    test('rubato (each beat 6-10 % early or late) is under 0.3', () {
      final s = stats(grid((_) => 60000 / 110, beats: 200, jitterMs: 55));
      expect(s.confidence, lessThan(0.3));
    });

    test('a tempo that changes every few bars is under 0.3', () {
      // 16 beats each of 100, 112, 124, 136 BPM, over and over.
      const tempi = [100.0, 112.0, 124.0, 136.0];
      final s = stats(grid((k) => 60000 / tempi[(k ~/ 16) % 4], beats: 256));
      expect(s.confidence, lessThan(0.3));
    });

    test('one step of tempo, 120 to 128 at bar 9, keeps the lists exact and the trust above the gate',
        () {
      final g = grid((k) => 60000 / (k < 32 ? 120 : 128), beats: 140);
      final s = stats(g);
      // 32 of 139 intervals are the old tempo; the song's tempo is the one that lasts.
      expect(s.bpm, closeTo(128, 0.5));
      expect(s.confidence, greaterThan(0.55));
      expect(s.confidence, lessThan(0.9), reason: 'the first bars disagree with the song tempo');
    });

    test('an irregular bar structure (4, 4, 5, 3, 4, ...) lowers it', () {
      final even = stats(grid((_) => 60000 / 120, beats: 200));
      final odd = stats(grid((_) => 60000 / 120,
          beats: 200, beatsInBar: (bar) => const [4, 5, 3, 4, 6, 4][bar % 6]));
      expect(even.confidence, greaterThanOrEqualTo(0.8));
      expect(odd.confidence, lessThan(0.55));
    });

    test('too few beats, or none, is no trust', () {
      expect(BeatGridStats.of(const <int>[], const <int>[]).confidence, 0);
      expect(BeatGridStats.of(const [0, 500, 1000, 1500], const [0]).confidence, 0);
      expect(BeatGridStats.of(const [0, 500, 1000, 1500], const [0]).bpm, 0);
    });

    test('without bar lines the bars count against it, not for it', () {
      final g = grid((_) => 60000 / 128, beats: 200);
      final noBars = BeatGridStats.of(g.beats, const <int>[]);
      final bars = BeatGridStats.of(g.beats, g.downbeats);
      expect(noBars.confidence, lessThan(bars.confidence));
      expect(noBars.confidence, closeTo(0.5 * bars.confidence, 0.01));
    });

    test('beats that do not advance are no grid', () {
      expect(BeatGridStats.of(const [0, 0, 0, 0, 0, 0, 0, 0, 0], const [0, 0, 0]).bpm, 0);
    });
  });
}
