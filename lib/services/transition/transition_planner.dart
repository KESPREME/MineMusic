// lib/services/transition/transition_planner.dart
//
// Decides HOW one song joins the next: where the incoming song starts, where it
// is cued, how long they overlap. Pure and deterministic - no player, no clock -
// so every rule is a table-test.
//
// TIERS, most to least ambitious
//
//   none          the songs join as they always did (gapless album, too short,
//                 transitions off)
//   crossfade     a fixed-length equal-power fade ending at the song's end
//   smart         AutoMix with analysis: the fade is placed over the song's own
//                 outro, silence is skipped on both sides, the length is chosen
//   beatmatched   smart, plus both songs enter on a bar line, and (if allowed)
//                 the incoming tempo is nudged to the outgoing one
//
// Every tier degrades to the one above it when its evidence is missing, so a
// song that has not been analysed (yet) still gets a clean crossfade.
//
// The numbers (0.55 beat confidence, +-4% tempo, 3-10 s smart fade) are the ones
// BitChord arrived at by measurement; they are starting points to be re-tuned on
// this app's own listening set, not facts about music.

import 'dart:math' as math;

import 'loudness.dart';
import 'mix_landmarks.dart';
import 'mix_plan.dart';
import 'track_analysis.dart';
import 'transition_settings.dart';

enum PlanKind { none, crossfade, smart, beatmatched }

class TransitionPlan {
  const TransitionPlan({
    required this.kind,
    required this.reason,
    this.startAtMs = 0,
    this.endAtMs = 0,
    this.cueMs = 0,
    this.incomingRate = 1.0,
  });

  const TransitionPlan.none(String reason)
      : this(kind: PlanKind.none, reason: reason);

  final PlanKind kind;

  /// Why - for logs and the "AutoMix is doing X" readout.
  final String reason;

  /// Position in the OUTGOING song at which the incoming song becomes audible.
  final int startAtMs;

  /// Position in the outgoing song at which it has faded to silence.
  final int endAtMs;

  /// Where in the INCOMING song playback begins.
  final int cueMs;

  /// Tempo stretch applied to the incoming song (1.0 = none).
  final double incomingRate;

  int get fadeMs => endAtMs - startAtMs;
  bool get isNone => kind == PlanKind.none;

  /// Whether the join is a real mix (as opposed to a plain fade). Drives the
  /// "mixing" indicator: a plain crossfade needs no announcement.
  bool get isMix => kind == PlanKind.smart || kind == PlanKind.beatmatched;

  @override
  String toString() => 'TransitionPlan($kind, $reason, '
      'start=$startAtMs end=$endAtMs cue=$cueMs rate=$incomingRate)';
}

class PlanRequest {
  const PlanRequest({
    required this.durationMs,
    required this.style,
    required this.crossfadeMs,
    this.nextDurationMs = 0,
    this.crossfadeAlbums = false,
    this.matchTempo = false,
    this.albumSequential = false,
    this.mixLength,
    this.mixEarly = true,
    this.outgoing,
    this.incoming,
  });

  final int durationMs;
  final int nextDurationMs;
  final TransitionStyle style;
  final int crossfadeMs;
  final bool crossfadeAlbums;
  final bool matchTempo;

  /// True when this pair is consecutive tracks of one album.
  final bool albumSequential;

  /// AutoMix: null, as the app plays it, lets every pair find its own length
  /// ([MixPlanner.naturalMs]); the mix lab and the tests can pin one.
  final MixLength? mixLength;

  /// AutoMix: may the overlap start at the outgoing song's mix-out cue (its outro) rather than
  /// at its end? The engine turns this off for a pair whose analysis arrived too late to use the
  /// cue (the cue is already behind us, or too near to arm), which is today's end placement.
  final bool mixEarly;

  final TrackAnalysis? outgoing;
  final TrackAnalysis? incoming;
}

class TransitionPlanner {
  const TransitionPlanner._();

  /// Never run a transition into the last moments of the file: the player may
  /// already be reading on into the next item there.
  static const int tailGuardMs = 250;

  /// Under this a song is too short to give any of itself to a transition.
  static const int minTrackMs = 6000;

  /// A fade never swallows more than this fraction of the song.
  static const double maxFadeFraction = 1 / 3;

  static const int smartMinFadeMs = 3000;
  static const int smartMaxFadeMs = 10000;

  /// A silent lead-in longer than this is not skipped (it may be deliberate).
  static const int maxSkippedLeadInMs = 8000;

  static const double minBeatConfidence = 0.55;
  static const double maxTempoDeviation = 0.04;

  /// Below this fraction of the song, "the music ends here" is not believed:
  /// it is more likely a hidden track after silence than the end of the song.
  static const double minTrustedContentFraction = 0.6;

  static TransitionPlan plan(PlanRequest r) {
    if (r.durationMs < minTrackMs) return const TransitionPlan.none('too-short');
    if (r.albumSequential && !r.crossfadeAlbums) {
      return const TransitionPlan.none('album-gapless');
    }

    if (r.style == TransitionStyle.automix) {
      final smart = _smart(r);
      if (smart != null) return smart;
      // AutoMix never reads the crossfade-seconds slider: its length is the Mix length.
      return _crossfade(r, reason: 'automix-fallback', wantedMs: unanalysedMixMs(r.mixLength));
    }
    return _crossfade(r, reason: 'crossfade', wantedMs: r.crossfadeMs);
  }

  // ── Crossfade ─────────────────────────────────────────────────────────────

  static TransitionPlan _crossfade(PlanRequest r, {required String reason, required int wantedMs}) {
    final fade = _boundedFade(wantedMs, r.durationMs);
    final end = r.durationMs - tailGuardMs;
    return TransitionPlan(
      kind: PlanKind.crossfade,
      reason: reason,
      startAtMs: end - fade,
      endAtMs: end,
    );
  }

  static int _boundedFade(int wantedMs, int durationMs) {
    final cap = (durationMs * maxFadeFraction).floor();
    return math.max(500, math.min(wantedMs, cap));
  }

  // ── AutoMix ───────────────────────────────────────────────────────────────

  static TransitionPlan? _smart(PlanRequest r) {
    final out = r.outgoing;
    final inc = r.incoming;
    if (out == null || inc == null) return null; // not measured yet
    if (!out.isUsable || !inc.isUsable) return null;
    if (!out.matchesDuration(r.durationMs)) return null;
    if (r.nextDurationMs > 0 && !inc.matchesDuration(r.nextDurationMs)) {
      return null;
    }

    // Where the outgoing song actually stops being music.
    var contentEnd = r.durationMs - tailGuardMs;
    if (out.contentEndMs > 0) {
      if (out.contentEndMs < r.durationMs * minTrustedContentFraction) {
        return null; // implausible: distrust the whole analysis
      }
      contentEnd = math.min(contentEnd, out.contentEndMs);
    }

    // The overlap may start at the song's own mix-out cue (see [placeMix]).
    final early = _leavesEarly(r, out, contentEnd);

    // Skip dead air at the head of the incoming song (or enter on its first bar line).
    var cue = math.min(inc.audibleStartMs, maxSkippedLeadInMs);
    if (inc.mixInMs > 0 && inc.mixInMs <= maxSkippedLeadInMs) cue = inc.mixInMs;
    if (cue < 0) cue = 0;

    // Both songs enter on a bar line (and the incoming tempo is nudged) when the grids and tempos
    // allow it; the overlap is then the Mix length in bars, from a phrase of the outgoing song.
    MixPlacement? place(_BeatGate? gate) {
      final enter = gate?.cue ?? cue;
      final length = chooseLength(r.mixLength ?? MixLength.balanced, out, inc,
          fromMs: early ? out.mixOutMs : contentEnd - instrumentalWindowMs,
          contentEnd: contentEnd,
          cue: enter,
          keyClash: gate != null);
      return placeMix(
        request: r,
        out: out,
        inc: inc,
        contentEnd: contentEnd,
        cueMs: enter,
        length: length,
        early: early,
        rate: gate?.rate ?? 1.0,
        requireSnap: gate != null,
      );
    }

    var gate = _beatGate(out, inc, audibleStart: cue, matchTempo: r.matchTempo);
    var placed = place(gate);
    if (placed == null && gate != null) {
      gate = null; // no phrase to start on: the same overlap, not bar-aligned
      placed = place(null);
    }
    if (placed == null) return null; // never mid-song, never without room

    final rate = gate?.rate ?? 1.0;
    return TransitionPlan(
      kind: gate != null ? PlanKind.beatmatched : PlanKind.smart,
      reason: gate == null ? 'smart' : (rate == 1.0 ? 'beats-aligned' : 'beats-matched'),
      startAtMs: placed.startMs,
      endAtMs: placed.endMs,
      cueMs: gate?.cue ?? cue,
      incomingRate: rate,
    );
  }

  /// Folds [incoming] by octaves (x2 or /2) toward [outgoing], the way a DJ
  /// counts 63 BPM against 126.
  static double alignTempoOctave(double outgoingBpm, double incomingBpm) {
    if (outgoingBpm <= 0 || incomingBpm <= 0) return incomingBpm;
    var aligned = incomingBpm;
    while (aligned / outgoingBpm > 1.5) {
      aligned /= 2;
    }
    while (aligned / outgoingBpm < 0.67) {
      aligned *= 2;
    }
    return aligned;
  }

  /// Grid confidence from which a start is snapped to a bar line (the segue's rule).
  static const double alignConfidence = 0.3;

  /// Grid confidence from which an overlap is counted in bars of the outgoing grid and both of
  /// its edges sit on that grid (BitChord trusts a phrase grid from 0.2 too).
  static const double placeConfidence = 0.2;

  /// Keys this many steps apart on the Camelot wheel clash: the length steps down one. Keys
  /// further than [longMaxKeyDistance] apart rule out [MixLength.long].
  static const int clashKeyDistance = 4;
  static const int longMaxKeyDistance = 1;

  /// Steps between the keys of [out] and [inc] on the Camelot wheel, or null when either key was not
  /// measured or is too weak to believe (the planner then behaves as it did before keys existed).
  static int? keyDistance(TrackAnalysis out, TrackAnalysis inc) {
    final a = out.musicalKey;
    final b = inc.musicalKey;
    if (a == null || b == null) return null;
    return a.distanceTo(b);
  }

