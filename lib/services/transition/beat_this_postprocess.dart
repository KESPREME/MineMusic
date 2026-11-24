// lib/services/transition/beat_this_postprocess.dart
//
// From the Beat This! network's per-frame logits to beat and downbeat times.
//
// A port of the "minimal" postprocessor of CPJKU/beat_this (beat_this/model/postprocessor.py,
// MIT, Copyright (c) 2024 Institute of Computational Perception, JKU Linz, Austria; the notice
// is in THIRD_PARTY/NOTICE). Kept line for line so it can be checked against the
// reference: test/fixtures/beat_this_postprocess.json holds logits and the times the reference
// gives for them (tool/beat_this/gen_fixtures.py writes it).
//
//   1. a frame is a peak when its logit is the largest within +-3 frames (+-60 ms at 50 fps),
//      and above 0 (a probability of 0.5)
//   2. peaks on adjacent frames are merged into one at their mean
//   3. each downbeat moves to the nearest beat; downbeats that land on one beat become one
//
// The network speaks in whole 20 ms frames, so its beats sit on a 20 ms lattice. The one thing
// added to the reference is [refine]: a peak that is one frame wide is moved to the top of the
// parabola through its three logits (at most half a frame). A tempo is read from intervals,
// and at 128 BPM an interval of 23.4 frames is always 23 or 24 on the lattice, which looks
// like a 4 % wobble to anything that counts steadiness; refined, the wobble is gone.

import 'dart:math' as math;

/// The network's output for one song: a logit per 20 ms frame, for beats and for downbeats.
class BeatLogits {
  const BeatLogits(this.beat, this.downbeat);
  final List<double> beat;
  final List<double> downbeat;
}

/// Beat and downbeat positions of one song.
class BeatPicks {
  const BeatPicks(this.beatsMs, this.downbeatsMs);

  /// Beat times, ms (rounded), ascending.
  final List<int> beatsMs;

  /// Downbeat (bar line) times, ms, each one of [beatsMs]; ascending.
  final List<int> downbeatsMs;

  bool get isEmpty => beatsMs.isEmpty;
}

/// The reference result before rounding to milliseconds, in seconds.
class BeatTimes {
  const BeatTimes(this.beats, this.downbeats);
  final List<double> beats;
  final List<double> downbeats;
}

class BeatThisPostprocess {
  const BeatThisPostprocess._();

  /// Frames per second of the network's output.
  static const int fps = 50;

  /// The max-pool window of the reference: 7 frames, +-3.
  static const int _pool = 7;

  /// The reference "minimal" postprocessing of [beat] and [downbeat] logits (one value per
  /// frame, same length), as times in seconds. [refine] is described in the library comment.
  static BeatTimes minimal(
    List<double> beat,
    List<double> downbeat, {
    bool refine = false,
  }) {
    final beatFrames = _peakFrames(beat, refine);
    final downFrames = _peakFrames(downbeat, refine);

    final beatTime = [for (final f in beatFrames) f / fps];
    final downTime = [for (final f in downFrames) f / fps];

    // Move each downbeat to the nearest beat (the first of two equally near, as argmin does).
    if (beatTime.isNotEmpty) {
      for (var i = 0; i < downTime.length; i++) {
        var best = 0;
        var bestD = (beatTime[0] - downTime[i]).abs();
        for (var j = 1; j < beatTime.length; j++) {
          final d = (beatTime[j] - downTime[i]).abs();
          if (d < bestD) {
            bestD = d;
            best = j;
          }
        }
        downTime[i] = beatTime[best];
      }
    }
    // Downbeats that moved onto the same beat are one (np.unique: sorted, no repeats).
    downTime.sort();
    final unique = <double>[];
    for (final t in downTime) {
      if (unique.isEmpty || unique.last != t) unique.add(t);
    }
    return BeatTimes(beatTime, unique);
  }

  /// [minimal] in milliseconds, with [refine] on.
  static BeatPicks picks(List<double> beat, List<double> downbeat, {bool refine = true}) {
    final t = minimal(beat, downbeat, refine: refine);
    final beats = [for (final s in t.beats) (s * 1000).round()];
    final downs = <int>[];
    for (final s in t.downbeats) {
      final ms = (s * 1000).round();
      if (downs.isEmpty || downs.last != ms) downs.add(ms);
    }
    return BeatPicks(beats, downs);
  }

  /// Frame positions (fractional after a merge or a refinement) of the peaks of [logits].
  static List<double> _peakFrames(List<double> logits, bool refine) {
    final n = logits.length;
    final raw = <int>[];
    for (var i = 0; i < n; i++) {
      final v = logits[i];
      if (!(v > 0)) continue;
      var isMax = true;
      final lo = math.max(0, i - _pool ~/ 2);
      final hi = math.min(n - 1, i + _pool ~/ 2);
      for (var k = lo; k <= hi; k++) {
        if (logits[k] > v) {
          isMax = false;
          break;
        }
      }
      if (isMax) raw.add(i);
    }

    // deduplicate_peaks(width=1): a run of peaks each within one frame of the running mean
    // is replaced by that mean.
    final out = <double>[];
    if (raw.isEmpty) return out;
    var p = raw[0].toDouble();
    var c = 1;
    var runStart = raw[0];
    for (var k = 1; k < raw.length; k++) {
      final p2 = raw[k];
      if (p2 - p <= 1) {
        c++;
        p += (p2 - p) / c;
      } else {
        out.add(_settle(p, c, runStart, logits, refine));
        p = p2.toDouble();
        c = 1;
        runStart = p2;
      }
    }
    out.add(_settle(p, c, runStart, logits, refine));
    return out;
  }

  /// A one-frame peak is moved to the vertex of the parabola through its neighbours.
  static double _settle(double mean, int count, int frame, List<double> logits, bool refine) {
    if (!refine || count != 1 || frame <= 0 || frame >= logits.length - 1) return mean;
    final a = logits[frame - 1];
    final b = logits[frame];
    final c = logits[frame + 1];
    final den = a - 2 * b + c;
    if (den >= 0) return mean; // not a peak shape (flat or a valley)
    final off = (0.5 * (a - c) / den).clamp(-0.5, 0.5);
    return frame + off;
  }
}
