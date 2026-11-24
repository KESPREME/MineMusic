// lib/services/transition/beat_grid_stats.dart
//
// What a list of beats and bar lines says about itself: a tempo and how far it can be trusted.
//
// The beat tracker (Beat This!) gives times, not a tempo and not a doubt. The planner needs
// both: it counts a mix in beats of one tempo, and it beat-matches only a grid it trusts
// (TransitionPlanner.minBeatConfidence, 0.55). The meaning chosen for 0.55 is "a DJ could lock
// this": the beats come at an even pace, and the bars come at an even count of beats.
//
//   bpm          the median of the average beat length over every 8 consecutive beats
//                (one interval is only as exact as a frame; eight are eight times better),
//                folded by octaves into [minBpm, maxBpm]
//   steadiness   the share of beat intervals within +-4 % of the median interval of the 16
//                beats around them (a drifting tempo passes; a shaky one does not), read through
//                a ramp: 0.9 and above is a full mark, 0.4 and below is none. A tracker is not
//                exact (one interval in ten is a frame off), but a share near a half is what a
//                player who pushes and pulls the beat gives, and that cannot be locked to.
//   consistency  the share of 16-beat windows whose own median interval is within +-4 % of
//                the song's (a tempo that is one thing at the start and another at the end
//                is not one tempo; the planner's bpm, rate and overlap are the song's)
//   bars         the share of bars made of exactly 4 beats, or of exactly 3 when a song is in
//                3/4 (whichever fits more bars)
//
//   beatConfidence = steadiness x consistency x bars
//
// Calibrated on synthetic grids (test/transition/beat_grid_stats_test.dart) and on the
// 42.7 s 128 BPM 4-on-the-floor mix; NOT on a library of real songs, which is why the planner's
// gate is left where it was.

import 'dart:math' as math;

class BeatGridStats {
  const BeatGridStats({required this.bpm, required this.confidence});

  /// No tempo and no trust.
  static const BeatGridStats none = BeatGridStats(bpm: 0, confidence: 0);

  /// Beats per minute, 0 when there are too few beats to say.
  final double bpm;

  /// 0..1.
  final double confidence;

  static const double minBpm = 70;
  static const double maxBpm = 180;

  /// An interval within this share of the local median is "even".
  static const double tolerance = 0.04;

  /// Beats around an interval whose median is "local".
  static const int window = 16;

  /// Beats needed before any of this means anything.
  static const int minBeats = 8;

  static BeatGridStats of(List<int> beatsMs, List<int> downbeatsMs) {
    if (beatsMs.length < minBeats) return none;
    final iv = <double>[
      for (var i = 1; i < beatsMs.length; i++) (beatsMs[i] - beatsMs[i - 1]).toDouble(),
    ];
    if (iv.any((v) => v <= 0)) return none;

    final bpm = tempo(beatsMs);
    if (bpm <= 0) return none;

    final overall = _median(List<double>.of(iv));
    final steadiness = _ramp(_steadiness(iv, overall));
    final consistency = _consistency(iv, overall);
    final bars = _barRegularity(beatsMs, downbeatsMs);
    return BeatGridStats(
      bpm: bpm,
      confidence: (steadiness * consistency * bars).clamp(0.0, 1.0).toDouble(),
    );
  }

  /// The tempo of [beatsMs]: see the library comment. 0 when there are too few beats.
  static double tempo(List<int> beatsMs) {
    if (beatsMs.length < 2) return 0;
    const span = 8;
    final spans = <double>[];
    if (beatsMs.length > span) {
      for (var i = 0; i + span < beatsMs.length; i++) {
        spans.add((beatsMs[i + span] - beatsMs[i]) / span);
      }
    } else {
      spans.add((beatsMs.last - beatsMs.first) / (beatsMs.length - 1));
    }
    final beatMs = _median(spans);
    if (beatMs <= 0) return 0;
    return fold(60000.0 / beatMs);
  }

  /// [bpm] doubled or halved until it lies in [minBpm, maxBpm].
  static double fold(double bpm) {
    if (bpm <= 0) return 0;
    var b = bpm;
    while (b < minBpm) {
      b *= 2;
    }
    while (b > maxBpm) {
      b /= 2;
    }
    return b;
  }

  static double _steadiness(List<double> iv, double overall) {
    var even = 0;
    for (var i = 0; i < iv.length; i++) {
      final med = _localMedian(iv, i);
      if ((iv[i] - med).abs() <= tolerance * med) even++;
    }
    return even / iv.length;
  }

  /// [share] on a ramp from [steadyFloor] (0) to [steadyFull] (1).
  static double _ramp(double share) =>
      ((share - steadyFloor) / (steadyFull - steadyFloor)).clamp(0.0, 1.0).toDouble();

  static const double steadyFloor = 0.4;
  static const double steadyFull = 0.9;

  static double _consistency(List<double> iv, double overall) {
    var near = 0;
    for (var i = 0; i < iv.length; i++) {
      final med = _localMedian(iv, i);
      if ((med - overall).abs() <= tolerance * overall) near++;
    }
    return near / iv.length;
  }

  /// The median of the [window] intervals centred on [i] (fewer at the ends of the song).
  static double _localMedian(List<double> iv, int i) {
    final lo = math.max(0, i - window ~/ 2);
    final hi = math.min(iv.length, i + window ~/ 2);
    return _median(iv.sublist(lo, hi));
  }

  /// The share of bars (the beats from one bar line up to the next) that have the song's usual
  /// count: 4, or 3 when more bars have 3 than 4. Half when there are too few bar lines to tell.
  static double _barRegularity(List<int> beatsMs, List<int> downbeatsMs) {
    if (downbeatsMs.length < 3) return 0.5;
    var threes = 0;
    var fours = 0;
    var bars = 0;
    var b = 0;
    for (var k = 0; k + 1 < downbeatsMs.length; k++) {
      while (b < beatsMs.length && beatsMs[b] < downbeatsMs[k]) {
        b++;
      }
      var count = 0;
      var j = b;
      while (j < beatsMs.length && beatsMs[j] < downbeatsMs[k + 1]) {
        count++;
        j++;
      }
      bars++;
      if (count == 4) fours++;
      if (count == 3) threes++;
    }
    if (bars == 0) return 0.5;
    return math.max(fours, threes) / bars;
  }

  static double _median(List<double> v) {
    if (v.isEmpty) return 0;
    v.sort();
    final m = v.length ~/ 2;
    return v.length.isOdd ? v[m] : (v[m - 1] + v[m]) / 2;
  }
}