  /// "Instrumental enough" for [MixLength.long]: the outgoing song's closing stretch and the
  /// incoming song's opening [instrumentalWindowMs] are each at least this far under their
  /// song's own loudness. The analysis has no vocal detector; a quiet outro and a quiet intro
  /// are where songs are usually bare. A heuristic, unmeasured on a listening set.
  static const double instrumentalDb = 3.0;
  static const int instrumentalWindowMs = 16000;

  /// Whether the overlap may start at [out]'s mix-out cue: the engine allows it, the song has
  /// one, and it leaves the music some room after it.
  static bool _leavesEarly(PlanRequest r, TrackAnalysis out, int contentEnd) =>
      r.mixEarly && out.mixOutMs > 0 && out.mixOutMs < contentEnd - smartMinFadeMs;

  /// The length actually used: [MixLength.long] only when the keys are within [longMaxKeyDistance]
  /// steps (or not known) and both sides are instrumental enough around the join (the outgoing song
  /// from [fromMs] to [contentEnd], the incoming from [cue]), else [MixLength.balanced]. The other lengths are used as chosen.
  static MixLength effectiveMixLength(
    MixLength wanted,
    TrackAnalysis out,
    TrackAnalysis inc, {
    required int fromMs,
    required int contentEnd,
    required int cue,
  }) {
    if (wanted != MixLength.long) return wanted;
    // Songs in distant keys are not held together for 64 beats.
    final keys = keyDistance(out, inc);
    if (keys != null && keys > longMaxKeyDistance) return MixLength.balanced;
    if (!out.hasLoudness || !inc.hasLoudness) return MixLength.balanced;
    final outTail = out.lufsBetween(fromMs, contentEnd);
    final inHead = inc.lufsBetween(cue, cue + instrumentalWindowMs);
    if (outTail <= LoudnessProfile.silent || inHead <= LoudnessProfile.silent) {
      return MixLength.balanced;
    }
    return outTail <= out.integratedLufs - instrumentalDb &&
            inHead <= inc.integratedLufs - instrumentalDb
        ? MixLength.long
        : MixLength.balanced;
  }

  /// The Mix length for this pair: the listener's choice, one step shorter when [keyClash] is set
  /// (a beat-matched blend) and the keys clash ([clashKeyDistance] steps or more apart on the
  /// Camelot wheel), and [MixLength.long] only where [effectiveMixLength] allows it. Never below
  /// [MixLength.quick].
  static MixLength chooseLength(
    MixLength wanted,
    TrackAnalysis out,
    TrackAnalysis inc, {
    required int fromMs,
    required int contentEnd,
    required int cue,
    bool keyClash = false,
  }) {
    var length = wanted;
    final keys = keyDistance(out, inc);
    if (keyClash && keys != null && keys >= clashKeyDistance) length = length.stepDown ?? length;
    return effectiveMixLength(length, out, inc, fromMs: fromMs, contentEnd: contentEnd, cue: cue);
  }

  /// The AutoMix overlap with no analysis at all, ms: the old seconds (Quick 5 s, Balanced 10 s;
  /// Long needs both songs measured as bare, so with nothing measured it is Balanced). A song that
  /// was not analysed has no content end to put a long mix against, so this stays short.
  static int unanalysedMixMs(MixLength? wanted) => wanted == MixLength.quick ? 5000 : 10000;

  // -- Placing an overlap ------------------------------------------------------------------

  /// An 8- or 4-bar phrase boundary is used only while it throws away at most this much of the
  /// outgoing song's end.
  static const int maxDiscardedMs = 12000;

  /// The overlap never skips more of the outgoing song's music (the part after it that is never
  /// heard) than this fraction of the song or [maxSkippedTailMs], whichever is less.
  static const double maxSkippedTailFraction = 0.35;
  static const int maxSkippedTailMs = 45000;

  /// The incoming song keeps at least this much of its own after the overlap.
  static const int incomingTailMs = 5000;

  /// Never start before this fraction of the outgoing song.
  static const double minStartFraction = 0.3;

  /// Where one overlap goes, or null when it does not fit (see [placeMix]).
  ///
  /// The overlap ENDS on the outgoing downbeat at or before its last audible ms ([contentEnd]) when
  /// the grid is trusted ([placeConfidence]), else at [contentEnd]; it lasts the Mix length's bars,
  /// and starts that much earlier, on the latest phrase boundary (8 bars, else 4, else a bar line)
  /// at or before, so both edges sit on the grid. A mix-out cue earlier than that start moves the
  /// start to the cue (never shortening the mix) when the outgoing song's unplayed rest stays inside
  /// min(35 %, 45 s). Never before 30 % of the song, never more than a third of the shorter song,
  /// and the incoming song keeps 5 s of its own after it.
  ///
  /// A length that does not fit (a rail, a short song, no room) steps down one (Long -> Balanced ->
  /// Quick) and, last, to today's adaptive length (up to 3 bars, 3-10 s).
  static MixPlacement? placeMix({
    required PlanRequest request,
    required TrackAnalysis out,
    required TrackAnalysis inc,
    required int contentEnd,
    required int cueMs,
    required MixLength length,
    required bool early,
    double rate = 1.0,
    bool requireSnap = false,
  }) {
    for (final spec in <_PlaceSpec>[
      for (MixLength? l = length; l != null; l = l.stepDown) _PlaceSpec.of(l),
      ..._PlaceSpec.adaptive,
    ]) {
      final p = _tryPlace(spec,
          request: request,
          out: out,
          inc: inc,
          contentEnd: contentEnd,
          cueMs: cueMs,
          early: early,
          rate: rate,
          requireSnap: requireSnap);
      if (p != null) return p;
    }
    return null;
  }

  static MixPlacement? _tryPlace(
    _PlaceSpec s, {
    required PlanRequest request,
    required TrackAnalysis out,
    required TrackAnalysis inc,
    required int contentEnd,
    required int cueMs,
    required bool early,
    required double rate,
    required bool requireSnap,
    bool noGrid = false,
  }) {
    final d = request.durationMs;
    final gridded = !noGrid && out.hasBeats && out.bpm > 0 && out.beatConfidence >= placeConfidence;
    final barMs = gridded ? 240000.0 / out.bpm : 0.0;

    // The overlap: whole bars of the outgoing grid inside the length's rails, else the middle of them.
    double overlap;
    if (gridded) {
      var bars = s.bars;
      var ms = bars * barMs;
      if (ms < s.minMs - 0.5) {
        bars = (s.minMs / barMs).ceil();
        ms = bars * barMs;
      }
      if (ms > s.maxMs + 0.5) return null; // this tempo makes the length too long: step down
      overlap = (ms * 10).round() / 10;
    } else {
      overlap = s.gridlessMs.toDouble();
    }
    if (overlap > _thirdOfShorter(request)) return null;
    final incLength = request.nextDurationMs > 0 ? request.nextDurationMs : inc.durationMs;
    if (incLength - (cueMs + overlap * rate) < incomingTailMs) return null;

    final latest = contentEnd - overlap.round();
    if (latest < d * minStartFraction) return null;
    var start = latest;
    var snapped = false;
    if (gridded && out.downbeatsMs.isNotEmpty) {
      final phrase = _phraseStart(out, latest.toDouble(), barMs);
      if (phrase != null) {
        start = phrase;
        snapped = true;
      }
    }
    if (requireSnap && !snapped) return null;

    // The mix-out cue, when it is earlier: the whole overlap over the outro, the outgoing song's
    // rest after it skipped.
    final skipCap = math.min(d * maxSkippedTailFraction, maxSkippedTailMs.toDouble());
    if (early) {
      final cueStart = snapped ? _barAtOrBefore(out, out.mixOutMs, barMs) : out.mixOutMs;
      if (cueStart != null &&
          cueStart < start &&
          cueStart >= d * minStartFraction &&
          cueStart + overlap.round() <= contentEnd &&
          contentEnd - (cueStart + overlap.round()) <= skipCap) {
        start = cueStart;
      }
    }
    if (start < d * minStartFraction) return null; // never mid-song
    if (contentEnd - (start + overlap.round()) > skipCap) return null;
    return MixPlacement(startMs: start, overlapMs: overlap, length: s.length, gridded: gridded);
  }

  /// A fade never swallows more than a third of the shorter of the two songs.
  static double _thirdOfShorter(PlanRequest q) {
    final shorter = q.nextDurationMs > 0 ? math.min(q.durationMs, q.nextDurationMs) : q.durationMs;
    return (shorter * maxFadeFraction).floorToDouble();
  }

  /// The latest outgoing bar line at or before [ms], when it is within a bar and a half of it
  /// (the mix-out cue is on a bar line already when the grid was trusted at analysis).
  static int? _barAtOrBefore(TrackAnalysis out, int ms, double barMs) {
    int? best;
    for (final d in out.downbeatsMs) {
      if (d > ms + 1) break;
      best = d;
    }
    return best != null && ms - best <= barMs * 1.5 ? best : null;
  }

  /// The latest outgoing bar line at or before [latestStart] that opens an 8-bar phrase,
  /// else a 4-bar one, else any bar line. Phrases are counted from the first bar of the
  /// music (the first bar line after the dead air). An 8- or 4-bar boundary is skipped
  /// when it would throw away more than [maxDiscardedMs] of the song's end; a plain bar
  /// line must be within 1.5 bars (the legacy rule).
  static int? _phraseStart(TrackAnalysis out, double latestStart, double barMs) {
    final db = out.downbeatsMs;
    var first = 0;
    while (first < db.length && db[first] < out.audibleStartMs) {
      first++;
    }
    for (final bars in const <int>[8, 4, 1]) {
      int? best;
      for (var i = first; i < db.length; i++) {
        if (db[i] > latestStart) break;
        if ((i - first) % bars == 0) best = db[i];
      }
      if (best == null) continue;
      final discarded = latestStart - best;
      final cap = bars == 1 ? barMs * 1.5 : maxDiscardedMs.toDouble();
      if (discarded <= cap) return best;
    }
    return null;
  }

