// lib/services/transition/mix_landmarks.dart
//
// The musical landmarks of a song and the level rules that go with them
// (docs/PLAN-automix-v4.md, "Musical landmarks"): where the incoming song's voice or drop
// arrives, how good a bar line is for leaving the outgoing one, and where its music really
// ends. Pure: TrackAnalysis in, numbers out. The thresholds and weights are on MixPlanner.
// All of it rests on the analyser's per-second curves and is unmeasured on real music.

import 'dart:math' as math;

import 'loudness.dart';
import 'track_analysis.dart';
import 'transition_planner.dart';

class MixLandmarks {
  const MixLandmarks._();

  /// The incoming song's anchor, ms: the earlier of its first vocal onset and its first energy
  /// step, on a bar line, inside its first minute. Null without a trusted grid, when it has
  /// neither, or when it sings or is at full level from its first two bars.
  static int? anchorMs(TrackAnalysis inc) {
    final db = inc.downbeatsMs;
    if (!inc.hasBeats || inc.beatConfidence < MixPlanner.alignConfidence || db.isEmpty) return null;
    final first = firstBar(inc);
    if (first >= db.length) return null;
    final barMs = 240000.0 / inc.bpm;
    final lead = (MixPlanner.anchorVocalLeadBars * barMs).round();
    final head = db[first] + lead;

    bool sung(int s) => s >= 0 && s < inc.vocal.length && inc.vocal[s] >= TrackAnalysis.vocalThreshold;
    // A sustained voice, not a blip: 3 of the following 4 seconds sing too.
    bool onset(int s) => sung(s) && [1, 2, 3, 4].where((k) => sung(s + k)).length >= 3;
    int at(int s) => inc.vocalFromMs + s * 1000;

    for (var s = 0; s < inc.vocal.length && at(s) < head; s++) {
      if (at(s) + 1000 > db[first] && onset(s)) return null;
    }
    if (inc.hasLoudness && inc.lufsBetween(db[first], head) >= inc.integratedLufs - MixPlanner.anchorFullDb) {
      return null;
    }

    int? vocal;
    for (var s = 0; s < inc.vocal.length && at(s) < MixPlanner.anchorWindowMs; s++) {
      if (at(s) < head || !onset(s)) continue;
      var quiet = true;
      for (var k = (at(s) - lead - inc.vocalFromMs) ~/ 1000; k < s; k++) {
        if (sung(k)) quiet = false;
      }
      if (!quiet) continue;
      vocal = _nearest(db, at(s));
      break;
    }

    int? step;
    if (inc.hasLoudness) {
      const bars = MixPlanner.anchorStepBars;
      final span = (bars * barMs).round();
      // How far the next four bars rise over the previous four at bar line [i], or null when
      // they are no step.
      double? rise(int i) {
        final next = inc.lufsBetween(db[i], db[i] + span);
        final up = next - inc.lufsBetween(db[i - bars], db[i]);
        return up >= MixPlanner.anchorStepDb && next >= inc.integratedLufs - MixPlanner.anchorFullDb ? up : null;
      }

      for (var i = first + bars; i < db.length && db[i] < MixPlanner.anchorWindowMs; i++) {
        var up = rise(i);
        if (up == null) continue;
        // The window reaches the step before the bar line does: walk on to where it is sharpest.
        var k = i;
        while (k + 1 < db.length) {
          final later = rise(k + 1);
          if (later == null || later <= up!) break;
          up = later;
          k++;
        }
        if (db[k] < MixPlanner.anchorWindowMs) step = db[k];
        break;
      }
    }

    if (vocal == null) return step;
    return step == null ? vocal : math.min(vocal, step);
  }

