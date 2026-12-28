// lib/services/transition/tiny_beat.dart
//
// TinyBeat: a song's beats, bar lines and tempo from the activations of the small network in
// tiny_beat_net.dart, and how far they can be trusted.
//
//   1. PERIOD   the autocorrelation of the beat activation proposes four tempos
//   2. BEATS    for each, dynamic programming finds the best chain of beats (the evidence at every
//               beat, less a penalty for a gap that is not the period); the best chain wins, which
//               also settles the octave: a beat with no evidence costs. A chain whose every other beat
//               is weak is counted at double speed and is halved
//   3. BARS     Viterbi over the position in the bar, in 4/4 and in 3/4: a slip of the count is
//               allowed but expensive
//   4. TIMES    each beat goes to the peak between frames and then to a line through its 16
//               neighbours: a frame is 23 ms, a DJ needs a few
//   5. TRUST    see [_confidence]

import 'dart:math' as math;
import 'dart:typed_data';

import 'tiny_beat_net.dart';

class TinyBeatGrid {
  const TinyBeatGrid({
    required this.bpm,
    required this.confidence,
    required this.beatsMs,
    required this.downbeatsMs,
    required this.beatsPerBar,
  });
  final double bpm;

  /// 0..1; from 0.55 the planner locks songs to each other on this grid.
  final double confidence;
  final List<int> beatsMs;
  final List<int> downbeatsMs;
  final int beatsPerBar;
}

class TinyBeat {
  const TinyBeat._();

  static const double _beatBias = -0.4;
  static const double _barBias = 0;
  static const double _steadiness = 60;
  static const double _slip = 8;
  static const double _threeFour = 2;
  /// Beats must stand out from what is halfway between them: silence has none.
  static const double _pulse = 0.1;
  /// Log-odds between the strong and the weak beats of a chain counted at double speed.
  static const double _weak = 0.6;
  static const double _halveFromBpm = 104;
  /// Trust is read in stretches of this many beats: a whole song is never as even as its parts.
  static const int _stretch = 64;
  static const double _minBpm = 52, _maxBpm = 210;

  /// The grid in [a], or null when there is none to find (under 8 beats).
  static TinyBeatGrid? grid(TinyBeatActivations a) {
    final n = a.frames;
    if (n < TinyBeatNet.framesPerSecond * 8) return null;
    final e = Float64List(n);
    for (var i = 0; i < n; i++) {
      e[i] = (_logit(a.beat[i]) - _beatBias).clamp(-3.0, 4.0);
    }
    (double, List<int>)? best;
    for (final period in _periods(a.beat)) {
      var chain = _chain(e, period);
      if (chain.$2.length > 8) {
        final gaps = <double>[
          for (var i = chain.$2.length ~/ 8 + 1; i < chain.$2.length; i++)
            (chain.$2[i] - chain.$2[i - 1]).toDouble(),
        ];
        chain = _chain(e, _median(gaps));
      }
      if (best == null || chain.$1 > best.$1) best = chain;
    }
    var beats = best?.$2 ?? const <int>[];
    if (beats.length < 8) return null;

    double near(Float32List v, int f) {
      var m = 0.0;
      for (var i = math.max(0, f - 1); i <= math.min(n - 1, f + 1); i++) {
        if (v[i] > m) m = v[i];
      }
      return m;
    }

    final gap = _median(<double>[for (var i = 1; i < beats.length; i++) (beats[i] - beats[i - 1]).toDouble()]);
    if (60 * TinyBeatNet.framesPerSecond / gap > _halveFromBpm) {
      final x = <double>[for (final f in beats) _logit(near(a.beat, f))];
      final contrast = <double>[
        for (var i = 0; i + 16 <= x.length; i += 16)
          (_mean(<double>[for (var j = i; j < i + 16; j += 2) x[j] - x[j + 1]])).abs(),
      ];
      if (contrast.isNotEmpty && _median(contrast) > _weak) {
        final half = _chain(e, 2 * gap).$2;
        if (half.length > 8) beats = half;
      }
    }

    final strength = _mean(<double>[for (final f in beats) near(a.beat, f)]);
    final between = _mean(<double>[
      for (var i = 1; i < beats.length; i++) near(a.beat, (beats[i - 1] + beats[i]) ~/ 2),
    ]);
    if (strength - between < _pulse) return null;

    final bar = <double>[for (final f in beats) near(a.downbeat, f)];
    final (meter, phase) = _bars(<double>[for (final p in bar) (_logit(p) - _barBias).clamp(-3.0, 5.0)]);
    final times = _refine(beats, a.beat);

    final gaps = <double>[for (var i = 1; i < times.length; i++) times[i] - times[i - 1]];
    final local = <double>[
      for (var i = 0; i < gaps.length; i++)
        _median(gaps.sublist(math.max(0, i - 8), math.min(gaps.length, i + 8))),
    ];
    final typical = _median(List<double>.of(local));
    int ms(double f) => (TinyBeatNet.frameTime(f) * 1000).round();
    final parts = math.max(1, beats.length ~/ _stretch);
    final trust = _mean(<double>[
      for (var k = 0; k < parts; k++)
        () {
          final from = k * _stretch;
          final to = k == parts - 1 ? beats.length : from + _stretch;
          final last = math.min(to, gaps.length);
          final middle = _median(gaps.sublist(from, last));
          return _confidence(
            beat: _mean(<double>[for (var i = from; i < to; i++) near(a.beat, beats[i])]),
            between: _mean(<double>[
              for (var i = from; i < last; i++) near(a.beat, (beats[i] + beats[i + 1]) ~/ 2),
            ]),
            barLine: _mean(<double>[
              for (var i = from; i < to; i++)
                if (phase[i] == 0) bar[i],
            ]),
            otherBeats: _mean(<double>[
              for (var i = from; i < to; i++)
                if (phase[i] != 0) bar[i],
            ]),
            even: _mean(<double>[
              for (var i = from; i < last; i++) (beats[i + 1] - beats[i] - local[i]).abs() <= 1.6 ? 1 : 0,
            ]),
            oneTempo: _mean(<double>[
              for (var i = from; i < last; i++) (local[i] - middle).abs() < 0.03 * middle ? 1 : 0,
            ]),
            slips: _mean(<double>[
              for (var i = from; i < last; i++) (phase[i + 1] - phase[i]) % meter != 1 ? 1 : 0,
            ]),
            threeFour: meter == 3,
          );
        }(),
    ]);
    return TinyBeatGrid(
      bpm: 60 * TinyBeatNet.framesPerSecond / typical,
      confidence: trust,
      beatsMs: <int>[for (final t in times) ms(t)],
      downbeatsMs: <int>[
        for (var i = 0; i < times.length; i++)
          if (phase[i] == 0) ms(times[i]),
      ],
      beatsPerBar: meter,
    );
  }