  /// The bar-matched join of the legacy planner: both grids trusted, tempos within
  /// [maxTempoDeviation] after the octave fold, the incoming song entering on its first bar line.
  static _BeatGate? _beatGate(
    TrackAnalysis out,
    TrackAnalysis inc, {
    required int audibleStart,
    required bool matchTempo,
  }) {
    if (!out.hasBeats || !inc.hasBeats) return null;
    if (out.beatConfidence < minBeatConfidence ||
        inc.beatConfidence < minBeatConfidence) {
      return null;
    }
    if (out.downbeatsMs.isEmpty || inc.downbeatsMs.isEmpty) return null;

    final incAligned = alignTempoOctave(out.bpm, inc.bpm);
    final ratio = out.bpm / incAligned; // incoming speed that matches the outgoing
    if ((ratio - 1).abs() > maxTempoDeviation) return null;

    // The incoming song enters on ITS first bar line after the dead air.
    final barMs = 240000.0 / out.bpm;
    int? cue;
    for (final d in inc.downbeatsMs) {
      if (d >= audibleStart) {
        cue = d;
        break;
      }
    }
    if (cue == null || cue > maxSkippedLeadInMs + 4 * barMs) return null;

    // Without permission to stretch, bar alignment is only meaningful when the
    // tempos already agree to within a hair.
    final stretch = matchTempo ? ratio : 1.0;
    if (!matchTempo && (ratio - 1).abs() > 0.01) return null;

    return _BeatGate(cue: cue, rate: (stretch * 10000).round() / 10000);
  }
}

/// One overlap placed on the outgoing song's timeline.
class MixPlacement {
  const MixPlacement({
    required this.startMs,
    required this.overlapMs,
    required this.length,
    required this.gridded,
  });

  /// Position in the outgoing song at which the overlap starts.
  final int startMs;

  /// Its length, ms (whole bars of the outgoing grid when [gridded]).
  final double overlapMs;

  /// The Mix length that fitted, null for today's adaptive length (nothing longer fitted).
  final MixLength? length;

  /// Whether the overlap was counted in bars of a trusted grid (else in seconds).
  final bool gridded;

  /// Position in the outgoing song at which the overlap ends.
  int get endMs => startMs + overlapMs.round();

  @override
  String toString() => 'MixPlacement(${length?.name ?? 'adaptive'} $startMs..$endMs'
      '${gridded ? ' on the grid' : ''})';
}

/// What one length asks of a placement: bars of the grid (or seconds without one) inside rails.
class _PlaceSpec {
  const _PlaceSpec(this.length, this.bars, this.minMs, this.maxMs, this.gridlessMs);

  factory _PlaceSpec.of(MixLength l) => _PlaceSpec(l, l.bars, l.minMs, l.maxMs, l.gridlessMs);

  final MixLength? length;
  final int bars;
  final int minMs;
  final int maxMs;
  final int gridlessMs;

  /// Today's adaptive length, the last resort when not even Quick fits (a slow song whose 4 bars
  /// run past Quick's rail, or no room): the most whole bars of 3, 2 or 1 that fit 3-10 s (2 bars =
  /// 8 beats was today's length); 5 s without a grid.
  static const List<_PlaceSpec> adaptive = <_PlaceSpec>[
    _PlaceSpec(null, 3, 3000, 10000, 5000),
    _PlaceSpec(null, 2, 3000, 10000, 5000),
    _PlaceSpec(null, 1, 3000, 10000, 5000),
  ];
}

class _BeatGate {
  const _BeatGate({required this.cue, required this.rate});
  final int cue;
  final double rate;
}

// -- AutoMix v2 mix plans ---------------------------------------------------

/// Everything [MixPlanner] needs: the legacy [PlanRequest] (analysis of both songs,
/// the listener's settings) plus the ids and file the native mixer works with.
class MixPlanRequest {
  const MixPlanRequest({
    required this.request,
    required this.outId,
    required this.inId,
    this.inFile = '',
    this.continuous = false,
  });

  final PlanRequest request;
  final String outId;
  final String inId;

  /// The incoming song's file, for the native region decoder.
  final String inFile;

  /// True for a pair that is meant to run on without a seam although it is not an
  /// album pair: the outgoing ends loud (no tail) and the incoming starts loud. Decided
  /// by the caller from the song edges; the analysis does not carry it yet.
  final bool continuous;
}

/// Turns today's plan inputs into a [MixPlan] for the native renderer: types G (gapless),
/// S (phrase segue), B (beat-matched blend), F (filter blend) and X (smart crossfade). Pure and
/// deterministic, like
/// [TransitionPlanner], whose legacy [TransitionPlan] path it leaves untouched.
///
/// B, F and X follow docs/PLAN-automix-v4.md: the incoming song is cued so its voice or drop
/// lands as the outgoing one leaves ([MixLandmarks]), the exit is scored bar line by bar line, a
/// beat-matched pair shares one tempo curve, and EQ makes the room rather than the faders. Every
/// number below is a starting point, unmeasured on a listening set.
class MixPlanner {
  const MixPlanner._();

  /// Grid confidence needed to beat-match; a bar-snapped start needs only [alignConfidence].
  static const double beatConfidence = TransitionPlanner.minBeatConfidence;

  /// With a grid under this on either side the pair gets a plain mix: a short X from the end of the
  /// music to the first sound of the next song, nothing snapped to a bar line, no echo. From here to
  /// [beatConfidence] the filter blend is used only when music was measured on both sides.
  static const double alignConfidence = 0.3;
  static const int weakMaxMs = 8000;

  /// The most a pair asks for while either key is unknown.
  static const int unknownKeyMaxMs = 16000;

  /// How far over a length cap a whole number of bars may land.
  static const int capSlackMs = 500;

  // -- Tempo ----------------------------------------------------------------------

  /// Tb/Ta (after the octave fold) that one tempo curve can carry: each song moves half the gap.
  static const double minTempoRatio = 0.86;
  static const double maxTempoRatio = 1.16;

  /// With tempo matching off, only tempos this close are blended on the grid.
  static const double unmatchedTempoTolerance = 0.01;

  /// A tempo read off two bar lines is believed while it is this close to the song's bpm.
  static const double localTempoTolerance = 0.01;

  /// Each song's own tempo is held for this share of each end of the overlap: it is at its own
  /// speed while it is the one heard.
  static const double tempoHoldFraction = 0.2;

  /// Tempos closer than this need no rates: nobody hears it and no grid can measure it.
  static const double rateDeadband = 0.0005;

  /// The legacy engine has one constant rate: past this it plays the incoming song as recorded.
  static const double legacyMaxRateDeviation = 0.08;

  // -- The incoming cue -----------------------------------------------------------

  /// A voice or drop later than this is no landmark to cue on: too much intro before it.
  static const int anchorWindowMs = 60000;

  /// Bars without a voice before an onset counts: shorter gaps are just a breath.
  static const int anchorVocalLeadBars = 2;

  /// Bars compared on each side of an energy step, a phrase half.
  static const int anchorStepBars = 4;

  /// A rise this large between them is a drop, not a swell.
  static const double anchorStepDb = 4.0;

  /// Within this of the song's loudness it is "at full level".
  static const double anchorFullDb = 3.0;

  /// The most of the incoming intro a cue may skip, as a share and in ms.
  static const double maxIntroSkipFraction = 0.25;
  static const int maxIntroSkipMs = 30000;

  /// Entering a song that has no anchor ([MixLandmarks.entryMs]).
  static const int entryWindowMs = 2000;
  static const double entryQuietDb = 15.0;
  static const double entryRiseDb = 6.0;
  static const double entryBodyDb = 10.0;
  static const int entryBars = 4;
  static const int entryMaxMs = 8000;

  /// The cue, what the mix consumes of the incoming song and what plays on after it must fit the
  /// head fetch (kHeadMs, 65 s) with its slack.
  static const int headBudgetMs = 63000;

  // -- The outgoing exit ----------------------------------------------------------

  /// Leaving on a phrase is what makes a mix sound meant: 8 bars, then 4.
  static const double exitPhrase8 = 1.0;
  static const double exitPhrase4 = 0.5;

  /// The analyser's own outro cue.
  static const double exitOutro = 1.0;

  /// Music under the overlap, not near-silence (the "dead zone").
  static const double exitBody = 1.5;
  static const double exitBodyDb = 10.0;

  /// The song lets go here: a chorus ends, a section drops.
  static const double exitRelease = 0.8;
  static const double exitReleaseDb = 3.0;

  /// Per dB the outgoing song sinks, on average, before the incoming one takes over: nothing fills
  /// that hole. Read against the [exitLeadMs] before the overlap; the first [exitSagFreeDb] are free.
  static const double exitSag = 0.25;
  static const double exitSagFreeDb = 3.0;
  static const double exitSagMaxDb = 12.0;
  static const int exitLeadMs = 8000;

  /// Cutting a sung line short.
  static const double exitCut = 1.0;

  /// Per second of two voices at once, the middle of the overlap counted twice
  /// ([MixLandmarks.sharedVoice]).
  static const double exitClash = 0.2;

  /// Up to this much of two voices an overlap is clean, and a clean one is always preferred. Past
  /// it the clash is dealt with in the mix: no ride, no echo, and the mids change hands over
  /// [clashCrossMs] on the swap, [clashMidDb] down on the side that is not heard.
  static const double cleanVoiceS = 1.0;
  static const double clashCrossMs = 500;
  static const double clashMidDb = -12.0;

  /// Bars for a pair no 4-bar overlap suits, and their floor.
  static const int clashBars = 2;
  static const int clashFloorMs = 4000;

  /// Per [TransitionPlanner.maxSkippedTailMs] of music never heard.
  static const double exitSkip = 1.5;

  /// A tail this far under the song is over, whatever the file says.
  static const double deadTailDb = 20.0;

  // -- The natural length ---------------------------------------------------------

  static const List<int> naturalBars = <int>[4, 8, 12, 16];

  /// What a pair may ask for, and what bars may make of it.
  static const int naturalMinMs = 8000;
  static const int naturalMaxMs = 32000;
  static const int naturalFloorMs = 6000;
  static const int naturalCeilingMs = 40000;

  /// A pair that says nothing (no outro, no intro): a longer overlap would add nothing.
  static const int naturalDefaultMs = 8000;

  /// The most a pair with one boundary or none asks for. Longer takes both.
  static const int oneBoundaryMaxMs = 12000;
  static const double naturalClashFactor = 0.75;

  /// Cost of being off by an octave (half or double the natural length); a good exit can outbid it.
  static const double naturalFit = 1.2;

  // -- Curves (u = mix time / overlap) --------------------------------------------

  /// The outgoing song is at full level to here, the incoming one from here: EQ makes the room.
  static const double outHoldFraction = 0.5;
  static const double inFullFraction = 0.55;

