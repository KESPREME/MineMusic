// lib/services/transition/tiny_beat_net.dart
//
// TinyBeat's network: a small temporal convolution network that hears where the beats, the bar lines
// and the voice of a song are. Pure Dart, no runtime, no download: the weights are a constant in
// tiny_beat_weights.dart (about 40 KB), so it runs on every platform inside the analysis isolate.
//
// IN    a log spectrogram of the 11 025 Hz mono signal: 1024-point frames every 256 samples (43 per
//       second), 41 bands from 32 Hz to 5.2 kHz, and how much each band rose since the last frame
// NET   Conv(82 -> C, 3), ReLU, then 9 residual blocks of [depthwise conv 5, dilation 1, 2, 4 .. 256; ReLU;
//       pointwise conv]; ReLU; Conv(C -> 3, 1). Every output sees about 24 s either side.
// OUT   three probabilities per frame: a beat, a bar line, somebody singing
//
// The features and the arithmetic must match tool/tiny_beat (the trainer) exactly;
// test/tiny_beat_test.dart pins them against numbers the trainer wrote.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'fft.dart';
import 'tiny_beat_weights.dart';

/// Probabilities, one per frame ([TinyBeatNet.frameTime] says when a frame is).
class TinyBeatActivations {
  const TinyBeatActivations(this.beat, this.downbeat, this.vocal);
  final Float32List beat;
  final Float32List downbeat;
  final Float32List vocal;
  int get frames => beat.length;
}

class TinyBeatNet {
  TinyBeatNet._();

  static const int sampleRate = 11025;
  static const int fftSize = 1024;
  static const int hop = 256;
  static const double framesPerSecond = sampleRate / hop;

  /// Band edges in FFT bins (10.8 Hz each): a sixth of an octave, never under one bin.
  static const List<int> bandEdges = <int>[
    3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 15, 17, 19, 21, 24, 27, 30, 34, 38, 43, 48, 54, 61, 68, 76, //
    85, 95, 107, 120, 135, 152, 171, 192, 216, 242, 272, 305, 342, 384, 431, 484,
  ];
  static const int bands = 41;

  /// Seconds at the centre of (fractional) frame [f].
  static double frameTime(double f) => (f * hop + fftSize / 2) / sampleRate;

  /// The activations of [pcm] (mono, 16 bit, [sampleRate]), or null under a second of audio.
  static TinyBeatActivations? run(Int16List pcm) {
    if (pcm.length < sampleRate) return null;
    final x = features(pcm);
    return _forward(x, (pcm.length - fftSize) ~/ hop + 1);
  }

  // -- features ---------------------------------------------------------------------------------

  /// 2 * [bands] rows of frames: each band's log level (its mean over the song taken off, halved),
  /// then each band's rise since the frame before.
  static List<Float32List> features(Int16List pcm) {
    final frames = (pcm.length - fftSize) ~/ hop + 1;
    final rows = List<Float32List>.generate(2 * bands, (_) => Float32List(_padded(frames)));
    final fft = Fft(fftSize);
    final window = Float64List(fftSize);
    for (var i = 0; i < fftSize; i++) {
      window[i] = (0.5 - 0.5 * math.cos(2 * math.pi * i / (fftSize - 1))) / 32768.0;
    }
    final re = Float64List(fftSize);
    final im = Float64List(fftSize);
    // Two real frames per transform (one in the real part, one in the imaginary).
    for (var f = 0; f < frames; f += 2) {
      final two = f + 1 < frames;
      final a = f * hop;
      final b = a + hop;
      for (var i = 0; i < fftSize; i++) {
        re[i] = pcm[a + i] * window[i];
        im[i] = two ? pcm[b + i] * window[i] : 0.0;
      }
      fft.transform(re, im);
      for (var k = 0; k < bands; k++) {
        final lo = bandEdges[k];
        final hi = bandEdges[k + 1];
        var s0 = 0.0;
        var s1 = 0.0;
        for (var j = lo; j < hi; j++) {
          final m = fftSize - j;
          final ar = re[j] + re[m], ai = im[j] - im[m];
          final br = im[j] + im[m], bi = re[m] - re[j];
          s0 += math.sqrt(ar * ar + ai * ai);
          s1 += math.sqrt(br * br + bi * bi);
        }
        rows[k][f] = math.log(1 + 50 * s0 / (hi - lo));
        if (two) rows[k][f + 1] = math.log(1 + 50 * s1 / (hi - lo));
      }
    }
    for (var k = 0; k < bands; k++) {
      final level = rows[k];
      final rise = rows[bands + k];
      var sum = 0.0;
      for (var f = 0; f < frames; f++) {
        sum += level[f];
        if (f > 0) rise[f] = math.max(0.0, level[f] - level[f - 1]);
      }
      final mean = sum / frames;
      for (var f = 0; f < frames; f++) {
        level[f] = (level[f] - mean) * 0.5;
      }
    }
    return rows;
  }

  // -- network ------------------------------------------------------------------------------------

  static int _padded(int n) => (n + 3) & ~3;

