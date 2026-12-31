// lib/services/transition/audio_analyzer.dart
//
// What AutoMix measures about a song, from its audio.
//
// Pure Dart over a mono PCM signal, so it runs in an isolate, is portable to any
// platform that can decode, and is tested with signals built in the test (a click
// track at a known tempo has a known answer; a recording does not).
//
// WHAT IS MEASURED
//
//   * a level envelope (RMS, 50 ms hops) -> where the music starts, where it
//     ends, and whether it ends in a decay (an outro) or a hard stop
//   * the beats, the bar lines, the tempo and where somebody sings, from a small
//     network (tiny_beat_net.dart, tiny_beat.dart)
//
// WHAT IS NOT CLAIMED
//
// The grid can be wrong. [TrackAnalysis.beatConfidence] says how likely it is to be
// right (tiny_beat.dart says how that was measured), and the planner only acts on
// a grid it trusts. A wrong answer here would be a mix that is out of time, which
// is worse than a plain crossfade - so doubt costs nothing and certainty must be
// earned.

import 'dart:math' as math;
import 'dart:typed_data';

import 'loudness.dart';
import 'musical_key.dart';
import 'tiny_beat.dart';
import 'tiny_beat_net.dart';
import 'track_analysis.dart';
import 'vocal_presence.dart';

/// Everything the analyser needs to know about the signal it is given.
class AnalysisInput {
  const AnalysisInput({
    required this.pcm,
    required this.trackId,
    required this.durationMs,
    this.side,
    this.sampleRate = AudioAnalyzer.sampleRate,
    this.regionStartMs = 0,
  });

  /// Mono (the mid, (L+R)/2), 16-bit.
  final Int16List pcm;

  /// (L-R)/2, same length, or null for a mono source. Only the loudness meter
  /// reads it (see Loudness.measure).
  final Int16List? side;
  final String trackId;

  /// The duration of the SONG (from the player), not of the decoded signal.
  final int durationMs;
  final int sampleRate;

  /// Where [pcm] starts on the SONG's timeline, ms (0: it is the song from its start). Every time in
  /// the result is shifted by it.
  final int regionStartMs;
}

/// Isolate entry point ([compute] takes a top-level function).
TrackAnalysis analyzeInput(AnalysisInput input) => AudioAnalyzer.analyze(
      input.pcm,
      trackId: input.trackId,
      durationMs: input.durationMs,
      side: input.side,
      sampleRate: input.sampleRate,
      regionStartMs: input.regionStartMs,
    );

class AudioAnalyzer {
  const AudioAnalyzer._();

  /// The rate the decoder produces. Four minutes is about 5 MB of samples.
  static const int sampleRate = 11025;

  // Level envelope.
  static const int levelHopMs = 50;
  static const int levelWindowMs = 100;

  /// Beat tracking needs enough music to see a pulse in.
  static const int minBeatSeconds = 20;

  /// [regionStartMs]: [pcm] is a part of the song that starts there (a tail), and every time in the
  /// result (cues, beats, bar lines, the per-second levels) is on the song's timeline, not the part's.
  /// [durationMs] is the song's. 0 changes nothing.
  static TrackAnalysis analyze(
    Int16List pcm, {
    required String trackId,
    required int durationMs,
    Int16List? side,
    int sampleRate = AudioAnalyzer.sampleRate,
    int regionStartMs = 0,
  }) {
    if (regionStartMs <= 0) {
      return _analyze(pcm,
          trackId: trackId,
          durationMs: durationMs,
          side: side,
          sampleRate: sampleRate);
    }
    final part = _analyze(pcm,
        trackId: trackId,
        durationMs: durationMs, // the song's: the mix-out cap is a share of the SONG
        side: side,
        sampleRate: sampleRate);
    int at(int ms) => ms > 0 ? ms + regionStartMs : 0; // 0 is "none", not a time
    List<int> all(List<int> ms) => [for (final m in ms) m + regionStartMs];
    final padSeconds = (regionStartMs / 1000).round();
    return TrackAnalysis(
      trackId: trackId,
      durationMs: durationMs,
      audibleStartMs: at(part.audibleStartMs),
      outroStartMs: at(part.outroStartMs),
      contentEndMs: at(part.contentEndMs),
      mixOutMs: at(part.mixOutMs),
      mixInMs: at(part.mixInMs),
      bpm: part.bpm,
      beatConfidence: part.beatConfidence,
      beatsMs: all(part.beatsMs),
      downbeatsMs: all(part.downbeatsMs),
      integratedLufs: part.integratedLufs,
      levelsLufs: part.levelsLufs.isEmpty
          ? part.levelsLufs
          : <double>[...List<double>.filled(padSeconds, LoudnessProfile.silent), ...part.levelsLufs],
      src: part.src,
      key: part.key,
      keyConf: part.keyConf,
      vocal: part.vocal,
      vocalFromMs: part.vocal.isEmpty ? 0 : part.vocalFromMs + regionStartMs,
      hardEnd: part.hardEnd,
    );
  }