  /// Points of each shaped gain ramp (with the holds, under 33 in all).
  static const int gainPoints = 24;

  /// A shelved low band: deep enough that two kicks are never heard as two.
  static const double lowCutDb = -30.0;

  /// The low bands change hands over the [bassCrossMs] before the swap, in [bassCrossSteps] steps of
  /// an equal-power crossfade (cos / sin, floored at the shelved depth), so the low end neither
  /// drops out nor doubles.
  static const double bassCrossMs = 80;
  static const int bassCrossSteps = 8;

  /// The outgoing mids ease back once the incoming ones arrive.
  static const double midOutCutDb = -5.0;
  static const double midOutFrom = 0.25;

  /// The incoming mids wait under the outgoing ones until the swap.
  static const double midInCutDb = -6.0;
  static const double midInFrom = 0.2;

  /// The new groove's hats come early.
  static const double highInCutDb = -4.0;
  static const double highInFullAt = 0.25;

  /// The outgoing top fades behind the new one after the swap.
  static const double highOutCutDb = -10.0;
  static const double highOutFrom = 0.5;
  static const double highOutTo = 0.85;

  /// The exit tail: one beat of the incoming song, a small send and feedback, four beats to die.
  static const double echoFeedback = 0.28;
  static const double echoSend = 0.18;
  static const int echoTailBeats = 4;

  /// Within this of its own level the outgoing song is still playing at its exit.
  static const double echoPlayingDb = 12.0;

  // Vocal ride: the outgoing voice carries on over the incoming groove.
  /// How much of the second half of the overlap each side sings, for the ride.
  static const double rideOutShare = 0.6;
  static const double rideInShare = 0.3;

  /// Both curves must cover this much of the window before a ride is believed.
  static const double rideCoverage = 0.8;

  /// Only in keys this close on the Camelot wheel.
  static const int rideMaxKeyDistance = 1;

  /// What is left of the outgoing song is mostly its voice: no bass, narrow, less top.
  static const double rideLowDb = -36.0;
  static const double rideWidth = 0.15;
  static const double rideHighDb = -6.0;

  /// It rides at full level to here, over incoming mids held this far under it.
  static const double rideHoldFraction = 0.8;
  static const double rideInMidDb = -4.0;

  // F filter blend: tempos that cannot lock. Both songs at their own tempo, the outgoing kick gone
  // before the incoming one arrives.
  static const int filterMaxBars = 8;
  static const double filterHpOutStartHz = 20;
  static const double filterHpOutMidHz = 400;
  static const double filterHpOutEndHz = 1200;
  static const double filterHpInStartHz = 800;
  static const double filterHpOpenHz = 20;
  static const double filterSwapFraction = 0.5;

  /// How long (share of the overlap) the outgoing high-pass takes to [filterHpOutMidHz] once the
  /// bass starts to change hands.
  static const double filterHpOutRamp = 0.18;

  /// A side "has music at the join" when the overlap's window is within this many dB of the song's
  /// own loudness (a faded-out or silent end is no music to filter).
  static const double filterMusicDb = 15.0;

  // Crossfade style: the low ends swap late in a plain fade.
  static const double crossfadeSwapFraction = 0.6;
  static const double crossfadeSwapDb = -12.0;
  static const int fallbackSwapWidthMs = 500;

  /// Loudness balancing: under this the ear hears no mismatch; the incoming song is
  /// boosted by at most [maxBoostDb] (a quiet intro builds on its own; [unchangedMaxBoostDb] for S
  /// and the Crossfade style, as before) and cut by at most
  /// [maxCutDb], then released to its own level over [levelReleaseMs].
  static const double levelDeadbandDb = 1.5;
  static const double maxBoostDb = 3.0;
  static const double unchangedMaxBoostDb = 6.0;
  static const double maxCutDb = 12.0;
  static const int levelReleaseMs = 8000;

  /// The incoming song is not cut to follow a dying tail: never further than this under the
  /// [exitLeadMs] before the overlap.
  static const double levelFollowDb = 3.0;

  /// Points per gain curve of S and the Crossfade style (linear segments of equal power).
  static const int gainSegments = 32;

  // S phrase segue: a hard ending, or a short song, is not faded for seconds: the incoming song
  // lands on its downbeat as the outgoing one's last beat sounds.
  static const int segueShortSongMs = 45000;
  static const int segueMinMs = 250;
  static const int segueDefaultMs = 500;
  static const int segueMaxMs = 1000;
  static const double segueSwapDb = -12.0;

  /// The plan for this pair, or null when the pair is not mixed at all (a song under
  /// [TransitionPlanner.minTrackMs]).
  static MixPlan? plan(MixPlanRequest r) {
    final q = r.request;
    if (q.durationMs < TransitionPlanner.minTrackMs) return null;
    if ((q.albumSequential && !q.crossfadeAlbums) || r.continuous) {
      return _gapless(r);
    }
    if (q.style == TransitionStyle.automix) {
      // The strategy, most specific first: a segue for a hard ending or a short song, the beat
      // match, the filter blend for a pair that cannot be beat-matched, then the smart crossfade.
      return _segue(r) ?? _beat(r) ?? _filter(r) ?? _smartCrossfade(r) ?? _plainCrossfade(r);
    }
    return _plainCrossfade(r);
  }

  /// The legacy engine's plan for what [mix] placed: the same start, end, cue and tempo, so the
  /// two engines can never put one pair in different places (the native path hands pairs to the
  /// legacy engine, and an overlap that starts somewhere else would be late by the difference).
  /// [legacy] only lends what [mix] does not carry: whether an X had analysis behind it (smart)
  /// or was the listener's plain fade, and the reason.
  static TransitionPlan fromMix(MixPlan mix, TransitionPlan legacy) {
    final kind = mix.type == MixType.beat
        ? PlanKind.beatmatched
        : (legacy.kind == PlanKind.crossfade ? PlanKind.crossfade : PlanKind.smart);
    final rate = mix.inRate.isEmpty ? 1.0 : mix.inRate.points.first.value;
    return TransitionPlan(
      kind: kind,
      reason: legacy.reason,
      startAtMs: mix.takeoverMs,
      endAtMs: mix.outEndMs ?? mix.takeoverMs + mix.mixMs,
      cueMs: mix.cueMs,
      incomingRate: (rate - 1).abs() > legacyMaxRateDeviation ? 1.0 : rate,
    );
  }

  /// Whether [mix] rides the outgoing voice over the incoming song (only that narrows it).
  static bool isVocalRide(MixPlan mix) => mix.outWidth.isNotEmpty;

  /// Why this pair is not beat-matched, for the decision log: the first check [_beat] failed, as
  /// a short code with its numbers (`no_analysis out`, `low_conf 0.42/0.61`, `tempo_ratio 1.31`,
  /// the ratio being incoming over outgoing tempo).
  /// Empty when the pair is beat-matched, or when this style never tries.
  static String beatRefusal(MixPlanRequest r) {
    final q = r.request;
    if (q.style != TransitionStyle.automix) return '';
    if (q.durationMs < TransitionPlanner.minTrackMs) return '';
    if ((q.albumSequential && !q.crossfadeAlbums) || r.continuous) return '';
    final why = <String>[];
    if (_segue(r) != null) return 'segue';
    return _beat(r, why) == null && why.isNotEmpty ? why.first : '';
  }

  static MixPlan? _no(List<String>? why, String reason) {
    why?.add(reason);
    return null;
  }

  static String _analysisGap(TrackAnalysis? out, TrackAnalysis? inc) {
    if (out == null && inc == null) return 'no_analysis both';
    if (out == null) return 'no_analysis out';
    if (inc == null) return 'no_analysis in';
    if (!out.isUsable || !inc.isUsable) return 'unusable_analysis';
    return 'stale_analysis';
  }

  // -- G: the record plays on ------------------------------------------------

  static MixPlan _gapless(MixPlanRequest r) => MixPlan(
        id: _id(r),
        type: MixType.gapless,
        outId: r.outId,
        inId: r.inId,
        inFile: r.inFile,
        takeoverMs: r.request.durationMs,
        cueMs: 0,
      );

  // -- B: beat-matched blend -------------------------------------------------

  static MixPlan? _beat(MixPlanRequest r, [List<String>? why]) {
    final q = r.request;
    final out = q.outgoing;
    final inc = q.incoming;
    if (!_analysed(q, out, inc)) return _no(why, _analysisGap(out, inc));
    if (!out!.hasBeats || !inc!.hasBeats) return _no(why, out.hasBeats ? 'no_beats in' : 'no_beats out');
    if (out.beatConfidence < beatConfidence || inc.beatConfidence < beatConfidence) {
      return _no(why, 'low_conf ${out.beatConfidence.toStringAsFixed(2)}/${inc.beatConfidence.toStringAsFixed(2)}');
    }
    if (out.downbeatsMs.isEmpty || inc.downbeatsMs.isEmpty) return _no(why, 'no_downbeats');

    final ratio = TransitionPlanner.alignTempoOctave(out.bpm, inc.bpm) / out.bpm;
    if (ratio < minTempoRatio || ratio > maxTempoRatio) return _no(why, 'tempo_ratio ${ratio.toStringAsFixed(2)}');
    // Without permission to stretch, only tempos that already agree are blended on the grid.
    if (!q.matchTempo && (ratio - 1).abs() > unmatchedTempoTolerance) {
      return _no(why, 'tempo_match_off ${ratio.toStringAsFixed(2)}');
    }

    final contentEnd = _contentEnd(q, out);
    if (contentEnd == null) return _no(why, 'no_content_end');
    final end = _musicEnd(q, out, contentEnd);

    // The incoming song enters on its first bar line after the dead air, or later (its anchor).
    final audible = math.max(0, math.min(inc.audibleStartMs, TransitionPlanner.maxSkippedLeadInMs));
    final incBarMs = 4 * 60000.0 / inc.bpm;
    int? cue;
    for (final d in inc.downbeatsMs) {
      if (d >= audible) {
        cue = d;
        break;
      }
    }
    if (cue == null || cue > TransitionPlanner.maxSkippedLeadInMs + 4 * incBarMs) {
      return _no(why, 'no_cue');
    }

    return _mix(r, MixType.beat, length: _pinned(q, out, inc, end, cue, keyClash: true), contentEnd: end, floorCue: cue) ?? _no(why, 'no_phrase');
  }

