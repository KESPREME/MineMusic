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
    this.mixLength = MixLength.balanced,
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

  /// AutoMix: how long the overlap lasts (see [MixLength]).
  final MixLength mixLength;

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
      final length = chooseLength(r.mixLength, out, inc,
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
  static int unanalysedMixMs(MixLength wanted) => wanted == MixLength.quick ? 5000 : 10000;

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
  /// Quick) and, last, to today's adaptive length (up to 3 bars, 3-10 s). [clash] is asked about the
  /// placement found: when it says both songs sing through it, the length steps down one more (once).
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
    bool Function(int startMs, double overlapMs)? clash,
  }) {
    MixPlacement? from(MixLength start) {
      for (MixLength? l = start; l != null; l = l.stepDown) {
        final p = _tryPlace(_PlaceSpec.of(l),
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
      for (final spec in _PlaceSpec.adaptive) {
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

    final first = from(length);
    final down = first?.length?.stepDown;
    if (first != null && clash != null && down != null && clash(first.startMs, first.overlapMs)) {
      return from(down) ?? first;
    }
    return first;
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
  }) {
    final d = request.durationMs;
    final gridded = out.hasBeats && out.bpm > 0 && out.beatConfidence >= placeConfidence;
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
/// Numbers are docs/PLAN-automix-v2.md section 2; the ones taken from BitChord (bass swap
/// position, glide step) are starting points to be re-fitted on a listening set.
class MixPlanner {
  const MixPlanner._();

  /// Grid confidence needed to beat-match; a bar-snapped start needs only [alignConfidence].
  static const double beatConfidence = TransitionPlanner.minBeatConfidence;
  static const double alignConfidence = 0.3;

  /// Incoming speed that still counts as one tempo (+-8 % after the octave fold; beyond it vocals
  /// smear, docs/PLAN-automix-v2.md R6): slowing smears less than speeding up. A pair further
  /// apart is filter-blended ([_filter]) instead.
  static const double minRate = 0.926;
  static const double maxRate = 1.08;

  /// The overlap's bars come from the listener's [MixLength] (8 bars = 32 beats by default; see
  /// [TransitionPlanner.placeMix]). A pair that is stretched by more than
  /// [shortOverlapRateDeviation] is mixed one length shorter.
  static const double shortOverlapRateDeviation = 0.07;

  /// The bass swap sits on the bar line nearest this fraction of the overlap (0.5-0.6: the
  /// incoming song has the groove from about the middle on).
  static const double beatSwapFraction = 0.55;
  static const double beatSwapDb = -18.0;
  static const double crossfadeSwapFraction = 0.6;
  static const double crossfadeSwapDb = -12.0;
  static const int fallbackSwapWidthMs = 500;

  /// The incoming song's speed is held for the whole overlap and then returns to 1.0 at most this
  /// much per beat (0.75 %). Where the overrun limit forces it earlier, it starts no sooner than
  /// the outgoing song is this far down.
  static const double glideStepPerBeat = 0.0075;
  static const double glideAfterOutgoingDb = -10.0;

  /// The glide may run past the end of the overlap by this much (the renderer plays the
  /// extra frames); a pair that needs longer is not beat-matched.
  static const int maxGlideOverrunMs = 8000;

  /// Loudness balancing: under this the ear hears no mismatch; the incoming song is
  /// boosted by at most [maxBoostDb] (peaks under the limiter) and cut by at most
  /// [maxCutDb], then released to its own level over [levelReleaseMs].
  static const double levelDeadbandDb = 1.5;
  static const double maxBoostDb = 6.0;
  static const double maxCutDb = 12.0;
  static const int levelReleaseMs = 8000;

  /// Points per gain curve (linear segments of the shaped equal-power curve, see [gainShape]).
  static const int gainSegments = 32;

  // F filter blend: both songs at their own tempo, the outgoing one darkening while the incoming
  // one opens up. The length is the Mix length, placed like B's (bars of the outgoing grid when it
  // is trusted from 0.2, else the middle of the rails); the sweeps stretch over all of it.
  static const double filterLpStartHz = 7000;
  static const double filterLpMidHz = 4800; // slow start: still open at 35 % of the sweep
  static const double filterLpMidFraction = 0.35;
  static const double filterLpEndHz = 300;
  static const double filterHpStartHz = 1200;
  static const double filterHpEndHz = 20; // open
  static const double filterHpOpenFraction = 0.6;
  static const double filterHpHoldHz = 700;
  static const double filterHoldMaxFraction = 0.8;
  static const double filterSwapFraction = 0.5;
  static const double filterSwapDb = -30.0;

  /// A side "has music at the join" when the overlap's window is within this many dB of the song's
  /// own loudness (a faded-out or silent end is no music to filter).
  static const double filterMusicDb = 15.0;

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
    return TransitionPlan(
      kind: kind,
      reason: legacy.reason,
      startAtMs: mix.takeoverMs,
      endAtMs: mix.outEndMs ?? mix.takeoverMs + mix.mixMs,
      cueMs: mix.cueMs,
      incomingRate: mix.inRate.isEmpty ? 1.0 : mix.inRate.points.first.value,
    );
  }

  /// Why this pair is not beat-matched, for the decision log: the first check [_beat] failed, as
  /// a short code with its numbers (`no_analysis out`, `low_conf 0.42/0.61`, `tempo_ratio 1.31`).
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

    final rate = out.bpm / TransitionPlanner.alignTempoOctave(out.bpm, inc.bpm);
    if (rate < minRate || rate > maxRate) return _no(why, 'tempo_ratio ${rate.toStringAsFixed(2)}');
    // Without permission to stretch, only tempos that already agree are blended on the grid.
    if (!q.matchTempo && (rate - 1).abs() > 0.01) return _no(why, 'tempo_match_off ${rate.toStringAsFixed(2)}');
    final stretch = (rate - 1).abs() < 0.0005 ? 1.0 : _round(rate, 10000);

    final contentEnd = _contentEnd(q, out);
    if (contentEnd == null) return _no(why, 'no_content_end');

    // The incoming song enters on its first bar line after the dead air.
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

    // The outgoing song is left at its mix-out cue when it has one and the engine can still use
    // it. The length is the listener's Mix length (Long only where both sides are bare and the
    // keys are near), one step shorter for clashing keys and for a pair stretched by more than 7 %.
    final early = _leavesEarly(q, out, contentEnd);
    var length = TransitionPlanner.chooseLength(q.mixLength, out, inc,
        fromMs: early ? out.mixOutMs : contentEnd - TransitionPlanner.instrumentalWindowMs,
        contentEnd: contentEnd,
        cue: cue,
        keyClash: true);
    if ((stretch - 1).abs() > shortOverlapRateDeviation) length = length.stepDown ?? length;

    // Two voices over each other smear: when both songs sing through the overlap the length steps
    // down once more (a heuristic on the analyser's vocal curve, unmeasured on real music).
    final enter = cue;
    final placed = TransitionPlanner.placeMix(
      request: q,
      out: out,
      inc: inc,
      contentEnd: contentEnd,
      cueMs: enter,
      length: length,
      early: early,
      rate: stretch,
      requireSnap: true,
      clash: (start, overlapMs) => _vocalClash(out, start, overlapMs, inc, enter, stretch),
    );
    if (placed == null) return _no(why, 'no_phrase');
    final start = placed.startMs;
    final overlap = placed.overlapMs;
    final beatMs = 60000.0 / out.bpm;
    final barMs = beatMs * 4;

    // Tempo: B starts at `stretch`, holds it for the whole overlap and glides back to 1.0 after
    // it (at most 0.75 %/beat). A glide that would run more than 8 s past the overlap starts
    // earlier, but never before the outgoing song is 10 dB down; if even that overruns, no B.
    var inRate = MixEnvelope.empty;
    var rateEnd = 0.0;
    if (stretch != 1.0) {
      final glideMs = (1 - stretch).abs() / glideStepPerBeat * beatMs;
      var glideStart = overlap;
      if (glideMs > maxGlideOverrunMs) {
        glideStart = overlap + maxGlideOverrunMs - glideMs;
        if (glideStart < _tenDbDownMs(overlap)) return _no(why, 'glide_overrun');
      }
      glideStart = _round1(glideStart);
      final glideEnd = _round1(glideStart + glideMs);
      inRate = MixEnvelope(<MixPoint>[
        MixPoint(0, stretch),
        MixPoint(glideStart, stretch),
        MixPoint(glideEnd, 1.0),
      ]);
      rateEnd = glideEnd;
    }

    var swap = (beatSwapFraction * overlap / barMs).round() * barMs;
    if (swap < barMs) swap = barMs;
    while (swap + beatMs > overlap && swap > barMs) {
      swap -= barMs;
    }
    swap = _round1(swap);

    return _build(
      r,
      type: MixType.beat,
      takeoverMs: start,
      overlapMs: overlap,
      cueMs: cue,
      swapAtMs: swap,
      swapWidthMs: _round1(beatMs),
      swapDb: beatSwapDb,
      inRate: inRate,
      rateEnd: rateEnd,
      rateForLevel: stretch,
      shaped: true,
    );
  }

  static bool _leavesEarly(PlanRequest q, TrackAnalysis out, int contentEnd) =>
      q.mixEarly && out.mixOutMs > 0 && out.mixOutMs < contentEnd - TransitionPlanner.smartMinFadeMs;

  // -- The gain curve -----------------------------------------------------------

  /// Where on the quarter circle the gains are at fraction [u] of the overlap, 0..1. Equal power
  /// bends it (u - sin(2 pi u) / 2 pi): the outgoing song stays near full for the first 40 %
  /// (0.89 at 0.4), the incoming one arrives quietly under it and the two meet at 0.5, where the
  /// UI hands over. out^2 + in^2 is 1 at every u, as with a plain sin/cos.
  static double gainShape(double u) => u - math.sin(2 * math.pi * u) / (2 * math.pi);

  /// The fraction of the overlap at which [gainShape] reaches [s] (it is increasing).
  static double _gainShapeInverse(double s) {
    var lo = 0.0, hi = 1.0;
    for (var i = 0; i < 60; i++) {
      final mid = (lo + hi) / 2;
      if (gainShape(mid) < s) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return (lo + hi) / 2;
  }

  /// The mix time at which the outgoing gain of a shaped overlap is [glideAfterOutgoingDb] down.
  static double _tenDbDownMs(double overlapMs) {
    final s = math.acos(math.pow(10, glideAfterOutgoingDb / 20)) / (math.pi / 2);
    return _gainShapeInverse(s) * overlapMs;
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
  /// no grid at all) while both songs have music at the join: both play at their own tempo, the
  /// outgoing one's low-pass closes (7 kHz -> 300 Hz) as the incoming one's high-pass opens
  /// (1.2 kHz -> off), and the low end changes hands at the middle.
  static MixPlan? _filter(MixPlanRequest r) {
    final q = r.request;
    final out = q.outgoing;
    final inc = q.incoming;
    if (!_analysed(q, out, inc)) return null;
    final contentEnd = _contentEnd(q, out!);
    if (contentEnd == null) return null;
    final (enter, haveMixIn) = _enterCue(inc!);
    final cue = _snapCue(inc, enter, haveMixIn);

    // The Mix length, placed like B's: bars of the outgoing grid when it is trusted from 0.2,
    // else the middle of the rails; the sweeps below stretch over all of it.
    final early = _leavesEarly(q, out, contentEnd);
    final length = TransitionPlanner.chooseLength(q.mixLength, out, inc,
        fromMs: early ? out.mixOutMs : contentEnd - TransitionPlanner.instrumentalWindowMs,
        contentEnd: contentEnd,
        cue: enter);
    final placed = TransitionPlanner.placeMix(
        request: q, out: out, inc: inc, contentEnd: contentEnd, cueMs: cue, length: length, early: early);
    if (placed == null) return null; // never mid-song, never without room
    final start = placed.startMs;
    final fade = placed.overlapMs.round();
    if (!_hasMusic(out, start, start + fade) || !_hasMusic(inc, cue, cue + fade)) return null;

    // Both songs sing through the overlap: the incoming song's high-pass holds at 700 Hz until
    // the outgoing voice is done, so two voices never share the midrange.
    var hold = 0.0;
    if (out.vocalDense(start, start + fade) && inc.vocalDense(cue, cue + fade)) {
      final last = out.lastVocalMs(start, start + fade);
      if (last != null) hold = math.min((last - start).toDouble(), filterHoldMaxFraction * fade);
    }

    final f = placed.overlapMs;
    final hpOpen = hold > 0
        ? math.min(f, math.max(hold + 0.2 * f, filterHpOpenFraction * f))
        : filterHpOpenFraction * f;
    final tempoKnown = out.hasBeats && out.bpm > 0;
    return _build(
      r,
      type: MixType.filter,
      takeoverMs: start,
      overlapMs: f,
      cueMs: cue,
      swapAtMs: _round1(filterSwapFraction * f),
      swapWidthMs: math.min(tempoKnown ? _round1(60000.0 / out.bpm) : fallbackSwapWidthMs.toDouble(), _round1(0.25 * f)),
      swapDb: filterSwapDb,
      shaped: true,
      outLpHz: MixEnvelope(<MixPoint>[
        const MixPoint(0, filterLpStartHz),
        MixPoint(_round1(filterLpMidFraction * f), filterLpMidHz, MixCurve.exp),
        MixPoint(f, filterLpEndHz, MixCurve.exp),
      ]),
      inHpHz: MixEnvelope(hold > 0
          ? <MixPoint>[
              const MixPoint(0, filterHpHoldHz),
              MixPoint(_round1(hold), filterHpHoldHz),
              MixPoint(_round1(hpOpen), filterHpEndHz, MixCurve.exp),
            ]
          : <MixPoint>[
              const MixPoint(0, filterHpStartHz),
              MixPoint(_round1(hpOpen), filterHpEndHz, MixCurve.exp),
            ]),
    );
  }

  /// Whether [a] is playing music (not a faded or silent stretch) in [fromMs, toMs): its level
  /// there is within [filterMusicDb] of its own. Unmeasured loudness counts as music.
  static bool _hasMusic(TrackAnalysis a, int fromMs, int toMs) {
    if (!a.hasLoudness) return true;
    final level = a.lufsBetween(fromMs, toMs);
    return level > LoudnessProfile.silent && level >= a.integratedLufs - filterMusicDb;
  }

  // -- X: smart crossfade ------------------------------------------------------

  /// X with analysis: the fade is the listener's Mix length (beats of the outgoing grid when it
  /// is trusted, else seconds; never the crossfade slider), starts on a bar line when the grid is
  /// at all trusted, and the incoming song enters on a bar line too.
  static MixPlan? _smartCrossfade(MixPlanRequest r) {
    final q = r.request;
    final out = q.outgoing;
    final inc = q.incoming;
    if (!_analysed(q, out, inc)) return null;
    final contentEnd = _contentEnd(q, out!);
    if (contentEnd == null) return null;

    // The enter point: the incoming song's mix-in cue when the analysis has one.
    final (enter, haveMixIn) = _enterCue(inc!);

    // With a mix-out cue the fade starts there and lasts the chosen length; without one it
    // ends at the music's end, as it always did.
    final early = _leavesEarly(q, out, contentEnd);
    final length = TransitionPlanner.chooseLength(q.mixLength, out, inc,
        fromMs: early ? out.mixOutMs : contentEnd - TransitionPlanner.instrumentalWindowMs,
        contentEnd: contentEnd,
        cue: enter);
    final cue = _snapCue(inc, enter, haveMixIn);

    // Both songs sing through the overlap: one length shorter.
    final placed = TransitionPlanner.placeMix(
      request: q,
      out: out,
      inc: inc,
      contentEnd: contentEnd,
      cueMs: cue,
      length: length,
      early: early,
      clash: (start, overlapMs) => _vocalClash(out, start, overlapMs, inc, cue, 1.0),
    );
    if (placed == null) return null; // never mid-song, never without room

    final fade = placed.overlapMs;
    final tempoKnown = out.hasBeats && out.bpm > 0;
    return _build(
      r,
      type: MixType.crossfade,
      takeoverMs: placed.startMs,
      overlapMs: fade,
      cueMs: cue,
      swapAtMs: _round1(crossfadeSwapFraction * fade),
      swapWidthMs: tempoKnown ? _round1(60000.0 / out.bpm) : fallbackSwapWidthMs.toDouble(),
      swapDb: crossfadeSwapDb,
      shaped: true,
    );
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

  /// Both songs are vocal-dense through the overlap ([start], [overlapMs] long on the outgoing
  /// song; the incoming song from [cue], read at [rate]).
  static bool _vocalClash(TrackAnalysis out, int start, double overlapMs, TrackAnalysis inc, int cue, double rate) =>
      out.vocalDense(start, start + overlapMs.round()) &&
      inc.vocalDense(cue, cue + (overlapMs * rate).round());

  /// X with no evidence: for AutoMix the Mix length in seconds (never the crossfade slider), for
  /// Crossfade the listener's length; ending 250 ms before the file does.
  static MixPlan _plainCrossfade(MixPlanRequest r) {
    final q = r.request;
    final wanted =
        q.style == TransitionStyle.automix ? TransitionPlanner.unanalysedMixMs(q.mixLength) : q.crossfadeMs;
    final fade = TransitionPlanner._boundedFade(wanted, q.durationMs);
    final end = q.durationMs - TransitionPlanner.tailGuardMs;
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

  /// A fade never swallows more than a third of the shorter of the two songs.
  static int _shorterThird(PlanRequest q) {
    final shorter = q.nextDurationMs > 0 ? math.min(q.durationMs, q.nextDurationMs) : q.durationMs;
    return (shorter * TransitionPlanner.maxFadeFraction).floor();
  }

  /// The incoming song's level against the outgoing one's over the middle half of the
  /// overlap, as the gain the incoming needs (dB), or 0 inside the dead band or unmeasured.
  static double _levelDb(
    PlanRequest q,
    int startMs,
    double overlapMs,
    int cueMs,
    double rate,
  ) {
    final out = q.outgoing;
    final inc = q.incoming;
    if (out == null || inc == null || !out.hasLoudness || !inc.hasLoudness) return 0;
    final o = overlapMs.round();
    final outLevel = out.lufsBetween(startMs + o ~/ 4, startMs + o * 3 ~/ 4);
    final span = (o * rate).round();
    final inLevel = inc.lufsBetween(cueMs + span ~/ 4, cueMs + span * 3 ~/ 4);
    if (outLevel <= LoudnessProfile.silent || inLevel <= LoudnessProfile.silent) {
      return 0;
    }
    final delta = outLevel - inLevel;
    if (delta.abs() < levelDeadbandDb) return 0;
    return _round(delta.clamp(-maxCutDb, maxBoostDb).toDouble(), 10);
  }

  /// Equal-power gains over [overlapMs] (bent by [gainShape] when [shaped], the AutoMix overlaps), the
  /// bass swap, the level release and the tempo glide, as one plan.
  static MixPlan _build(
    MixPlanRequest r, {
    required MixType type,
    required int takeoverMs,
    required double overlapMs,
    required int cueMs,
    required double swapAtMs,
    required double swapWidthMs,
    required double swapDb,
    MixEnvelope inRate = MixEnvelope.empty,
    MixEnvelope outLpHz = MixEnvelope.empty,
    MixEnvelope inHpHz = MixEnvelope.empty,
    double rateEnd = 0,
    double rateForLevel = 1.0,
    bool shaped = false,
  }) {
    final q = r.request;
    final levelDb = _levelDb(q, takeoverMs, overlapMs, cueMs, rateForLevel);

    final outGain = <MixPoint>[];
    final inGain = <MixPoint>[];
    for (var i = 0; i <= gainSegments; i++) {
      final u = i / gainSegments;
      final t = i == gainSegments ? overlapMs : _round1(u * overlapMs);
      final angle = (shaped ? gainShape(u) : u) * math.pi / 2;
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
      outEndMs: takeoverMs + overlapMs.round(),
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
      inRate: inRate,
      outLpHz: outLpHz,
      inHpHz: inHpHz,
    );
  }

  static double _round1(double v) => (v * 10).round() / 10;
  static double _round(double v, int scale) => (v * scale).round() / scale;
}
