// lib/services/transition/musical_key.dart
//
// The musical key of a song, and how far two keys are on the Camelot wheel.
//
//   audio -> chroma (how much of each of the 12 pitch classes sounds, averaged over the song)
//         -> correlation with the Krumhansl-Kessler major and minor key profiles, all 24 keys
//         -> the best one, its Camelot code, and the correlation as its strength
//
// Krumhansl and Schmuckler's method is the textbook one and the one DJ software uses; it is
// right on the tonal music it was made for and says little for music that has no tonal centre,
// which is why a key is only believed from [MusicalKey.minConfidence] up. The chroma assumes
// A = 440 Hz and counts 100 Hz-2 kHz; a song tuned a quarter tone off, or one that is all
// drums, gets a weak key. Neither case is measured on real music yet.

import 'dart:math' as math;
import 'dart:typed_data';

import 'fft.dart';

class MusicalKey {
  const MusicalKey({required this.tonic, required this.minor, required this.strength});

  /// Pitch class of the tonic, 0 = C ... 11 = B.
  final int tonic;
  final bool minor;

  /// The correlation with the profile of this key, 0..1 (negative correlations are 0).
  final double strength;

  /// From this strength a key is believed (the planner ignores a weaker one).
  static const double minConfidence = 0.5;

  static const List<String> _names = [
    'C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B', //
  ];

  /// "A minor", "C major".
  String get name => '${_names[tonic]} ${minor ? 'minor' : 'major'}';

  /// The Camelot number, 1..12. C major is 8B and A minor 8A: a major key's number is
  /// (7 x tonic + 7) mod 12 + 1, a minor key's is its relative major's (three semitones up).
  int get camelotNumber {
    final major = minor ? (tonic + 3) % 12 : tonic;
    return (major * 7 + 7) % 12 + 1;
  }

  /// "8A" ... "12B": minor keys are A, major keys B.
  String get camelot => '$camelotNumber${minor ? 'A' : 'B'}';

  /// Steps on the Camelot wheel to [other]: the circular difference of the numbers, and one
  /// more for a change of letter (8A to 8B, a key and its relative, is 1; 8A to 9B is 2).
  /// 0 or 1 mixes well; 4 or more clashes.
  int distanceTo(MusicalKey other) => camelotDistance(camelot, other.camelot);

  /// Whether this key can be trusted at all.
  bool get isConfident => strength >= minConfidence;

  Map<String, Object?> toJson() => <String, Object?>{'t': tonic, 'm': minor, 's': strength};

  /// [camelot] of a stored key, or null when [code] is not a Camelot code.
  static MusicalKey? fromCamelot(String code, double strength) {
    final m = RegExp(r'^(\d{1,2})([AB])$').firstMatch(code);
    if (m == null) return null;
    final number = int.parse(m.group(1)!);
    if (number < 1 || number > 12) return null;
    final minor = m.group(2) == 'A';
    // number = (7 x major + 7) mod 12 + 1, and 7 x 7 = 49 = 1 mod 12, so the inverse is x7.
    final major = (((number - 1) - 7) * 7) % 12;
    return MusicalKey(
      tonic: minor ? (major + 9) % 12 : major,
      minor: minor,
      strength: strength,
    );
  }

  @override
  String toString() => 'MusicalKey($camelot $name, $strength)';
}

/// Steps between two Camelot codes (see [MusicalKey.distanceTo]); 0 for equal codes.
/// 8 for a code that is not one.
int camelotDistance(String a, String b) {
  final ka = MusicalKey.fromCamelot(a, 1);
  final kb = MusicalKey.fromCamelot(b, 1);
  if (ka == null || kb == null) return 8;
  final diff = (ka.camelotNumber - kb.camelotNumber).abs();
  final around = math.min(diff, 12 - diff);
  if (ka.minor == kb.minor) return around;
  return around + 1;
}

class KeyFinder {
  const KeyFinder._();

  // Krumhansl & Kessler (1982) probe-tone profiles, tonic first.
  static const List<double> _major = [
    6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88, //
  ];
  static const List<double> _minor = [
    6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17, //
  ];

  /// Analysis window and hop, samples. 4096 at 11 025 Hz resolves 2.7 Hz: a semitone at 100 Hz
  /// is 5.9 Hz wide.
  static const int fftSize = 4096;
  static const int hop = 2048;