  /// Where a song with no anchor is entered: [floorMs], unless it opens on next to nothing (its
  /// first 2 s more than [MixPlanner.entryQuietDb] under the song). Then the first of the next
  /// [MixPlanner.entryBars] bar lines, at most [MixPlanner.entryMaxMs] later, whose 2 s are
  /// [MixPlanner.entryRiseDb] stronger than the opening and within [MixPlanner.entryBodyDb] of the
  /// song. A detected voice is never skipped, and without a trusted grid and measured loudness
  /// nothing is.
  static int entryMs(TrackAnalysis inc, int incMs, int floorMs) {
    if (!inc.hasLoudness || !inc.hasBeats || inc.beatConfidence < MixPlanner.alignConfidence) return floorMs;
    const window = MixPlanner.entryWindowMs;
    final head = inc.lufsBetween(floorMs, floorMs + window);
    if (head >= inc.integratedLufs - MixPlanner.entryQuietDb) return floorMs;
    final maxSkip = math.min(MixPlanner.entryMaxMs,
        math.min((incMs * MixPlanner.maxIntroSkipFraction).floor(), MixPlanner.maxIntroSkipMs));
    var looked = 0;
    for (final d in inc.downbeatsMs) {
      if (d <= floorMs) continue;
      if (++looked > MixPlanner.entryBars || d - floorMs > maxSkip) break;
      if (inc.lastVocalMs(floorMs, d) != null) break;
      final next = inc.lufsBetween(d, d + window);
      if (next >= head + MixPlanner.entryRiseDb && next >= inc.integratedLufs - MixPlanner.entryBodyDb) return d;
    }
    return floorMs;
  }

  /// The index of the first bar line of the music (at or after the dead air).
  static int firstBar(TrackAnalysis a) {
    var i = 0;
    while (i < a.downbeatsMs.length && a.downbeatsMs[i] < a.audibleStartMs) {
      i++;
    }
    return i;
  }

  static int _nearest(List<int> sorted, int ms) {
    var best = sorted.first;
    for (final d in sorted) {
      if ((d - ms).abs() < (best - ms).abs()) best = d;
    }
    return best;
  }

  /// Where [a]'s music ends for a mix: [contentEnd], moved back over a tail in which every second
  /// stays more than [MixPlanner.deadTailDb] under the song. A mix over it would be a dead zone.
  static int musicEndMs(TrackAnalysis a, int contentEnd) {
    if (!a.hasLoudness) return contentEnd;
    final floor = a.integratedLufs - MixPlanner.deadTailDb;
    for (var s = math.min(a.levelsLufs.length, (contentEnd + 999) ~/ 1000) - 1; s >= 0; s--) {
      if (a.levelsLufs[s] >= floor) return math.min(contentEnd, (s + 1) * 1000);
    }
    return contentEnd;
  }

  /// The share of [fromMs, toMs) the vocal curve covers, 0 when not measured.
  static double vocalCovered(TrackAnalysis a, int fromMs, int toMs) {
    var covered = 0, all = 0;
    for (var t = fromMs; t < toMs; t += 1000) {
      final s = (t - a.vocalFromMs) ~/ 1000;
      all++;
      if (t >= a.vocalFromMs && s < a.vocal.length) covered++;
    }
    return all == 0 ? 0 : covered / all;
  }

  /// The share of the curve's seconds in [fromMs, toMs) that are vocal, 0 when not measured.
  static double vocalShare(TrackAnalysis a, int fromMs, int toMs) {
    var sung = 0, all = 0;
    for (var t = fromMs; t < toMs; t += 1000) {
      final s = (t - a.vocalFromMs) ~/ 1000;
      if (s < 0 || s >= a.vocal.length) continue;
      all++;
      if (a.vocal[s] >= TrackAnalysis.vocalThreshold) sung++;
    }
    return all == 0 ? 0 : sung / all;
  }

  /// Whether the curve covers all of [fromMs, toMs) and has no voice there. Unmeasured is unknown.
  static bool silentOfVoice(TrackAnalysis a, int fromMs, int toMs) =>
      fromMs >= a.vocalFromMs &&
      (toMs - a.vocalFromMs + 999) ~/ 1000 <= a.vocal.length &&
      a.lastVocalMs(fromMs, toMs) == null;

  /// Whether [a] is still playing in [fromMs, toMs): within [MixPlanner.echoPlayingDb] of its own
  /// level. Unmeasured is not playing.
  static bool stillPlaying(TrackAnalysis a, int fromMs, int toMs) {
    if (!a.hasLoudness) return false;
    final level = a.lufsBetween(fromMs, toMs);
    return level > LoudnessProfile.silent && level >= a.integratedLufs - MixPlanner.echoPlayingDb;
  }