  /// How likely the bar lines of one stretch are right, from what the grid says about itself: a logistic fit on 698
  /// songs whose beats people had marked (tool/tiny_beat/calibrate.py), less [_margin], so that the
  /// planner's 0.55 is a 60 % chance or better.
  static double _confidence({
    required double beat,
    required double between,
    required double barLine,
    required double otherBeats,
    required double even,
    required double oneTempo,
    required double slips,
    required bool threeFour,
  }) {
    final z = -28.204 +
        3.071 * beat +
        7.84 * barLine -
        4.304 * otherBeats +
        19.397 * even +
        3.483 * oneTempo -
        354.3 * math.min(slips, 0.1) +
        (threeFour ? 2.51 : 0) -
        3.292 * between;
    return (1 / (1 + math.exp(-z)) - _margin).clamp(0.0, 1.0);
  }

  static const double _margin = 0.05;

  /// How much of each of the first [seconds] seconds is sung, 0 to 100.
  static List<int> vocalSeconds(TinyBeatActivations a, int seconds) {
    final sum = Float64List(seconds);
    final count = Int32List(seconds);
    for (var f = 0; f < a.frames; f++) {
      final s = TinyBeatNet.frameTime(f.toDouble()).floor();
      if (s >= seconds) break;
      sum[s] += a.vocal[f];
      count[s]++;
    }
    return <int>[for (var s = 0; s < seconds; s++) count[s] == 0 ? 0 : (100 * sum[s] / count[s]).round()];
  }

  static double _logit(double p) {
    final q = p.clamp(1e-4, 1 - 1e-4);
    return math.log(q / (1 - q));
  }

  /// Four candidate periods (frames), strongest first, no two within 12 % of each other.
  static List<double> _periods(Float32List b) {
    final n = b.length;
    final mean = _mean(b);
    final lo = (TinyBeatNet.framesPerSecond * 60 / _maxBpm).floor();
    final hi = (TinyBeatNet.framesPerSecond * 60 / _minBpm).floor();
    final last = math.min(n - 1, 4 * hi + 2);
    final ac = Float64List(last + 1);
    for (var l = lo - 1; l <= last; l++) {
      var s = 0.0;
      for (var i = 0; i + l < n; i++) {
        s += (b[i] - mean) * (b[i + l] - mean);
      }
      ac[l] = s / (n - l + 1);
    }
    final score = <double>[
      for (var l = lo; l <= hi; l++)
        () {
          var s = 0.0;
          for (final (k, w) in const <(int, double)>[(1, 1.0), (2, 0.8), (4, 0.6)]) {
            final c = k * l;
            if (c + 2 >= n) continue;
            s += w * math.max(ac[c - 1], math.max(ac[c], c + 1 <= last ? ac[c + 1] : ac[c]));
          }
          return s;
        }(),
    ];
    final out = <double>[];
    for (var k = 0; k < 4; k++) {
      var top = 0;
      for (var i = 1; i < score.length; i++) {
        if (score[i] > score[top]) top = i;
      }
      final period = (lo + top).toDouble();
      out.add(period);
      for (var i = 0; i < score.length; i++) {
        if (math.log((lo + i) / period).abs() < 0.12) score[i] = double.negativeInfinity;
      }
    }
    return out;
  }