  /// The pitch range read: below it a bin is wider than a semitone; above it a song's
  /// harmonics say more about its timbre than about its key.
  static const double minHz = 100;
  static const double maxHz = 2000;

  /// A frame quieter than this share of the loudest one is not counted (silence, decays).
  static const double quietShare = 0.05;

  /// The average chroma of [pcm] (mono, 16-bit, [rate] Hz): 12 values summing to 1, C first;
  /// all zero when there is nothing to read.
  static List<double> chroma(Int16List pcm, int rate) {
    final frames = pcm.length < fftSize ? 0 : (pcm.length - fftSize) ~/ hop + 1;
    final out = List<double>.filled(12, 0.0);
    if (frames == 0) return out;

    final fft = Fft(fftSize);
    final window = Float64List(fftSize);
    for (var i = 0; i < fftSize; i++) {
      window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (fftSize - 1));
    }
    final binHz = rate / fftSize;
    final first = math.max(1, (minHz / binHz).ceil());
    final last = math.min(fftSize ~/ 2 - 1, (maxHz / binHz).floor());
    // The pitch class of each bin, once.
    final pitchClass = Int8List(last + 1);
    for (var b = first; b <= last; b++) {
      final midi = 69 + 12 * math.log(b * binHz / 440) / math.ln2;
      pitchClass[b] = (midi.round() % 12 + 12) % 12;
    }

    final re = Float64List(fftSize);
    final im = Float64List(fftSize);
    final perFrame = <List<double>>[];
    final loudness = <double>[];
    var loudest = 0.0;
    for (var f = 0; f < frames; f++) {
      final start = f * hop;
      for (var i = 0; i < fftSize; i++) {
        re[i] = pcm[start + i] / 32768.0 * window[i];
        im[i] = 0.0;
      }
      fft.transform(re, im);
      final c = List<double>.filled(12, 0.0);
      var total = 0.0;
      for (var b = first; b <= last; b++) {
        // Square-root of the magnitude: a loud partial must not outvote ten soft ones.
        final m = math.sqrt(math.sqrt(re[b] * re[b] + im[b] * im[b]));
        c[pitchClass[b]] += m;
        total += m;
      }
      perFrame.add(c);
      loudness.add(total);
      if (total > loudest) loudest = total;
    }
    if (loudest <= 1e-9) return out;

    var used = 0;
    for (var f = 0; f < frames; f++) {
      if (loudness[f] < loudest * quietShare) continue;
      // Each frame counts once, whatever its level: a key is what is played, not how loudly.
      for (var k = 0; k < 12; k++) {
        out[k] += perFrame[f][k] / loudness[f];
      }
      used++;
    }
    if (used == 0) return List<double>.filled(12, 0.0);
    for (var k = 0; k < 12; k++) {
      out[k] /= used;
    }
    return out;
  }

  /// The best of the 24 keys for [chroma], or null when the chroma is empty or flat.
  static MusicalKey? fromChroma(List<double> chroma) {
    if (chroma.length != 12) return null;
    final mean = chroma.reduce((a, b) => a + b) / 12;
    var varC = 0.0;
    for (final v in chroma) {
      varC += (v - mean) * (v - mean);
    }
    if (varC < 1e-12) return null;

    MusicalKey? best;
    for (final minor in const [false, true]) {
      final profile = minor ? _minor : _major;
      final pMean = profile.reduce((a, b) => a + b) / 12;
      var varP = 0.0;
      for (final v in profile) {
        varP += (v - pMean) * (v - pMean);
      }
      for (var tonic = 0; tonic < 12; tonic++) {
        var cov = 0.0;
        for (var k = 0; k < 12; k++) {
          cov += (chroma[(tonic + k) % 12] - mean) * (profile[k] - pMean);
        }
        final r = cov / math.sqrt(varC * varP);
        if (best == null || r > best.strength) {
          best = MusicalKey(tonic: tonic, minor: minor, strength: r);
        }
      }
    }
    final b = best!;
    return MusicalKey(
      tonic: b.tonic,
      minor: b.minor,
      strength: b.strength.clamp(0.0, 1.0).toDouble(),
    );
  }

  /// [chroma] then [fromChroma].
  static MusicalKey? of(Int16List pcm, int rate) => fromChroma(chroma(pcm, rate));
}