  /// The seconds of [startMs, endMs) of [out] in which it and [inc] (read from [cueMs] for [bMs] over
  /// the same stretch) both have a voice, and the same with the middle 60 % counted twice. A second a
  /// curve does not cover counts for nothing: it is unknown, not silent.
  static (double, double) sharedVoice(
    TrackAnalysis out,
    TrackAnalysis inc, {
    required int startMs,
    required int endMs,
    required int cueMs,
    required double bMs,
  }) {
    bool sung(TrackAnalysis a, double ms) {
      final s = (ms - a.vocalFromMs) ~/ 1000;
      return ms >= a.vocalFromMs && s < a.vocal.length && a.vocal[s] >= TrackAnalysis.vocalThreshold;
    }

    final length = endMs - startMs;
    var seconds = 0.0, weighted = 0.0;
    for (var t = 0; t < length; t += 1000) {
      final slice = math.min(1000, length - t);
      final mid = t + slice / 2;
      if (!sung(out, startMs + mid) || !sung(inc, cueMs + mid * bMs / length)) continue;
      seconds += slice / 1000;
      weighted += (mid >= 0.2 * length && mid <= 0.8 * length ? 2 : 1) * slice / 1000;
    }
    return (seconds, weighted);
  }

  /// How good it is to leave [out] over [startMs, endMs): higher is better. The incoming song is
  /// read from [cueMs] for [bMs] over the same stretch. [phrase] is the start's bar line counted
  /// from the first bar of the music.
  static double exitScore(
    TrackAnalysis out,
    TrackAnalysis inc, {
    required int startMs,
    required int endMs,
    required int contentEnd,
    required int phrase,
    required double barMs,
    required int cueMs,
    required double bMs,
    required bool early,
  }) {
    var score = 0.0;
    if (phrase % 8 == 0) {
      score += MixPlanner.exitPhrase8;
    } else if (phrase % 4 == 0) {
      score += MixPlanner.exitPhrase4;
    }
    if (early && out.mixOutMs > 0 && (startMs - out.mixOutMs).abs() <= barMs) score += MixPlanner.exitOutro;

    final two = (2 * barMs).round();
    var body = 1.0;
    if (out.hasLoudness) {
      var loud = 0, all = 0;
      for (var t = startMs; t < endMs; t += 1000) {
        all++;
        final s = (t + 500) ~/ 1000;
        if (s < out.levelsLufs.length && out.levelsLufs[s] >= out.integratedLufs - MixPlanner.exitBodyDb) loud++;
      }
      body = loud / all;
      // A release: the last two bars, or what follows, sit under where the overlap began.
      var low = out.lufsBetween(endMs - two, endMs);
      final after = math.min(endMs + two, contentEnd);
      if (after - endMs >= 1000) low = math.min(low, out.lufsBetween(endMs, after));
      if (out.lufsBetween(startMs, startMs + two) - low >= MixPlanner.exitReleaseDb) score += MixPlanner.exitRelease;
      final heard = out.lufsBetween(math.max(0, startMs - MixPlanner.exitLeadMs), startMs);
      var sag = 0.0;
      var n = 0;
      for (var t = startMs; t + 1000 <= (startMs + endMs) ~/ 2; t += 1000) {
        sag += (heard - MixPlanner.exitSagFreeDb - out.lufsBetween(t, t + 1000)).clamp(0.0, MixPlanner.exitSagMaxDb);
        n++;
      }
      if (n > 0) score -= MixPlanner.exitSag * sag / n;
    }
    score += MixPlanner.exitBody * body;

    score -= MixPlanner.exitCut * vocalShare(out, endMs - two, endMs);

    score -= MixPlanner.exitClash *
        sharedVoice(out, inc, startMs: startMs, endMs: endMs, cueMs: cueMs, bMs: bMs).$2;

    score -= MixPlanner.exitSkip * (contentEnd - endMs) / TransitionPlanner.maxSkippedTailMs;
    return score;
  }
}