  static TrackAnalysis _analyze(
    Int16List pcm, {
    required String trackId,
    required int durationMs,
    Int16List? side,
    int sampleRate = AudioAnalyzer.sampleRate,
  }) {
    if (pcm.length < sampleRate * 2) {
      return TrackAnalysis(trackId: trackId, durationMs: durationMs);
    }

    final levels = _levels(pcm, sampleRate);
    final shape = _shape(levels);
    final loudness = Loudness.measure(pcm, side, sampleRate);

    var bpm = 0.0;
    var confidence = 0.0;
    var beats = const <int>[];
    var downbeats = const <int>[];

    final seconds = pcm.length / sampleRate;
    final heard = _hear(pcm, sampleRate);
    final grid = heard.grid;
    if (grid != null) {
      bpm = grid.bpm;
      confidence = grid.confidence;
      beats = grid.beatsMs;
      downbeats = grid.downbeatsMs;
    }

    // The key, when there is enough music to hear one.
    final key = seconds >= minBeatSeconds ? KeyFinder.of(pcm, sampleRate) : null;

    return TrackAnalysis(
      trackId: trackId,
      durationMs: durationMs,
      audibleStartMs: shape.audibleStartMs,
      outroStartMs: shape.outroStartMs,
      contentEndMs: shape.contentEndMs,
      mixOutMs: mixOutCue(
        levels,
        audibleStartMs: shape.audibleStartMs,
        contentEndMs: shape.contentEndMs,
        durationMs: durationMs,
        downbeatsMs: downbeats,
        bpm: bpm,
        beatConfidence: confidence,
      ),
      mixInMs: mixInCue(
        audibleStartMs: shape.audibleStartMs,
        downbeatsMs: downbeats,
        bpm: bpm,
        beatConfidence: confidence,
      ),
      bpm: bpm,
      beatConfidence: confidence,
      beatsMs: beats,
      downbeatsMs: downbeats,
      integratedLufs: loudness.integratedLufs,
      levelsLufs: loudness.secondsLufs,
      src: TrackAnalysis.srcTinyBeat,
      key: key?.camelot ?? '',
      keyConf: key?.strength ?? 0,
      vocal: heard.vocal,
      hardEnd: hardEnding(
        pcm,
        sampleRate,
        contentEndMs: shape.contentEndMs,
        outroStartMs: shape.outroStartMs,
        levelsDb: levels,
      ),
    );
  }

  // ── Levels ────────────────────────────────────────────────────────────────

  /// dBFS of each 50 ms hop (100 ms window).
  static List<double> _levels(Int16List pcm, int rate) {
    final hopN = rate * levelHopMs ~/ 1000;
    final winN = rate * levelWindowMs ~/ 1000;
    final count = math.max(0, (pcm.length - winN) ~/ hopN + 1);
    final out = List<double>.filled(count, -120.0);
    for (var f = 0; f < count; f++) {
      final start = f * hopN;
      var sum = 0.0;
      for (var i = 0; i < winN; i++) {
        final v = pcm[start + i] / 32768.0;
        sum += v * v;
      }
      final rms = math.sqrt(sum / winN);
      out[f] = rms < 1e-6 ? -120.0 : 20 * math.log(rms) / math.ln10;
    }
    return out;
  }

