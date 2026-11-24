// lib/services/transition/track_analysis.dart
//
// What AutoMix knows about a song. A plain value type with a JSON form, so it
// can be produced by any analyser (and by tests) and stored by the app.

import 'dart:convert';

import 'loudness.dart';
import 'musical_key.dart';

class TrackAnalysis {
  const TrackAnalysis({
    required this.trackId,
    required this.durationMs,
    this.audibleStartMs = 0,
    this.outroStartMs = 0,
    this.contentEndMs = 0,
    this.mixOutMs = 0,
    this.mixInMs = 0,
    this.bpm = 0,
    this.beatConfidence = 0,
    this.beatsMs = const <int>[],
    this.downbeatsMs = const <int>[],
    this.integratedLufs = LoudnessProfile.silent,
    this.levelsLufs = const <double>[],
    this.src = srcDsp,
    this.key = '',
    this.keyConf = 0,
    this.regionFromMs = 0,
    this.regionToMs = 0,
    this.version = currentVersion,
  });

  /// [src]: the beat grid came from the Beat This! network.
  static const String srcBeatThis = 'bt';

  /// [src]: the beat grid came from the Dart spectral-flux tracker (and a row written before
  /// [src] existed, which could only have come from there).
  static const String srcDsp = 'dsp';

  /// [src]: a fast first pass over a PART of the song (its head fetched for a mix, or its last 75 s):
  /// every time is on the song's own timeline, the fields the part cannot know are 0, and the loudness
  /// is approximate ([lufsApprox]). A full analysis replaces it. The beat grid in it came from either
  /// tracker.
  static const String srcRegion = 'region';

  /// Bump when the analyser changes in a way that makes old results wrong.
  ///
  /// 2: loudness (integrated and per second) was added; a version-1 result has
  /// no level to match, so it is measured again.
  ///
  /// 3: the mix cues ([mixOutMs], [mixInMs]) were added. A version-2 row still
  /// reads (the keys default to 0) but is not usable, so the song is measured
  /// again, lazily, the next time AutoMix wants it.
  ///
  /// Still 3 after the Beat This! tracker: [src] and [key] are new fields that an old row reads
  /// as 'dsp' and no key, which is what it is, and it stays in use. Once the model is on the
  /// device a 'dsp' row is replaced by a measurement of the same song (AnalysisService).
  static const int currentVersion = 3;

  final String trackId;

  /// The duration the analysis was made against. A different rendition of the
  /// same song (different cut) has different timing, so results are only reused
  /// when this matches the track being played.
  final int durationMs;

  /// The first moment that is actually audible (after any silence), ms.
  final int audibleStartMs;

  /// Where the closing fade/decay begins, ms. 0 when the song ends abruptly.
  final int outroStartMs;

  /// The last audible moment, ms. 0 when unknown (callers use the duration).
  final int contentEndMs;

  /// Where a DJ would start to leave this song, ms: the start of its outro or
  /// final fade, on a phrase when the grid is trusted. 0 when the song has no
  /// outro worth leaving early (it is mixed out at its end, as before).
  final int mixOutMs;

  /// Where this song is best entered, ms: its first bar line at or after the
  /// first audible moment when the grid is trusted, else the first audible
  /// moment. 0 when not measured.
  final int mixInMs;

  /// Tempo, beats per minute. 0 when no reliable tempo was found.
  final double bpm;

  /// 0..1: how much the beat grid can be trusted.
  final double beatConfidence;

  final List<int> beatsMs;

  /// Bar lines (the first beat of each bar), ms.
  final List<int> downbeatsMs;

  /// Gated integrated loudness of the whole song, LUFS (BS.1770-4). At or under
  /// [LoudnessProfile.silent] when it was not measured.
  final double integratedLufs;

  /// Loudness of each consecutive second, LUFS.
  final List<double> levelsLufs;

  /// Where the beat grid came from: [srcBeatThis] or [srcDsp]. A [srcDsp] row is measured again,
  /// lazily, once the model is on the device (it stays in use until then).
  final String src;

  /// The musical key as a Camelot code ("8A", "12B"), '' when not measured.
  final String key;

  /// 0..1: how far [key] can be trusted (its correlation with the key profile).
  final double keyConf;

  /// What a [srcRegion] row covers: the part of the song it was measured over, ms (0 and 0 for a
  /// full row).
  final int regionFromMs;
  final int regionToMs;

  final int version;

  bool get fromBeatModel => src == srcBeatThis;

  bool get isRegion => src == srcRegion;