  static bool _leavesEarly(PlanRequest q, TrackAnalysis out, int contentEnd) =>
      q.mixEarly && out.mixOutMs > 0 && out.mixOutMs < contentEnd - TransitionPlanner.smartMinFadeMs;

  // -- How far the analysis is believed -------------------------------------------

  static bool _weak(TrackAnalysis out, TrackAnalysis inc) =>
      out.beatConfidence < alignConfidence || inc.beatConfidence < alignConfidence;

  /// The incoming song's anchor, or null for a weak pair (it sits on a bar line of the grid).
  static int? _anchor(TrackAnalysis out, TrackAnalysis inc) => _weak(out, inc) ? null : MixLandmarks.anchorMs(inc);

  // -- How long the songs overlap -------------------------------------------------

  /// A pinned [PlanRequest.mixLength] for this pair, or null: the pair decides.
  static MixLength? _pinned(PlanRequest q, TrackAnalysis out, TrackAnalysis inc, int end, int cue,
      {bool keyClash = false}) {
    final wanted = q.mixLength;
    if (wanted == null) return null;
    return TransitionPlanner.chooseLength(wanted, out, inc,
        fromMs: _leavesEarly(q, out, end) ? out.mixOutMs : end - TransitionPlanner.instrumentalWindowMs,
        contentEnd: end,
        cue: cue,
        keyClash: keyClash);
  }

  /// The length this pair asks for, ms: the room the two songs leave each other. The outgoing one's
  /// outro ([outroMs], from its mix-out cue to the end of its music) and the incoming one's intro
  /// ([introMs], from its cue to its first voice or drop) are where a mix can live without either
  /// being talked over; the shorter one decides. With only one of them known it asks for no more
  /// than [oneBoundaryMaxMs]; with neither, [naturalDefaultMs]. Keys that clash are held together
  /// for less.
  static double naturalMs({int? outroMs, int? introMs, bool keyClash = false}) {
    final room = <int>[if (outroMs != null) outroMs, if (introMs != null) introMs];
    final ms = room.isEmpty ? naturalDefaultMs : room.reduce(math.min);
    final most = room.length == 2 ? naturalMaxMs : oneBoundaryMaxMs;
    return ms.clamp(naturalMinMs, most) * (keyClash ? naturalClashFactor : 1.0);
  }

  /// The best of 4, 8, 12 and 16 bars for this pair: how good the bar lines are to leave on, less
  /// how far the length is from [naturalMs]. An overlap free of two voices comes before one that is
  /// not; when none of those is, [clashBars] bars are tried too and the best of at most [weakMaxMs]
  /// is taken.
  static MixPlan? _natural(
    MixPlanRequest r,
    MixType type, {
    required int contentEnd,
    required int floorCue,
    bool Function(MixPlan plan)? accept,
  }) {
    final q = r.request;
    final out = q.outgoing!;
    final inc = q.incoming!;
    final anchor = _anchor(out, inc);
    final early = _leavesEarly(q, out, contentEnd);
    final keys = TransitionPlanner.keyDistance(out, inc);
    final outroMs = early ? contentEnd - out.mixOutMs : null;
    final introMs = anchor != null && anchor > floorCue ? anchor - floorCue : null;
    // Past 12 s only as far as both boundaries reach.
    var cap = outroMs != null && introMs != null
        ? math.min(outroMs, introMs).clamp(oneBoundaryMaxMs, naturalMaxMs)
        : oneBoundaryMaxMs;
    if (keys == null) cap = math.min(cap, unknownKeyMaxMs);
    if (out.beatConfidence < beatConfidence || inc.beatConfidence < beatConfidence) cap = math.min(cap, weakMaxMs);
    final want = math.min(
        cap.toDouble(),
        naturalMs(
          outroMs: outroMs,
          introMs: introMs,
          keyClash: keys != null && keys >= TransitionPlanner.clashKeyDistance,
        ));
    final found = <({MixPlan plan, bool clean, bool short, double score})>[];
    // False when there is nothing more to try (no grid: every number of bars is the same).
    bool consider(int bars, int floorMs) {
      final spec = _PlaceSpec(null, bars, floorMs, cap + capSlackMs, want.round());
      final o = _place(r, type, spec, contentEnd: contentEnd, floorCue: floorCue, anchor: anchor);
      if (o == null) return true;
      final plan = _compose(r, type, o);
      if (!_headFits(o, plan) || (accept != null && !accept(plan))) return true;
      final end = o.startMs + o.aMs.round();
      var score = -naturalFit * (math.log(o.aMs / want) / math.ln2).abs();
      if (o.bars > 0) {
        score += MixLandmarks.exitScore(out, inc,
            startMs: o.startMs,
            endMs: end,
            contentEnd: contentEnd,
            phrase: out.downbeatsMs.indexOf(o.startMs) - MixLandmarks.firstBar(out),
            barMs: 240000.0 / out.bpm,
            cueMs: o.cueMs,
            bMs: o.bMs,
            early: early);
      }
      final voices = MixLandmarks.sharedVoice(out, inc, startMs: o.startMs, endMs: end, cueMs: o.cueMs, bMs: o.bMs).$1;
      found.add((plan: plan, clean: voices <= cleanVoiceS, short: o.aMs <= weakMaxMs + capSlackMs, score: score));
      return o.bars > 0;
    }

    for (final bars in naturalBars) {
      if (!consider(bars, naturalFloorMs)) break;
    }
    if (!found.any((c) => c.clean)) consider(clashBars, clashFloorMs);
    var pool = found.where((c) => c.clean).toList();
    if (pool.isEmpty) pool = found.where((c) => c.short).toList();
    if (pool.isEmpty) pool = found;
    MixPlan? best;
    var bestScore = double.negativeInfinity;
    for (final c in pool) {
      if (c.score > bestScore) {
        best = c.plan;
        bestScore = c.score;
      }
    }
    return best;
  }

  /// The head fetch: the cue, the mix's share of the incoming song, and what plays on after.
  static bool _headFits(_Overlap o, MixPlan plan) =>
      o.cueMs + o.bMs + plan.mixEndMs - plan.outGain.endMs <= headBudgetMs;

  // -- Placing a B, F or X overlap ----------------------------------------------

  /// The plan for [length] of overlap (null: the pair's own, [_natural]; shorter ones when it does
  /// not fit, as [TransitionPlanner.placeMix]), or null when none fits. A natural length [accept]
  /// refuses is passed over for the next best one.
  static MixPlan? _mix(
    MixPlanRequest r,
    MixType type, {
    required MixLength? length,
    required int contentEnd,
    required int floorCue,
    bool Function(MixPlan plan)? accept,
  }) {
    if (length == null) {
      final plan = _natural(r, type, contentEnd: contentEnd, floorCue: floorCue, accept: accept);
      if (plan != null) return plan;
    }
    final out = r.request.outgoing!;
    final inc = r.request.incoming!;
    final anchor = _anchor(out, inc);

    (MixPlan, _Overlap, MixLength?)? from(MixLength? start) {
      for (final spec in <_PlaceSpec>[
        for (MixLength? l = start; l != null; l = l.stepDown) _PlaceSpec.of(l),
        ..._PlaceSpec.adaptive,
      ]) {
        final o = _place(r, type, spec, contentEnd: contentEnd, floorCue: floorCue, anchor: anchor);
        if (o == null) continue;
        final plan = _compose(r, type, o);
        if (!_headFits(o, plan)) continue;
        return (plan, o, spec.length);
      }
      return null;
    }

    final first = from(length);
    if (first == null) return null;
    final (plan, o, got) = first;
    // Two voices over each other smear: one length shorter (F holds its high-pass instead).
    final down = got?.stepDown;
    if (type != MixType.filter &&
        down != null &&
        out.vocalDense(o.startMs, o.startMs + o.aMs.round()) &&
        inc.vocalDense(o.cueMs, o.cueMs + o.bMs.round())) {
      return from(down)?.$1 ?? plan;
    }
    return plan;
  }

  /// Where an overlap of [spec] goes: the incoming cue first (it needs only the length), then the
  /// best bar line to leave on. A beat-matched overlap has both edges on the outgoing grid; F and X
  /// without one fall back to today's placement.
  static _Overlap? _place(
    MixPlanRequest r,
    MixType type,
    _PlaceSpec spec, {
    required int contentEnd,
    required int floorCue,
    required int? anchor,
  }) {
    final q = r.request;
    final out = q.outgoing!;
    final inc = q.incoming!;
    final locked = type == MixType.beat;
    final early = _leavesEarly(q, out, contentEnd);
    final incMs = q.nextDurationMs > 0 ? q.nextDurationMs : inc.durationMs;
    // How many counted beats one of the incoming song's beats is (2 for a half-time song).
    final fold = locked ? TransitionPlanner.alignTempoOctave(out.bpm, inc.bpm) / inc.bpm : 1.0;
    final incBeat = inc.bpm > 0 ? 60000.0 / inc.bpm / fold : 0.0;
    bool fits(int cue, double bMs) => cue + bMs + TransitionPlanner.incomingTailMs <= incMs;

    final weak = _weak(out, inc);
    final gridded = !weak &&
        out.hasBeats &&
        out.bpm > 0 &&
        out.beatConfidence >= TransitionPlanner.placeConfidence &&
        out.downbeatsMs.isNotEmpty;
    if (gridded) {
      final barMs = 240000.0 / out.bpm;
      var bars = spec.bars;
      if (bars * barMs < spec.minMs - 0.5) bars = (spec.minMs / barMs).ceil();
      if (type == MixType.filter) bars = math.min(bars, filterMaxBars);
      // A half-time incoming song has a bar line every [fold] of these: end on one of them.
      if (fold > 1) bars = (bars / fold).ceil() * fold.round();
      final ms = bars * barMs;
      if (ms > spec.maxMs + 0.5 || ms > TransitionPlanner._thirdOfShorter(q)) return null;
      final beats = 4 * bars;
      final bNominal = locked && q.matchTempo ? beats * incBeat : ms;
      final cue = _cueFor(inc, incMs, anchor, floorCue, bNominal, weak: weak);
      if (cue == null || !fits(cue, bNominal)) return null;
      final exit = _bestExit(q, out, inc, bars: bars, contentEnd: contentEnd, cueMs: cue, bMs: bNominal, early: early);
      if (exit != null) {
        final (start, end) = exit;
        var beatA = (end - start) / beats;
        var beatB = incBeat;
        if (locked) {
          // The local tempo of each grid, so the bar lines of both meet at both edges.
          beatA = _localBeat(beatA, 60000.0 / out.bpm);
          final k = inc.downbeatsMs.indexOf(cue);
          final incBars = bars / fold;
          if (k >= 0 && incBars == incBars.roundToDouble() && k + incBars.round() < inc.downbeatsMs.length) {
            beatB = _localBeat((inc.downbeatsMs[k + incBars.round()] - cue) / beats, incBeat);
          }
        }
        final o = _Overlap(
          startMs: start,
          aMs: beats * beatA,
          cueMs: cue,
          bars: bars,
          beatA: beatA,
          beatB: beatB,
          barBeats: 4 * math.max(1, fold.round()),
          stretch: locked && q.matchTempo && (beatA / beatB - 1).abs() >= rateDeadband,
        );
        return fits(o.cueMs, o.bMs) ? o : null;
      }
    }
    if (locked) return null; // never beat-matched without a bar line to leave on

    final p = TransitionPlanner._tryPlace(spec,
        request: q,
        out: out,
        inc: inc,
        contentEnd: contentEnd,
        cueMs: floorCue,
        early: early,
        rate: 1.0,
        requireSnap: false,
        noGrid: weak);
    if (p == null) return null;
    final cue = _cueFor(inc, incMs, anchor, floorCue, p.overlapMs, weak: weak);
    if (cue == null || !fits(cue, p.overlapMs)) return null;
    return _Overlap(
      startMs: p.startMs,
      aMs: p.overlapMs,
      cueMs: cue,
      beatA: out.hasBeats && out.bpm > 0 ? 60000.0 / out.bpm : 0,
      beatB: incBeat,
    );
  }