  static ({int audibleStartMs, int outroStartMs, int contentEndMs}) _shape(
      List<double> db) {
    if (db.isEmpty) return (audibleStartMs: 0, outroStartMs: 0, contentEndMs: 0);

    // A loud reference that one noisy frame cannot move: the 90th percentile of
    // the frames that are not silent.
    final audible = db.where((v) => v > -70).toList()..sort();
    if (audible.isEmpty) return (audibleStartMs: 0, outroStartMs: 0, contentEndMs: 0);
    final ref = audible[(audible.length * 0.9).floor().clamp(0, audible.length - 1)];
    final threshold = math.max(-65.0, ref - 42.0);

    // First sustained sound.
    var first = 0;
    for (var i = 0; i + 2 < db.length; i++) {
      if (db[i] > threshold && db[i + 1] > threshold && db[i + 2] > threshold) {
        first = i;
        break;
      }
    }
    // Last sustained sound.
    var last = db.length - 1;
    for (var i = db.length - 1; i >= 2; i--) {
      if (db[i] > threshold && db[i - 1] > threshold && db[i - 2] > threshold) {
        last = i;
        break;
      }
    }

    // The closing decay: walk back from the last sound while the one-second
    // average stays well under the loud reference.
    const smoothFrames = 1000 ~/ levelHopMs;
    double smooth(int i) {
      final a = math.max(0, i - smoothFrames + 1);
      var s = 0.0;
      for (var k = a; k <= i; k++) {
        s += db[k];
      }
      return s / (i - a + 1);
    }

    final quiet = ref - 6.0;
    var k = last;
    final lookback = math.max(first, last - 20 * smoothFrames);
    while (k > lookback && smooth(k) <= quiet) {
      k--;
    }
    final decayFrames = last - k;
    final outroStart = decayFrames * levelHopMs >= 2500 ? (k + 1) * levelHopMs : 0;

    return (
      audibleStartMs: first * levelHopMs,
      outroStartMs: outroStart,
      contentEndMs: (last + 1) * levelHopMs,
    );
  }

  // ── Hard ending ───────────────────────────────────────────────────────────

  /// A block of 25 ms.
  static const int endBlockMs = 25;

  /// The last block still within this of the song's loud level is "the music".
  static const double endLoudMarginDb = 12.0;

  /// The level must fall at least this far, within [endDropWithinMs], and stay down.
  static const double endDropDb = 20.0;
  static const int endDropWithinMs = 100;

  /// Whether the music stops dead (docs/PLAN-automix-v2.md, E and S): loud right up to its last
  /// block, no closing fade ([outroStartMs] is 0 and the second before the cut is not already
  /// going down), and from that block the level falls [endDropDb] within [endDropWithinMs] and
  /// stays down to the end of the signal. A file that is still loud at its last sample counts
  /// (whatever follows it is silence). [levelsDb] is [_levels]' output; the loud level is its
  /// 90th percentile, as in [_shape].
  static bool hardEnding(
    Int16List pcm,
    int rate, {
    required int contentEndMs,
    required int outroStartMs,
    required List<double> levelsDb,
  }) {
    if (outroStartMs > 0 || contentEndMs <= 0) return false;
    final audible = levelsDb.where((v) => v > -70).toList()..sort();
    if (audible.isEmpty) return false;
    final loud = audible[(audible.length * 0.9).floor().clamp(0, audible.length - 1)];

    final block = rate * endBlockMs ~/ 1000;
    final endBlock = math.min(pcm.length ~/ block, contentEndMs * rate ~/ (1000 * block) + 8);
    final startBlock = math.max(0, contentEndMs * rate ~/ (1000 * block) - 2000 ~/ endBlockMs);
    if (endBlock - startBlock < 8) return false;
    final db = List<double>.generate(endBlock - startBlock, (i) {
      var sum = 0.0;
      final from = (startBlock + i) * block;
      for (var k = 0; k < block; k++) {
        final v = pcm[from + k] / 32768.0;
        sum += v * v;
      }
      final rms = math.sqrt(sum / block);
      return rms < 1e-6 ? -120.0 : 20 * math.log(rms) / math.ln10;
    });

    // The last block that is still the music.
    var last = -1;
    for (var i = db.length - 1; i >= 0; i--) {
      if (db[i] >= loud - endLoudMarginDb) {
        last = i;
        break;
      }
    }
    if (last < 0) return false;

    // After it the level is gone within 100 ms and stays gone. Past the end of the signal is silence.
    final within = endDropWithinMs ~/ endBlockMs;
    var lowest = 0.0;
    for (var k = 1; k <= within; k++) {
      final v = last + k < db.length ? db[last + k] : -120.0;
      if (k == 1 || v < lowest) lowest = v;
    }
    if (lowest > db[last] - endDropDb) return false;
    for (var i = last + 1; i < db.length; i++) {
      if (db[i] > db[last] - endDropDb) return false;
    }

    // No fade into the cut: the second before it is not already well above it.
    final lead = math.max(0, last - 1000 ~/ endBlockMs);
    if (last - lead < 8) return true;
    var before = 0.0;
    for (var i = lead; i < last; i++) {
      before += math.pow(10, db[i] / 10);
    }
    final beforeDb = 10 * math.log(before / (last - lead) + 1e-12) / math.ln10;
    return db[last] >= beforeDb - 6.0;
  }

