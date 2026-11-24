// lib/services/transition/vocal_presence.dart
//
// A per-second "is someone singing here" curve, from the PCM the analyser already has.
//
// WHAT IT MEASURES. Per 100 ms frame: how much of the energy sits in the voice band
// (300-3400 Hz), and how tonal that band is (spectral flatness: a sung note is a harmonic
// series, so its spectrum has peaks and valleys; a snare or a hat is flat). A frame scores
// high when most of its energy is in the voice band AND that band is tonal.
//
// WHAT IT DOES NOT KNOW. It cannot tell a voice from any other sustained mid-band instrument
// (an organ chord, a lead guitar, a flute score as vocal), and a whispered or heavily
// distorted vocal can score low. It is a heuristic for "something tonal is occupying the vocal
// band", used only to avoid laying two of those on top of each other in a transition. It was
// tested on synthetic signals and has NOT been measured on real music.

import 'dart:math' as math;
import 'dart:typed_data';

import 'fft.dart';

class VocalPresence {
  const VocalPresence._();

  static const int frameMs = 100;

  /// The voice band, Hz.
  static const double bandLowHz = 300;
  static const double bandHighHz = 3400;

  /// Under this RMS (full scale = 1.0, about -66 dBFS) a frame is silence and scores 0.
  static const double silenceRms = 0.0005;

  /// A frame scores 0 with under [ratioFloor] of its energy in the band and full marks from
  /// [ratioFull]; and 0 with a flatness over [flatFloor], full marks under [flatFull].
  /// (A white-noise frame: ratio 0.56, flatness 0.56+. A sung frame: ratio over 0.85, flatness
  /// under 0.15; a sung frame over a drum kit sits in between.)
  static const double ratioFloor = 0.30;
  static const double ratioFull = 0.65;
  static const double flatFloor = 0.50;
  static const double flatFull = 0.20;

  /// One value per whole second of [pcm], 0 (no vocal) to 100 (all of the second looks like a
  /// voice). Empty when [pcm] is shorter than a second.
  static List<int> curve(Int16List pcm, int rate) {
    final seconds = pcm.length ~/ rate;
    if (seconds <= 0) return const <int>[];

    final frameN = rate * frameMs ~/ 1000;
    var size = 256;
    while (size * 2 <= frameN) {
      size *= 2;
    }
    final fft = Fft(size);
    final window = Float64List(size);
    for (var i = 0; i < size; i++) {
      window[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / (size - 1));
    }
    final binHz = rate / size;
    final lo = (bandLowHz / binHz).ceil();
    final hi = math.min((bandHighHz / binHz).floor(), size ~/ 2 - 2);
    final first = math.max(1, (30 / binHz).ceil()); // under 30 Hz is rumble
    final re = Float64List(size);
    final im = Float64List(size);

    final framesPerSecond = 1000 ~/ frameMs;
    final out = List<int>.filled(seconds, 0);
    for (var s = 0; s < seconds; s++) {
      var sum = 0.0;
      for (var f = 0; f < framesPerSecond; f++) {
        final start = s * rate + f * frameN;
        if (start + size > pcm.length) break;
        sum += _frame(pcm, start, size, window, fft, re, im, first, lo, hi);
      }
      out[s] = (100 * sum / framesPerSecond).round().clamp(0, 100);
    }
    return out;
  }

  /// The score of one frame, 0..1.
  static double _frame(Int16List pcm, int start, int size, Float64List window, Fft fft,
      Float64List re, Float64List im, int first, int lo, int hi) {
    var sq = 0.0;
    for (var i = 0; i < size; i++) {
      final v = pcm[start + i] / 32768.0;
      sq += v * v;
      re[i] = v * window[i];
      im[i] = 0.0;
    }
    if (math.sqrt(sq / size) < silenceRms) return 0.0;
    fft.transform(re, im);

    var total = 0.0;
    var band = 0.0;
    final power = Float64List(hi - lo + 1);
    for (var k = first; k < size ~/ 2; k++) {
      final p = re[k] * re[k] + im[k] * im[k];
      total += p;
      if (k >= lo && k <= hi) {
        band += p;
        power[k - lo] = p;
      }
    }
    if (total <= 1e-18 || band <= 0) return 0.0;

    final ratio = band / total;
    // Flatness of the band: geometric over arithmetic mean of the bin powers.
    final floor = band / power.length * 1e-6;
    var logSum = 0.0;
    for (final p in power) {
      logSum += math.log(p + floor);
    }
    final flatness = math.exp(logSum / power.length) / (band / power.length + floor);

    final a = ((ratio - ratioFloor) / (ratioFull - ratioFloor)).clamp(0.0, 1.0);
    final b = ((flatFloor - flatness) / (flatFloor - flatFull)).clamp(0.0, 1.0);
    return a * b;
  }
}