  /// The best chain of beats about [period] frames apart: its score and its frames.
  static (double, List<int>) _chain(Float64List e, double period) {
    final n = e.length;
    final lo = math.max(1, (period * 0.8).round());
    final hi = math.min(n - 1, (period * 1.25).round());
    final cost = Float64List(hi + 1);
    for (var l = lo; l <= hi; l++) {
      final r = math.log(l / period);
      cost[l] = -_steadiness * r * r;
    }
    final s = Float64List(n);
    final from = Int32List(n)..fillRange(0, n, -1);
    for (var t = 0; t < n; t++) {
      s[t] = t < hi ? e[t] : -1e9;
      if (t < lo) continue;
      var top = double.negativeInfinity;
      var at = -1;
      for (var l = lo; l <= hi && l <= t; l++) {
        final v = s[t - l] + cost[l];
        if (v > top) {
          top = v;
          at = t - l;
        }
      }
      if (top > 0 || t >= hi) {
        s[t] = e[t] + top;
        from[t] = at;
      }
    }
    var end = n - hi;
    for (var t = n - hi; t < n; t++) {
      if (s[t] > s[end]) end = t;
    }
    final path = <int>[];
    for (var t = end; t >= 0; t = from[t]) {
      path.add(t);
    }
    return (s[end], path.reversed.toList());
  }

  /// Beats per bar (4 or 3) and every beat's position in its bar, 0 on the bar line.
  static (int, List<int>) _bars(List<double> evidence) {
    final n = evidence.length;
    (double, int, List<int>)? best;
    for (final meter in const <int>[4, 3]) {
      var s = List<double>.filled(meter, 0);
      final back = List<List<int>>.generate(n, (_) => List<int>.filled(meter, 0));
      for (var i = 0; i < n; i++) {
        var top = 0;
        for (var m = 1; m < meter; m++) {
          if (s[m] > s[top]) top = m;
        }
        final next = List<double>.filled(meter, 0);
        for (var m = 0; m < meter; m++) {
          var q = (m - 1 + meter) % meter;
          var v = s[q];
          if (s[top] - _slip > v) {
            v = s[top] - _slip;
            q = top;
          }
          next[m] = v + (m == 0 ? evidence[i] : 0);
          back[i][m] = q;
        }
        s = next;
      }
      var m = 0;
      for (var k = 1; k < meter; k++) {
        if (s[k] > s[m]) m = k;
      }
      final score = s[m] - (meter == 3 ? _threeFour : 0);
      if (best != null && score <= best.$1) continue;
      final phase = List<int>.filled(n, 0);
      for (var i = n - 1; i >= 0; i--) {
        phase[i] = m;
        m = back[i][m];
      }
      best = (score, meter, phase);
    }
    return (best!.$2, best.$3);
  }

  /// Beat times in fractional frames.
  static List<double> _refine(List<int> beats, Float32List b) {
    final n = b.length;
    final t = <double>[
      for (final f in beats)
        () {
          final c = f.clamp(1, n - 2);
          var j = c - 1;
          for (var i = c; i <= c + 1; i++) {
            if (b[i] > b[j]) j = i;
          }
          j = j.clamp(1, n - 2);
          final q = b[j - 1] - 2 * b[j] + b[j + 1];
          return j + (q.abs() < 1e-9 ? 0.0 : (0.5 * (b[j - 1] - b[j + 1]) / q).clamp(-0.5, 0.5));
        }(),
    ];
    return <double>[
      for (var i = 0; i < t.length; i++)
        () {
          var k = <int>[for (var j = math.max(0, i - 8); j < math.min(t.length, i + 9); j++) j];
          var (a, c) = _line(k, t);
          for (var pass = 0; pass < 1; pass++) {
            final off = <double>[for (final j in k) (t[j] - (a + c * j)).abs()];
            final limit = math.max(1.0, 2 * _median(List<double>.of(off)));
            final keep = <int>[
              for (var j = 0; j < k.length; j++)
                if (off[j] <= limit) k[j],
            ];
            if (keep.length == k.length || keep.length < 6) break;
            k = keep;
            (a, c) = _line(k, t);
          }
          final v = a + c * i;
          return (v - t[i]).abs() < 2.5 ? v : t[i];
        }(),
    ];
  }

  /// Least squares t[k] = a + c * k.
  static (double, double) _line(List<int> k, List<double> t) {
    var sk = 0.0, st = 0.0;
    for (final j in k) {
      sk += j;
      st += t[j];
    }
    final mk = sk / k.length, mt = st / k.length;
    var num = 0.0, den = 0.0;
    for (final j in k) {
      num += (j - mk) * (t[j] - mt);
      den += (j - mk) * (j - mk);
    }
    final c = den == 0 ? 0.0 : num / den;
    return (mt - c * mk, c);
  }

  static double _mean(List<num> v) {
    if (v.isEmpty) return 0;
    var s = 0.0;
    for (final x in v) {
      s += x;
    }
    return s / v.length;
  }

  static double _median(List<double> v) {
    if (v.isEmpty) return 0;
    v.sort();
    final m = v.length ~/ 2;
    return v.length.isOdd ? v[m] : (v[m - 1] + v[m]) / 2;
  }
}