  // ── Mix cues ──────────────────────────────────────────────────────────────

  /// Grid confidence from which a cue is put on a bar line (the planner's own bar-snap bar).
  static const double cueGridConfidence = 0.3;

  /// A drop in short-term loudness (3 s windows) of at least this, that lasts to the end of the
  /// song, is an outro.
  static const double outroDropDb = 4.0;

  /// An outro shorter than this is the song ending, not a part to leave early.
  static const int minOutroSeconds = 8;

  /// A final fade is a steady decay of at least this much...
  static const double fadeDecayDb = 6.0;

  /// ...over at least this long, and at most this long.
  static const int minFadeSeconds = 4;
  static const int maxFadeSeconds = 30;

  /// (c): a window within this of the song's loud level still counts as full energy.
  static const double denseMarginDb = 4.0;

  /// The last section at full energy must end at least this long before the music does for it
  /// to be worth leaving at.
  static const int minDenseTailSeconds = 12;

  /// A song is never left earlier than this share of itself (and never more than
  /// [maxMixOutSkipMs]) before its last audible moment.
  static const double maxMixOutSkipFraction = 0.35;
  static const int maxMixOutSkipMs = 45000;

  /// Where a DJ would start to leave this song, ms, from its level curve ([levelsDb]: dBFS per
  /// [levelHopMs] hop, as [_levels] makes it). 0 when there is no outro worth leaving early:
  /// the song is then mixed out at its end, as before.
  ///
  /// Three candidates, each scored 0..1, best wins (the earlier on a tie):
  ///   (a) the start of the OUTRO: the earliest second after which short-term loudness (3 s
  ///       windows) stays at least [outroDropDb] under the 12 s that came before it, to the end;
  ///   (b) the start of a final FADE: the longest closing stretch whose level only goes down
  ///       (within 1 dB of noise), by at least [fadeDecayDb], spread over the stretch (a step
  ///       followed by a flat ending is not a fade);
  ///   (c) the end of the last full-energy section, when neither of those exists: the last
  ///       3 s window within [denseMarginDb] of the song's loud level (its 75th percentile).
  /// The cue never skips more than min(35 % of the song, 45 s) of the end, and with a trusted
  /// grid (confidence >= [cueGridConfidence]) it is snapped to the nearest 8-bar line (within two
  /// bars), else 4-bar (within one and a half), else the nearest bar line.
  static int mixOutCue(
    List<double> levelsDb, {
    required int audibleStartMs,
    required int contentEndMs,
    required int durationMs,
    List<int> downbeatsMs = const <int>[],
    double bpm = 0,
    double beatConfidence = 0,
  }) {
    const perSecond = 1000 ~/ levelHopMs;
    final n = math.min(contentEndMs ~/ 1000, levelsDb.length ~/ perSecond);
    if (n < 20 || durationMs <= 0) return 0;

    // One second at a time, as power.
    final power = List<double>.generate(n, (k) {
      var s = 0.0;
      for (var i = 0; i < perSecond; i++) {
        s += math.pow(10, levelsDb[k * perSecond + i] / 10);
      }
      return s / perSecond;
    });
    double db(double p) => p <= 1e-12 ? -120.0 : 10 * math.log(p) / math.ln10;
    final s1 = [for (final p in power) db(p)];
    // Short-term loudness: 3 s windows, one per second.
    final m = n - 2;
    final st = List<double>.generate(m, (k) => db((power[k] + power[k + 1] + power[k + 2]) / 3));

    final cap = math.min(durationMs * maxMixOutSkipFraction, maxMixOutSkipMs.toDouble());
    final earliestMs = math.max(audibleStartMs, (contentEndMs - cap).ceil());

    // The song's loud level: loud enough that one quiet verse does not lower it.
    final sorted = [for (final v in st) if (v > -70) v]..sort();
    if (sorted.isEmpty) return 0;
    final loud = sorted[((sorted.length - 1) * 0.75).floor()];

    int? at;
    var best = 0.0;
    void offer(int ms, double score) {
      if (score <= 0) return;
      if (at == null || score > best + 1e-9 || (score >= best - 1e-9 && ms < at!)) {
        at = ms;
        best = score;
      }
    }

    // (a) the outro.
    final sufMax = List<double>.filled(m, -200.0);
    var run = -200.0;
    for (var k = m - 1; k >= 0; k--) {
      run = math.max(run, st[k]);
      sufMax[k] = run;
    }
    for (var t = 6; t <= n - minOutroSeconds; t++) {
      if (t * 1000 < audibleStartMs + 6000) continue;
      final from = math.max(0, t - 12);
      var p = 0.0;
      for (var k = from; k < t; k++) {
        p += power[k];
      }
      final before = db(p / (t - from));
      final drop = before - sufMax[t];
      if (drop >= outroDropDb) {
        offer(t * 1000, (drop / 10).clamp(0.0, 1.0) * ((n - t) / 20).clamp(0.3, 1.0));
        break;
      }
    }

    // (b) the final fade: the longest closing stretch that only goes down.
    final lastSec = n - 1;
    for (var len = maxFadeSeconds; len >= minFadeSeconds; len--) {
      final first = lastSec - len + 1;
      if (first < 1 || first * 1000 < audibleStartMs) continue;
      var steady = true;
      var biggestStep = 0.0;
      for (var k = first; k < lastSec; k++) {
        if (s1[k + 1] > s1[k] + 1.0) {
          steady = false;
          break;
        }
        biggestStep = math.max(biggestStep, s1[k] - s1[k + 1]);
      }
      if (!steady) continue;
      final decay = s1[first] - s1[lastSec];
      if (decay < fadeDecayDb) continue;
      // A fade is a ramp: no single second gives up most of it (that is a step).
      if (biggestStep > 0.5 * decay) continue;
      // Spread over the stretch: each third gives up a share of it.
      var spread = true;
      for (var third = 0; third < 3; third++) {
        final a = first + (len - 1) * third ~/ 3;
        final b = first + (len - 1) * (third + 1) ~/ 3;
        if (s1[a] - s1[b] < 0.15 * decay) spread = false;
      }
      if (!spread) continue;
      // The fade begins where the level last was near the stretch's loudest.
      var peak = -200.0;
      for (var k = first; k <= lastSec; k++) {
        peak = math.max(peak, s1[k]);
      }
      var start = first;
      for (var k = first; k <= lastSec; k++) {
        if (s1[k] >= peak - 1.5) start = k;
      }
      offer(start * 1000,
          (decay / 12).clamp(0.0, 1.0) * ((lastSec - start + 1) / 8).clamp(0.25, 1.0));
      break;
    }

    // (c) the end of the last full-energy section.
    if (at == null) {
      for (var k = m - 1; k >= 0; k--) {
        if (st[k] >= loud - denseMarginDb) {
          final endMs = (k + 3) * 1000;
          if (contentEndMs - endMs >= minDenseTailSeconds * 1000) offer(endMs, 0.2);
          break;
        }
      }
    }

    final found = at;
    if (found == null) return 0;
    var cue = math.max(found, earliestMs);
    if (beatConfidence >= cueGridConfidence && bpm > 0 && downbeatsMs.isNotEmpty) {
      cue = _snapToPhrase(cue, downbeatsMs, audibleStartMs, 4 * 60000.0 / bpm, earliestMs);
    }
    // Too close to the end to be a place to leave from.
    if (contentEndMs - cue < 3000) return 0;
    return cue;
  }