  static TinyBeatActivations _forward(List<Float32List> x, int frames) {
    final w = _Weights.instance;
    final c = tinyBeatChannels;
    final h = _conv(x, w.inputKernel, w.inputBias, c, 3, frames);
    h.forEach(_relu);
    final d = List<Float32List>.generate(c, (_) => Float32List(_padded(frames)));
    for (var layer = 0; layer < tinyBeatLayers; layer++) {
      final dilation = 1 << layer;
      for (var k = 0; k < c; k++) {
        _depthwise(h[k], d[k], w.depthwise[layer], 5 * k, w.depthwiseBias[layer][k], dilation, frames);
      }
      final p = _conv(d, w.pointwise[layer], w.pointwiseBias[layer], c, 1, frames);
      for (var k = 0; k < c; k++) {
        _axpy(p[k], h[k], 1);
      }
    }
    h.forEach(_relu);
    final o = _conv(h, w.outputKernel, w.outputBias, 3, 1, frames);
    Float32List sigmoid(Float32List v) {
      final r = Float32List(frames);
      for (var i = 0; i < frames; i++) {
        r[i] = 1 / (1 + math.exp(-v[i]));
      }
      return r;
    }

    return TinyBeatActivations(sigmoid(o[0]), sigmoid(o[1]), sigmoid(o[2]));
  }

  /// y += g * x, four frames at a time (rows are padded to a multiple of four).
  static void _axpy(Float32List x, Float32List y, double g) {
    final a = x.buffer.asFloat32x4List();
    final b = y.buffer.asFloat32x4List();
    final s = Float32x4.splat(g);
    for (var i = 0; i < a.length; i++) {
      b[i] = b[i] + a[i] * s;
    }
  }

  static void _relu(Float32List v) {
    final a = v.buffer.asFloat32x4List();
    final zero = Float32x4.zero();
    for (var i = 0; i < a.length; i++) {
      a[i] = a[i].max(zero);
    }
  }

  /// A full convolution of odd width [width] (1 or 3), zero padded: kernel[out][in][tap].
  static List<Float32List> _conv(
      List<Float32List> x, Float32List kernel, Float32List bias, int outs, int width, int frames) {
    final n = _padded(frames);
    final shifted = <List<Float32List>>[
      for (var tap = 0; tap < width; tap++)
        [for (final row in x) tap - width ~/ 2 == 0 ? row : _shift(row, tap - width ~/ 2, frames)],
    ];
    return List<Float32List>.generate(outs, (o) {
      final y = Float32List(n)..fillRange(0, n, bias[o]);
      for (var i = 0; i < x.length; i++) {
        for (var tap = 0; tap < width; tap++) {
          _axpy(shifted[tap][i], y, kernel[(o * x.length + i) * width + tap]);
        }
      }
      return y;
    });
  }

  /// row[t + by], 0 outside the song.
  static Float32List _shift(Float32List row, int by, int frames) {
    final r = Float32List(row.length);
    for (var t = math.max(0, -by); t < math.min(frames, frames - by); t++) {
      r[t] = row[t + by];
    }
    return r;
  }

  /// y = relu(5-tap dilated convolution of x), zero padded.
  static void _depthwise(
      Float32List x, Float32List y, Float32List k, int at, double bias, int dilation, int frames) {
    y.fillRange(0, y.length, bias);
    for (var tap = 0; tap < 5; tap++) {
      final g = k[at + tap];
      final by = (tap - 2) * dilation;
      final from = math.max(0, -by);
      final to = math.min(frames, frames - by);
      for (var t = from; t < to; t++) {
        y[t] += g * x[t + by];
      }
    }
    _relu(y);
  }
}

/// The weights, unpacked once per isolate: 16-bit integers with one scale per tensor.
class _Weights {
  _Weights._(this._take) {
    const c = tinyBeatChannels;
    inputKernel = _take(c * 2 * TinyBeatNet.bands * 3);
    inputBias = _take(c);
    for (var i = 0; i < tinyBeatLayers; i++) {
      depthwise.add(_take(c * 5));
      depthwiseBias.add(_take(c));
    }
    for (var i = 0; i < tinyBeatLayers; i++) {
      pointwise.add(_take(c * c));
      pointwiseBias.add(_take(c));
    }
    outputKernel = _take(3 * c);
    outputBias = _take(3);
  }

  static final _Weights instance = _load();

  static _Weights _load() {
    final bytes = ByteData.sublistView(base64Decode(tinyBeatWeights));
    var at = 0;
    var tensor = 0;
    return _Weights._((int n) {
      final scale = tinyBeatScales[tensor++];
      final v = Float32List(n);
      for (var i = 0; i < n; i++) {
        v[i] = bytes.getInt16(at, Endian.little) * scale;
        at += 2;
      }
      return v;
    });
  }

  final Float32List Function(int n) _take;
  late final Float32List inputKernel, inputBias, outputKernel, outputBias;
  final List<Float32List> depthwise = <Float32List>[];
  final List<Float32List> depthwiseBias = <Float32List>[];
  final List<Float32List> pointwise = <Float32List>[];
  final List<Float32List> pointwiseBias = <Float32List>[];
}