  /// The loudness comes from a part of the song: good enough to level a mix, not to be trusted as the
  /// song's integrated level.
  bool get lufsApprox => isRegion;

  /// Whether this row can describe the song as the INCOMING one of a mix (a full row, or a region that
  /// starts at the song's start) or as the OUTGOING one (a full row, or a region that reaches its end).
  bool get coversHead => !isRegion || regionFromMs <= 0;
  bool get coversTail => !isRegion || regionToMs >= durationMs - 1500;

  /// The key, or null when it was not measured or is too weak to act on.
  MusicalKey? get musicalKey {
    if (key.isEmpty || keyConf < MusicalKey.minConfidence) return null;
    return MusicalKey.fromCamelot(key, keyConf);
  }

  bool get hasLoudness =>
      integratedLufs > LoudnessProfile.silent && levelsLufs.isNotEmpty;

  /// How loud [fromMs, toMs) of this song is, LUFS - [LoudnessProfile.silent]
  /// when unknown or silent.
  double lufsBetween(int fromMs, int toMs) => hasLoudness
      ? LoudnessProfile(integratedLufs: integratedLufs, secondsLufs: levelsLufs)
          .windowLufs(fromMs, toMs)
      : LoudnessProfile.silent;

  bool get hasBeats => bpm > 0 && beatsMs.length >= 8;

  bool get isUsable => version == currentVersion && durationMs > 0;

  /// Whether this analysis describes a song of [actualDurationMs]. Renditions
  /// of one recording differ by a second or so; more than that is a different
  /// cut and its timestamps are wrong.
  bool matchesDuration(int actualDurationMs) =>
      actualDurationMs <= 0 || (durationMs - actualDurationMs).abs() <= 1500;

  Map<String, Object?> toJson() => <String, Object?>{
        'v': version,
        'id': trackId,
        'dur': durationMs,
        'as': audibleStartMs,
        'os': outroStartMs,
        'ce': contentEndMs,
        'mo': mixOutMs,
        'mi': mixInMs,
        'bpm': bpm,
        'bc': beatConfidence,
        'b': beatsMs,
        'db': downbeatsMs,
        'lu': integratedLufs,
        // Tenths of a dB: a minute of music is 60 numbers, not 60 doubles.
        'lv': [for (final v in levelsLufs) (v * 10).round()],
        'src': src,
        if (isRegion) 'rf': regionFromMs,
        if (isRegion) 'rt': regionToMs,
        if (key.isNotEmpty) 'k': key,
        if (key.isNotEmpty) 'kc': double.parse(keyConf.toStringAsFixed(3)),
      };

  String encode() => jsonEncode(toJson());

  static TrackAnalysis? decode(String source) {
    try {
      final m = jsonDecode(source) as Map<String, dynamic>;
      return TrackAnalysis(
        version: (m['v'] as num?)?.toInt() ?? 0,
        trackId: m['id'] as String,
        durationMs: (m['dur'] as num).toInt(),
        audibleStartMs: (m['as'] as num?)?.toInt() ?? 0,
        outroStartMs: (m['os'] as num?)?.toInt() ?? 0,
        contentEndMs: (m['ce'] as num?)?.toInt() ?? 0,
        mixOutMs: (m['mo'] as num?)?.toInt() ?? 0,
        mixInMs: (m['mi'] as num?)?.toInt() ?? 0,
        bpm: (m['bpm'] as num?)?.toDouble() ?? 0,
        beatConfidence: (m['bc'] as num?)?.toDouble() ?? 0,
        beatsMs: ((m['b'] as List?) ?? const <Object>[])
            .map((e) => (e as num).toInt())
            .toList(growable: false),
        downbeatsMs: ((m['db'] as List?) ?? const <Object>[])
            .map((e) => (e as num).toInt())
            .toList(growable: false),
        integratedLufs:
            (m['lu'] as num?)?.toDouble() ?? LoudnessProfile.silent,
        levelsLufs: ((m['lv'] as List?) ?? const <Object>[])
            .map((e) => (e as num).toDouble() / 10)
            .toList(growable: false),
        src: m['src'] == srcBeatThis
            ? srcBeatThis
            : (m['src'] == srcRegion ? srcRegion : srcDsp),
        regionFromMs: (m['rf'] as num?)?.toInt() ?? 0,
        regionToMs: (m['rt'] as num?)?.toInt() ?? 0,
        key: (m['k'] as String?) ?? '',
        keyConf: (m['kc'] as num?)?.toDouble() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}