  /// The nearest 8-bar line within two bars of [ms], else 4-bar within one and a half, else the
  /// nearest bar line - none earlier than [minMs]. Phrases are counted from the first bar line
  /// after [audibleStartMs]. [ms] itself when no bar line qualifies.
  static int _snapToPhrase(
      int ms, List<int> downbeats, int audibleStartMs, double barMs, int minMs) {
    var first = 0;
    while (first < downbeats.length && downbeats[first] < audibleStartMs) {
      first++;
    }
    for (final (bars, tolerance) in const <(int, double)>[(8, 2.0), (4, 1.5), (1, 1e9)]) {
      int? nearest;
      for (var i = first; i < downbeats.length; i++) {
        if ((i - first) % bars != 0 || downbeats[i] < minMs) continue;
        if (nearest == null || (downbeats[i] - ms).abs() < (nearest - ms).abs()) {
          nearest = downbeats[i];
        }
        if (downbeats[i] > ms + barMs * 8) break;
      }
      if (nearest != null && (nearest - ms).abs() <= tolerance * barMs) return nearest;
    }
    return ms;
  }

  /// Where this song is best entered, ms: its first bar line at or after the first sound when the
  /// grid is trusted and the bar line is within two bars, else the first sound.
  static int mixInCue({
    required int audibleStartMs,
    List<int> downbeatsMs = const <int>[],
    double bpm = 0,
    double beatConfidence = 0,
  }) {
    if (beatConfidence < cueGridConfidence || bpm <= 0) return audibleStartMs;
    final barMs = 4 * 60000.0 / bpm;
    for (final d in downbeatsMs) {
      if (d >= audibleStartMs) {
        return d - audibleStartMs <= 2 * barMs ? d : audibleStartMs;
      }
    }
    return audibleStartMs;
  }