  /// The incoming cue for an overlap that consumes [bMs] of the song: one overlap before the
  /// [anchor], so its voice or drop lands as the outgoing song leaves; without an anchor [floor],
  /// or past an opening of next to nothing ([MixLandmarks.entryMs], not for a [weak] pair); [floor]
  /// too when the anchor would skip too much of the intro. An anchor closer than one overlap
  /// keeps the floor while it falls in the overlap's second half; else null (a shorter length).
  static int? _cueFor(TrackAnalysis inc, int incMs, int? anchor, int floor, double bMs, {required bool weak}) {
    if (anchor == null) return weak ? floor : MixLandmarks.entryMs(inc, incMs, floor);
    if (anchor <= floor) return floor;
    if (anchor - floor < bMs) return anchor - floor >= bMs / 2 ? floor : null;
    final target = anchor - bMs;
    var cue = floor;
    for (final d in inc.downbeatsMs) {
      if (d >= floor && (d - target).abs() < (cue - target).abs()) cue = d;
    }
    return cue - floor > math.min(incMs * maxIntroSkipFraction, maxIntroSkipMs.toDouble()) ? floor : cue;
  }

  /// The best (start, end) of [bars] bars of the outgoing grid (one free of two voices before one
  /// that is not, then [MixLandmarks.exitScore]; the later one on a tie), ending within min(35 %, 45 s) of its music's end (12 s when it may not leave
  /// early) and never starting before 30 % of the song. Null when no bar line qualifies.
  static (int, int)? _bestExit(
    PlanRequest q,
    TrackAnalysis out,
    TrackAnalysis inc, {
    required int bars,
    required int contentEnd,
    required int cueMs,
    required double bMs,
    required bool early,
  }) {
    final db = out.downbeatsMs;
    final first = MixLandmarks.firstBar(out);
    final barMs = 240000.0 / out.bpm;
    final reach = q.mixEarly
        ? math.min(q.durationMs * TransitionPlanner.maxSkippedTailFraction,
            TransitionPlanner.maxSkippedTailMs.toDouble())
        : TransitionPlanner.maxDiscardedMs.toDouble();
    (int, int)? best;
    var bestScore = double.negativeInfinity;
    var bestClean = false;
    for (var i = first + bars; i < db.length && db[i] <= contentEnd; i++) {
      final start = db[i - bars], end = db[i];
      if (contentEnd - end > reach || start < q.durationMs * TransitionPlanner.minStartFraction) continue;
      // A dropped or doubled bar line inside the span: these are not [bars] bars.
      if ((end - start - bars * barMs).abs() > barMs / 2) continue;
      final score = MixLandmarks.exitScore(out, inc,
          startMs: start,
          endMs: end,
          contentEnd: contentEnd,
          phrase: i - bars - first,
          barMs: barMs,
          cueMs: cueMs,
          bMs: bMs,
          early: early);
      final clean = MixLandmarks.sharedVoice(out, inc, startMs: start, endMs: end, cueMs: cueMs, bMs: bMs).$1 <=
          cleanVoiceS;
      if ((clean && !bestClean) || (clean == bestClean && score >= bestScore - 1e-9)) {
        best = (start, end);
        bestScore = score;
        bestClean = clean;
      }
    }
    return best;
  }

  static double _localBeat(double local, double nominal) =>
      (local / nominal - 1).abs() > localTempoTolerance ? nominal : local;

  static bool _vocalRide(PlanRequest q, _Overlap o) {
    final out = q.outgoing!;
    final inc = q.incoming!;
    final keys = TransitionPlanner.keyDistance(out, inc);
    if (keys == null || keys > rideMaxKeyDistance) return false;
    final a = o.aMs.round(), b = o.bMs.round();
    return MixLandmarks.vocalCovered(out, o.startMs + a ~/ 2, o.startMs + a) >= rideCoverage &&
        MixLandmarks.vocalCovered(inc, o.cueMs + b ~/ 2, o.cueMs + b) >= rideCoverage &&
        MixLandmarks.vocalShare(out, o.startMs + a ~/ 2, o.startMs + a) >= rideOutShare &&
        MixLandmarks.vocalShare(inc, o.cueMs + b ~/ 2, o.cueMs + b) < rideInShare;
  }

  /// Whether an echo may follow [o]: the outgoing song was measured playing to its exit, the
  /// incoming tempo (the delay is one of its beats) is trusted, and neither the outgoing song's last
  /// two beats nor the incoming one's first two after the exit have a voice. A second no curve
  /// covers is unknown, so no echo.
  static bool _echoFits(TrackAnalysis out, TrackAnalysis inc, _Overlap o) {
    if (_weak(out, inc) || !inc.hasBeats || inc.beatConfidence < beatConfidence) return false;
    final beatA = o.beatA > 0 ? o.beatA : fallbackSwapWidthMs.toDouble();
    final beatB = o.beatB > 0 ? o.beatB : fallbackSwapWidthMs.toDouble();
    final end = o.startMs + o.aMs.round(), after = o.cueMs + o.bMs.round();
    return MixLandmarks.stillPlaying(out, end - (8 * beatA).round(), end) &&
        MixLandmarks.silentOfVoice(out, end - (2 * beatA).round(), end) &&
        MixLandmarks.silentOfVoice(inc, after, after + (2 * beatB).round());
  }

  // -- The curves of B, F and X --------------------------------------------------