  // ── Beats ─────────────────────────────────────────────────────────────────

  /// The beat grid of [pcm], or null when there is too little music to tell.
  static BeatGrid? beatGrid(Int16List pcm, {int sampleRate = AudioAnalyzer.sampleRate}) =>
      _hear(pcm, sampleRate).grid;

  /// What the network makes of [pcm]: the beat grid (null without [minBeatSeconds] of music or without
  /// a beat) and the voice, 0 to 100 for each whole second.
  static ({BeatGrid? grid, List<int> vocal}) _hear(Int16List pcm, int rate) {
    // The network only knows its own rate; nothing in the app decodes at another.
    final heard = rate == TinyBeatNet.sampleRate ? TinyBeatNet.run(pcm) : null;
    if (heard == null) return (grid: null, vocal: VocalPresence.curve(pcm, rate));
    final g = pcm.length < rate * minBeatSeconds ? null : TinyBeat.grid(heard);
    return (
      grid: g == null
          ? null
          : BeatGrid(
              bpm: g.bpm,
              // The planner counts bars of four: a waltz may be placed on its bar lines, never
              // beat-matched.
              confidence: g.beatsPerBar == 4 ? g.confidence : math.min(g.confidence, waltzConfidence),
              beatsMs: g.beatsMs,
              downbeatsMs: g.downbeatsMs,
            ),
      vocal: TinyBeat.vocalSeconds(heard, pcm.length ~/ rate),
    );
  }

  /// The most a song in 3/4 is trusted: under the planner's beat-match gate (0.55).
  static const double waltzConfidence = 0.5;
}

/// The beat grid of a song.
class BeatGrid {
  const BeatGrid({
    required this.bpm,
    required this.confidence,
    required this.beatsMs,
    required this.downbeatsMs,
  });
  final double bpm;
  final double confidence;
  final List<int> beatsMs;
  final List<int> downbeatsMs;
}