  static double _smooth(double x) {
    final t = x.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  static MixEnvelope _env(List<(double, double)> points) =>
      MixEnvelope(<MixPoint>[for (final (t, v) in points) MixPoint(_round1(t), v)]);

  /// The envelopes of one overlap. Mix time runs 0..d; with a tempo curve both songs follow
  /// T(t): the outgoing tempo, then a linear glide, then the incoming one, so d is the overlap's
  /// beats at the mean tempo.
  static MixPlan _compose(MixPlanRequest r, MixType type, _Overlap o) {
    final q = r.request;
    final out = q.outgoing;
    final inc = q.incoming;
    final analysed = _analysed(q, out, inc);
    final filter = type == MixType.filter;
    final d = _round1(o.stretch ? 2 * o.aMs * o.beatB / (o.beatA + o.beatB) : o.aMs);
    final clash = analysed &&
        MixLandmarks.sharedVoice(out!, inc!,
                    startMs: o.startMs, endMs: o.startMs + o.aMs.round(), cueMs: o.cueMs, bMs: o.bMs)
                .$1 >
            cleanVoiceS;

    final t1 = tempoHoldFraction * d, t2 = d - t1;
    // Beats of the shared grid after [t] ms: the integral of the tempo curve (tempo = 1 / beat).
    double beatsAt(double t) {
      final ta = 1 / o.beatA, tb = 1 / o.beatB;
      if (t <= t1) return ta * t;
      final g = math.min(t, t2) - t1;
      return ta * (t1 + g) + (tb - ta) * g * g / (2 * (t2 - t1)) + (t > t2 ? tb * (t - t2) : 0);
    }

    double usedA(double t) => o.stretch ? o.beatA * beatsAt(t) : t;
    double usedB(double t) => o.stretch ? o.beatB * beatsAt(t) : t;

    // The mix time of counted beat [n]: both songs' bar lines are every fourth of them.
    double atBeat(int n) {
      if (!o.stretch) return n * o.beatA;
      var lo = 0.0, hi = d;
      for (var i = 0; i < 50; i++) {
        final mid = (lo + hi) / 2;
        if (beatsAt(mid) < n) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      return (lo + hi) / 2;
    }

    // The swap: the bar line nearest the middle (the later of two), else the middle.
    var swap = filterSwapFraction * d;
    var beat = o.beatA > 0 ? o.beatA : fallbackSwapWidthMs.toDouble();
    final n = o.barBeats * ((4 * o.bars ~/ o.barBeats + 1) ~/ 2);
    if (!filter && n > 0 && n < 4 * o.bars) {
      swap = atBeat(n);
      beat = swap - atBeat(n - 1);
    }
    swap = _round1(swap);
    final ramp = _round1(math.min(beat, 0.25 * d));

    final levelDb = _levelDb(q,
        heardToMs: o.startMs,
        outFromMs: o.startMs + usedA(0.25 * d).round(),
        outToMs: o.startMs + usedA(0.75 * d).round(),
        inFromMs: o.cueMs + usedB(0.25 * d).round(),
        inToMs: o.cueMs + usedB(0.75 * d).round(),
        maxBoost: maxBoostDb);

    final ride = !clash && type == MixType.beat && _vocalRide(q, o);
    final hold = ride ? rideHoldFraction : outHoldFraction;
    final outGain = <(double, double)>[
      (0, 1),
      (hold * d, 1),
      for (var j = 1; j <= gainPoints; j++)
        (
          j == gainPoints ? d : (hold + (1 - hold) * j / gainPoints) * d,
          _round(math.cos(math.pi / 2 * _smooth(j / gainPoints)), 100000),
        ),
    ];
    final inGain = <MixPoint>[
      for (var j = 0; j <= gainPoints; j++)
        MixPoint(_round1(inFullFraction * d * j / gainPoints),
            _round(math.sin(math.pi / 2 * _smooth(j / gainPoints)), 100000)),
      MixPoint(d, 1),
      // The static level on the incoming song is released back to unity after the overlap.
      if (levelDb != 0)
        MixPoint(d + levelReleaseMs, _round(math.pow(10, -levelDb / 20).toDouble(), 100000), MixCurve.exp),
    ];

    // The exit tail: A's last beats ring on in an echo, only where it can do no harm ([_echoFits]).
    var echoMs = 0.0;
    var outEcho = MixEnvelope.empty;
    final endMs = o.startMs + o.aMs.round();
    if (analysed && !clash && _echoFits(out!, inc!, o)) {
      var e = o.beatB > 0 ? o.beatB : fallbackSwapWidthMs.toDouble();
      while (e > MixPlan.maxEchoMs || 2 * e >= d) {
        e /= 2;
      }
      while (e < MixPlan.minEchoMs) {
        e *= 2;
      }
      echoMs = _round1(e);
      outEcho = _env([(0, 0), (d - 2 * e, 0), (d - 0.5 * e, echoSend), (d, 0), (d + echoTailBeats * e, 0)]);
    }

    var outHpHz = MixEnvelope.empty, inHpHz = MixEnvelope.empty;
    var outMid = MixEnvelope.empty, inMid = MixEnvelope.empty, inHigh = MixEnvelope.empty;
    var outWidth = MixEnvelope.empty;
    MixEnvelope outHigh;
    // The bass crossfade ends on the swap: the new kick lands there on a full low end.
    final cross = _round1(swap - bassCrossMs);
    List<(double, double)> bass(double Function(double angle) side, double floorDb) => [
          for (var j = 0; j <= bassCrossSteps; j++)
            (
              j == bassCrossSteps ? swap : cross + bassCrossMs * j / bassCrossSteps,
              _round(math.max(floorDb, 20 * math.log(math.max(1e-6, side(math.pi / 2 * j / bassCrossSteps))) / math.ln10), 1000),
            ),
        ];
    if (filter) {
      // The incoming high-pass is open when the low ends start to change hands, and only then does
      // the outgoing one start to take the bass away.
      outHpHz = MixEnvelope(<MixPoint>[
        const MixPoint(0, filterHpOutStartHz),
        MixPoint(cross, filterHpOutStartHz),
        MixPoint(_round1(cross + filterHpOutRamp * d), filterHpOutMidHz, MixCurve.exp),
        MixPoint(d, filterHpOutEndHz, MixCurve.exp),
      ]);
      inHpHz = MixEnvelope(<MixPoint>[
        const MixPoint(0, filterHpInStartHz),
        MixPoint(cross, filterHpOpenHz, MixCurve.exp),
      ]);
      // The renderer holds the loudness of the sum only for a plan with a mid or high band.
      outHigh = _env([(0, 0), (d, 0)]);
    } else {
      outMid = _env([(0, 0), (midOutFrom * d, 0), (swap, midOutCutDb), if (ride) (swap + 2 * beat, 0)]);
      inMid = _env([
        (0, midInCutDb),
        (midInFrom * d, midInCutDb),
        if (!ride) (swap, 0),
        if (ride) ...[(swap, rideInMidDb), (rideHoldFraction * d, rideInMidDb), (d, 0)],
      ]);
      inHigh = _env([(0, highInCutDb), (highInFullAt * d, 0)]);
      outHigh = ride
          ? _env([(0, 0), (swap - ramp, 0), (swap, rideHighDb)])
          : _env([(0, 0), (highOutFrom * d, 0), (highOutTo * d, highOutCutDb)]);
      if (ride) outWidth = _env([(0, 1), (swap, 1), (swap + 2 * beat, rideWidth)]);
    }

    // Two voices that could not be kept apart: only one of them has its mids at a time.
    if (clash) {
      final half = math.min(clashCrossMs, math.min(swap, d - swap)) / 2;
      outMid = _env([(0, 0), (swap - half, 0), (swap + half, clashMidDb)]);
      inMid = _env([(0, clashMidDb), (swap - half, clashMidDb), (swap + half, 0)]);
    }

    // T/Ta ends at Tb/Ta; T/Tb starts at Ta/Tb.
    final outEndRate = o.stretch ? _round(o.beatA / o.beatB, 1000000) : 1.0;
    final inStartRate = o.stretch ? _round(o.beatB / o.beatA, 1000000) : 1.0;
    return MixPlan(
      id: _id(r),
      type: type,
      outId: r.outId,
      inId: r.inId,
      inFile: r.inFile,
      takeoverMs: o.startMs,
      outEndMs: endMs,
      cueMs: o.cueMs,
      levelDb: levelDb,
      handoffMs: swap.round(),
      outGain: _env(outGain),
      inGain: MixEnvelope(List<MixPoint>.unmodifiable(inGain)),
      // One band of bass at a time, but for the short crossfade that ends on the swap's bar line.
      outLowDb: _env([(0, 0), ...bass(math.cos, ride ? rideLowDb : lowCutDb)]),
      inLowDb: _env([(0, lowCutDb), ...bass(math.sin, lowCutDb)]),
      outMidDb: outMid,
      inMidDb: inMid,
      outHighDb: outHigh,
      inHighDb: inHigh,
      outHpHz: outHpHz,
      inHpHz: inHpHz,
      outRate: o.stretch ? _env([(0, 1), (t1, 1), (t2, outEndRate), (d, outEndRate)]) : MixEnvelope.empty,
      inRate: o.stretch ? _env([(0, inStartRate), (t1, inStartRate), (t2, 1), (d, 1)]) : MixEnvelope.empty,
      outEcho: outEcho,
      echoMs: echoMs,
      echoFeedback: echoMs > 0 ? echoFeedback : MixPlan.defaultEchoFeedback,
      outWidth: outWidth,
    );
  }

  // -- S: phrase segue ---------------------------------------------------------

  /// S: the outgoing song stops dead (a hard ending), or one of the songs is short (under
  /// [segueShortSongMs]): no long fade. The incoming song starts on its first downbeat as the
  /// outgoing one's last beat sounds, and the two overlap for at most a second, equal power.
  /// Silences are trimmed on both sides (the outgoing music ends at its content end, the
  /// incoming one starts at its first sound or bar line).
  static MixPlan? _segue(MixPlanRequest r) {
    final q = r.request;
    final out = q.outgoing;
    final inc = q.incoming;
    if (!_analysed(q, out, inc)) return null;
    final shortOut = q.durationMs < segueShortSongMs;
    final shortIn = (q.nextDurationMs > 0 ? q.nextDurationMs : inc!.durationMs) < segueShortSongMs;
    if (!out!.hardEnd && !shortOut && !shortIn) return null;
    final contentEnd = _contentEnd(q, out);
    if (contentEnd == null) return null;

    // The overlap runs from the outgoing song's last beat to the end of its music (the incoming
    // downbeat lands on that beat); without a grid it is half a second.
    var overlap = segueDefaultMs;
    if (out.hasBeats && out.beatConfidence >= alignConfidence) {
      int? last;
      for (final b in out.beatsMs) {
        if (b > contentEnd) break;
        last = b;
      }
      if (last != null) overlap = math.max(segueMinMs, math.min(segueMaxMs, contentEnd - last));
    }
    overlap = math.min(overlap, _shorterThird(q));
    final start = contentEnd - overlap;

    final (enter, haveMixIn) = _enterCue(inc!);
    final cue = _snapCue(inc, enter, haveMixIn);
    return _build(
      r,
      type: MixType.segue,
      takeoverMs: start,
      overlapMs: overlap.toDouble(),
      cueMs: cue,
      swapAtMs: _round1(0.5 * overlap),
      swapWidthMs: _round1(0.25 * overlap),
      swapDb: segueSwapDb,
    );
  }

  // -- F: filter blend -----------------------------------------------------------

  /// F, for a pair that cannot be beat-matched (tempos too far apart, a grid that is not trusted,
  /// no grid at all) while both songs have music at the join: both play at their own tempo, at most
  /// [filterMaxBars] bars, the outgoing one thinning out under a rising high-pass into its echo as
  /// the incoming one opens up, so two unsynced kicks are never heard together.
  static MixPlan? _filter(MixPlanRequest r) {
    final q = r.request;
    final out = q.outgoing;
    final inc = q.incoming;
    if (!_analysed(q, out, inc)) return null;
    if (_weak(out!, inc!)) return null;
    // A grid not good enough to beat-match may be wrong about the tempo too: the sweeps need music
    // that was measured, not assumed.
    final unsure = out.beatConfidence < beatConfidence || inc.beatConfidence < beatConfidence;
    if (unsure && !(out.hasLoudness && inc.hasLoudness)) return null;
    final contentEnd = _contentEnd(q, out);
    if (contentEnd == null) return null;
    final end = _musicEnd(q, out, contentEnd);
    final (enter, haveMixIn) = _enterCue(inc);

    var length = _pinned(q, out, inc, end, enter);
    if (length == MixLength.long) length = MixLength.balanced;
    bool alive(MixPlan p) =>
        _hasMusic(out, p.takeoverMs, p.outEndMs!) &&
        _hasMusic(inc, p.cueMs, p.cueMs + p.outEndMs! - p.takeoverMs);
    final plan = _mix(r, MixType.filter,
        length: length, contentEnd: end, floorCue: _snapCue(inc, enter, haveMixIn), accept: alive);
    // Null: never mid-song, never without room.
    return plan != null && alive(plan) ? plan : null;
  }

  /// Whether [a] is playing music (not a faded or silent stretch) in [fromMs, toMs): its level
  /// there is within [filterMusicDb] of its own. Unmeasured loudness counts as music.
  static bool _hasMusic(TrackAnalysis a, int fromMs, int toMs) {
    if (!a.hasLoudness) return true;
    final level = a.lufsBetween(fromMs, toMs);
    return level > LoudnessProfile.silent && level >= a.integratedLufs - filterMusicDb;
  }

  // -- X: smart crossfade ------------------------------------------------------

  /// X with analysis: the fade is the listener's Mix length (bars of the outgoing grid when it
  /// is trusted, else seconds; never the crossfade slider), leaves on a bar line when the grid is
  /// at all trusted, and the incoming song enters on a bar line too.
  static MixPlan? _smartCrossfade(MixPlanRequest r) {
    final q = r.request;
    final out = q.outgoing;
    final inc = q.incoming;
    if (!_analysed(q, out, inc)) return null;
    final contentEnd = _contentEnd(q, out!);
    if (contentEnd == null) return null;
    final end = _musicEnd(q, out, contentEnd);

    // The enter point: the incoming song's mix-in cue when the analysis has one.
    final (enter, haveMixIn) = _enterCue(inc!);
    final weak = _weak(out, inc);

    return _mix(r, MixType.crossfade,
        length: _pinned(q, out, inc, end, enter),
        contentEnd: end,
        floorCue: weak ? enter : _snapCue(inc, enter, haveMixIn));
  }

  /// Where the incoming song enters: its mix-in cue when it has a usable one, else its first
  /// sound (never more than [TransitionPlanner.maxSkippedLeadInMs] of dead air skipped).
  static (int, bool) _enterCue(TrackAnalysis inc) {
    final cue = math.max(0, math.min(inc.audibleStartMs, TransitionPlanner.maxSkippedLeadInMs));
    final haveMixIn = inc.mixInMs > 0 && inc.mixInMs <= TransitionPlanner.maxSkippedLeadInMs;
    return (haveMixIn ? inc.mixInMs : cue, haveMixIn);
  }

  /// [cue] moved forward to the incoming song's first bar line after it, when that is close (a
  /// mix-in cue is on a bar line already).
  static int _snapCue(TrackAnalysis inc, int cue, bool haveMixIn) {
    if (!haveMixIn && inc.hasBeats && inc.beatConfidence >= alignConfidence && inc.downbeatsMs.isNotEmpty) {
      final barMs = 4 * 60000.0 / inc.bpm;
      for (final d in inc.downbeatsMs) {
        if (d >= cue) return d - cue <= barMs * 1.5 ? d : cue;
      }
    }
    return cue;
  }

  /// X with no evidence: for AutoMix the Mix length in seconds (never the crossfade slider) with
  /// the same curves as any X, for Crossfade the listener's length in a plain fade; ending 250 ms
  /// before the file does.
  static MixPlan _plainCrossfade(MixPlanRequest r) {
    final q = r.request;
    final automix = q.style == TransitionStyle.automix;
    final wanted = automix ? TransitionPlanner.unanalysedMixMs(q.mixLength) : q.crossfadeMs;
    final fade = TransitionPlanner._boundedFade(wanted, q.durationMs);
    final end = q.durationMs - TransitionPlanner.tailGuardMs;
    if (automix) {
      return _compose(r, MixType.crossfade, _Overlap(startMs: end - fade, aMs: fade.toDouble(), cueMs: 0));
    }
    return _build(
      r,
      type: MixType.crossfade,
      takeoverMs: end - fade,
      overlapMs: fade.toDouble(),
      cueMs: 0,
      swapAtMs: _round1(crossfadeSwapFraction * fade),
      swapWidthMs: fallbackSwapWidthMs.toDouble(),
      swapDb: crossfadeSwapDb,
    );
  }

  // -- shared ---------------------------------------------------------------------

  static String _id(MixPlanRequest r) => '${r.outId}->${r.inId}';

  /// Both analyses exist, are current, and describe these songs.
  static bool _analysed(PlanRequest q, TrackAnalysis? out, TrackAnalysis? inc) {
    if (out == null || inc == null) return false;
    if (!out.isUsable || !inc.isUsable) return false;
    if (!out.matchesDuration(q.durationMs)) return false;
    if (q.nextDurationMs > 0 && !inc.matchesDuration(q.nextDurationMs)) return false;
    return true;
  }

  /// Where the outgoing song stops being music; null when its analysis is not believed.
  static int? _contentEnd(PlanRequest q, TrackAnalysis out) {
    var end = q.durationMs - TransitionPlanner.tailGuardMs;
    if (out.contentEndMs > 0) {
      if (out.contentEndMs < q.durationMs * TransitionPlanner.minTrustedContentFraction) {
        return null;
      }
      end = math.min(end, out.contentEndMs);
    }
    return end;
  }

  /// [contentEnd] without a near-silent tail ([MixLandmarks.musicEndMs]), unless that leaves too
  /// little of the song to believe. Not for a mix that may not leave early (a missed one re-placed
  /// at the end): the playhead may already be in that tail, and late over silence beats no mix.
  static int _musicEnd(PlanRequest q, TrackAnalysis out, int contentEnd) {
    final end = q.mixEarly ? MixLandmarks.musicEndMs(out, contentEnd) : contentEnd;
    return end < q.durationMs * TransitionPlanner.minTrustedContentFraction ? contentEnd : end;
  }

  /// A fade never swallows more than a third of the shorter of the two songs.
  static int _shorterThird(PlanRequest q) {
    final shorter = q.nextDurationMs > 0 ? math.min(q.durationMs, q.nextDurationMs) : q.durationMs;
    return (shorter * TransitionPlanner.maxFadeFraction).floor();
  }

  /// The incoming song's level against the outgoing one's over the middle half of the overlap (each
  /// song's own stretch of it), as the gain the incoming needs (dB), or 0 inside the dead band or
  /// unmeasured.
  static double _levelDb(
    PlanRequest q, {
    required int outFromMs,
    required int outToMs,
    required int inFromMs,
    required int inToMs,
    required double maxBoost,
    int? heardToMs,
  }) {
    final out = q.outgoing;
    final inc = q.incoming;
    if (out == null || inc == null || !out.hasLoudness || !inc.hasLoudness) return 0;
    var outLevel = out.lufsBetween(outFromMs, outToMs);
    final inLevel = inc.lufsBetween(inFromMs, inToMs);
    if (outLevel <= LoudnessProfile.silent || inLevel <= LoudnessProfile.silent) {
      return 0;
    }
    if (heardToMs != null && outLevel < inLevel) {
      final heard = out.lufsBetween(math.max(0, heardToMs - exitLeadMs), heardToMs) - levelFollowDb;
      outLevel = math.min(inLevel, math.max(outLevel, heard));
    }
    final delta = outLevel - inLevel;
    if (delta.abs() < levelDeadbandDb) return 0;
    return _round(delta.clamp(-maxCutDb, maxBoost).toDouble(), 10);
  }

  /// S and the Crossfade style: plain equal-power gains over [overlapMs], the bass swap and the
  /// level release, as one plan.
  static MixPlan _build(
    MixPlanRequest r, {
    required MixType type,
    required int takeoverMs,
    required double overlapMs,
    required int cueMs,
    required double swapAtMs,
    required double swapWidthMs,
    required double swapDb,
  }) {
    final q = r.request;
    final o = overlapMs.round();
    final levelDb = _levelDb(q,
        outFromMs: takeoverMs + o ~/ 4,
        outToMs: takeoverMs + o * 3 ~/ 4,
        inFromMs: cueMs + o ~/ 4,
        inToMs: cueMs + o * 3 ~/ 4,
        maxBoost: unchangedMaxBoostDb);

    final outGain = <MixPoint>[];
    final inGain = <MixPoint>[];
    for (var i = 0; i <= gainSegments; i++) {
      final u = i / gainSegments;
      final t = i == gainSegments ? overlapMs : _round1(u * overlapMs);
      final angle = u * math.pi / 2;
      outGain.add(MixPoint(t, _round(math.cos(angle), 100000)));
      inGain.add(MixPoint(t, _round(math.sin(angle), 100000)));
    }
    if (levelDb != 0) {
      // The static level on the incoming song is released back to unity after the overlap.
      final end = overlapMs + levelReleaseMs;
      inGain.add(MixPoint(end, _round(math.pow(10, -levelDb / 20).toDouble(), 100000), MixCurve.exp));
    }

    final swapEnd = _round1(swapAtMs + swapWidthMs);
    return MixPlan(
      id: _id(r),
      type: type,
      outId: r.outId,
      inId: r.inId,
      inFile: r.inFile,
      takeoverMs: takeoverMs,
      outEndMs: takeoverMs + o,
      cueMs: cueMs,
      levelDb: levelDb,
      handoffMs: (overlapMs / 2).round(),
      outGain: MixEnvelope(List<MixPoint>.unmodifiable(outGain)),
      inGain: MixEnvelope(List<MixPoint>.unmodifiable(inGain)),
      outLowDb: MixEnvelope(<MixPoint>[
        const MixPoint(0, 0),
        MixPoint(swapAtMs, 0),
        MixPoint(swapEnd, swapDb),
      ]),
      inLowDb: MixEnvelope(<MixPoint>[
        MixPoint(0, swapDb),
        MixPoint(swapAtMs, swapDb),
        MixPoint(swapEnd, 0),
      ]),
    );
  }

  static double _round1(double v) => (v * 10).round() / 10;
  static double _round(double v, int scale) => (v * scale).round() / scale;
}

/// One overlap of a B, F or X mix, before its curves.
class _Overlap {
  const _Overlap({
    required this.startMs,
    required this.aMs,
    required this.cueMs,
    this.bars = 0,
    this.barBeats = 4,
    this.beatA = 0,
    this.beatB = 0,
    this.stretch = false,
  });

  /// Where it starts in the outgoing song, and how much of that song it covers.
  final int startMs;
  final double aMs;

  /// Where the incoming song is cued.
  final int cueMs;

  /// Bars of the outgoing grid, 0 when it is not counted in bars.
  final int bars;

  /// Beats from one bar line the two songs share to the next (8 against a half-time song).
  final int barBeats;

  /// One beat of each song, ms (the incoming one's as counted against the outgoing grid), 0 when
  /// unknown.
  final double beatA;
  final double beatB;

  /// Whether both songs follow the shared tempo curve.
  final bool stretch;

  /// How much of the incoming song it covers: as many beats as of the outgoing one, or (both at
  /// their own speed) as many ms.
  double get bMs => stretch ? aMs / beatA * beatB : aMs;
}
