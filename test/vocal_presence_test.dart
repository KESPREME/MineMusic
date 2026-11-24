import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/vocal_presence.dart';

/// The vocal-presence heuristic (AM4-B), on signals built here.
///
/// What this can and cannot show. A sung note is a harmonic series with formant peaks, so its
/// energy sits in 300-3400 Hz and is tonal. Drums are a 60 Hz thump, broadband noise bursts and
/// hats: low in that band or flat inside it. The heuristic separates those two. It does NOT know
/// a voice from any other sustained mid-band instrument: an organ chord or a lead guitar scores as
/// vocal too (the last group below pins that limit, so nobody mistakes the score for a detector).
/// It was not run on real recordings.
const int _rate = 11025;

final math.Random _rng = math.Random(7);

Int16List _pcm(Float64List x) {
  final out = Int16List(x.length);
  for (var i = 0; i < x.length; i++) {
    out[i] = (x[i].clamp(-1.0, 1.0) * 32767).round();
  }
  return out;
}

/// Sung notes: 400 ms on, 100 ms of breath, five pitches, 5.5 Hz vibrato of +-0.3 semitone,
/// harmonics shaped by three formants (600, 1400 and 2600 Hz).
Float64List _sung(double seconds, {double amp = 0.3}) {
  final n = (seconds * _rate).round();
  final x = Float64List(n);
  const pitches = <double>[196, 220, 247, 262, 294];
  var phase = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _rate;
    final note = (t / 0.5).floor();
    final into = t - note * 0.5;
    if (into > 0.4) continue;
    final f0 = pitches[note % pitches.length] * math.pow(2, 0.3 * math.sin(2 * math.pi * 5.5 * t) / 12);
    phase += 2 * math.pi * f0 / _rate;
    var s = 0.0;
    for (var h = 1; h * f0 < 5000; h++) {
      final f = h * f0;
      var formant = 0.15;
      for (final (centre, width) in const <(double, double)>[(600, 250), (1400, 350), (2600, 450)]) {
        formant += math.exp(-0.5 * math.pow((f - centre) / width, 2));
      }
      s += formant / h * math.sin(h * phase);
    }
    final env = math.min(1.0, into / 0.03) * math.min(1.0, (0.4 - into) / 0.04);
    x[i] = amp * env * s / 3;
  }
  return x;
}

/// A drum loop at 120 BPM: kick (60 Hz, 100 ms) on every beat, snare (noise + 190 Hz) on 2 and 4,
/// closed hats (noise through a first difference, 40 ms) on every eighth.
Float64List _drums(double seconds) {
  final n = (seconds * _rate).round();
  final x = Float64List(n);
  double noise() => _rng.nextDouble() * 2 - 1;
  var prev = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _rate;
    final beat = (t / 0.5).floor();
    final inBeat = t - beat * 0.5;
    var s = 0.0;
    s += 0.7 * math.sin(2 * math.pi * 60 * inBeat) * math.exp(-inBeat / 0.035);
    if (beat.isOdd) {
      s += 0.5 * noise() * math.exp(-inBeat / 0.06) + 0.3 * math.sin(2 * math.pi * 190 * inBeat) * math.exp(-inBeat / 0.05);
    }
    final inEighth = t - (t / 0.25).floor() * 0.25;
    final w = noise();
    s += 0.25 * (w - prev) * math.exp(-inEighth / 0.02);
    prev = w;
    x[i] = s * 0.5;
  }
  return x;
}

double _mean(List<int> v, [int from = 0, int? to]) {
  final end = to ?? v.length;
  if (end <= from) return 0;
  var s = 0;
  for (var i = from; i < end; i++) {
    s += v[i];
  }
  return s / (end - from);
}

void main() {
  group('vocal curve on synthetic signals', () {
    test('sung notes read as vocal: a one-second mean over 70 on every second', () {
      final curve = VocalPresence.curve(_pcm(_sung(12)), _rate);
      expect(curve.length, 12);
      for (var s = 0; s < curve.length; s++) {
        expect(curve[s], greaterThan(70), reason: 'second $s: $curve');
      }
    });

    test('drums alone do not: under 25 on every second', () {
      final curve = VocalPresence.curve(_pcm(_drums(12)), _rate);
      for (var s = 0; s < curve.length; s++) {
        expect(curve[s], lessThan(25), reason: 'second $s: $curve');
      }
    });

    test('sung notes over drums still read as vocal (over 55) and are far above the drums alone', () {
      final voice = _sung(12);
      final kit = _drums(12);
      final both = Float64List(voice.length);
      for (var i = 0; i < both.length; i++) {
        both[i] = 0.5 * voice[i] + 0.5 * kit[i];
      }
      final curve = VocalPresence.curve(_pcm(both), _rate);
      final alone = VocalPresence.curve(_pcm(kit), _rate);
      expect(_mean(curve), greaterThan(55), reason: '$curve');
      expect(_mean(curve), greaterThan(_mean(alone) + 30));
    });

    test('silence, a bass tone and white noise score low (under 20)', () {
      final silence = VocalPresence.curve(Int16List(_rate * 4), _rate);
      expect(silence, everyElement(0));
      final bass = Float64List(_rate * 4);
      for (var i = 0; i < bass.length; i++) {
        bass[i] = 0.5 * math.sin(2 * math.pi * 80 * i / _rate);
      }
      expect(_mean(VocalPresence.curve(_pcm(bass), _rate)), lessThan(20));
      final white = Float64List(_rate * 4);
      for (var i = 0; i < white.length; i++) {
        white[i] = 0.3 * (_rng.nextDouble() * 2 - 1);
      }
      expect(_mean(VocalPresence.curve(_pcm(white), _rate)), lessThan(20));
    });

    test('the curve has one entry per whole second and values in 0..100', () {
      final curve = VocalPresence.curve(_pcm(_sung(7.6)), _rate);
      expect(curve.length, 7);
      expect(curve.every((v) => v >= 0 && v <= 100), isTrue);
      expect(VocalPresence.curve(Int16List(100), _rate), isEmpty);
    });

    test('sung then drums: the curve follows the change', () {
      final voice = _sung(6), kit = _drums(6);
      final x = Float64List(voice.length + kit.length)
        ..setRange(0, voice.length, voice)
        ..setRange(voice.length, voice.length + kit.length, kit);
      final curve = VocalPresence.curve(_pcm(x), _rate);
      expect(_mean(curve, 0, 6), greaterThan(70));
      expect(_mean(curve, 6, 12), lessThan(25));
    });
  });

  group('THE LIMITS (documented, not fixed)', () {
    test('a sustained mid-band instrument scores as vocal too: it is a band-and-tone test, not a voice detector', () {
      // An organ chord: A3 + E4 + A4, harmonics to the 6th.
      final x = Float64List(_rate * 6);
      for (final f0 in const <double>[220, 330, 440]) {
        for (var h = 1; h <= 6; h++) {
          for (var i = 0; i < x.length; i++) {
            x[i] += 0.07 / h * math.sin(2 * math.pi * f0 * h * i / _rate);
          }
        }
      }
      expect(_mean(VocalPresence.curve(_pcm(x), _rate)), greaterThan(60));
    });
  });

  group('density and the last vocal second', () {
    TrackAnalysis song(List<int> vocal, {int from = 0}) => TrackAnalysis(
          trackId: 't',
          durationMs: 60000,
          vocal: vocal,
          vocalFromMs: from,
        );

    test('vocalDense: at least half of the seconds in the window at or over the threshold', () {
      final a = song(<int>[90, 90, 90, 10, 10, 10, 10, 10]);
      expect(a.vocalDense(0, 6000), isTrue); // 3 of 6 is half
      expect(a.vocalDense(0, 8000), isFalse); // 3 of 8
      expect(a.vocalDense(3000, 8000), isFalse);
    });

    test('no curve (a row from before the heuristic, or silence) is never dense', () {
      expect(song(const <int>[]).vocalDense(0, 10000), isFalse);
      expect(song(const <int>[]).lastVocalMs(0, 10000), isNull);
    });

    test('lastVocalMs: the end of the last vocal second inside the window', () {
      final a = song(<int>[90, 90, 10, 10, 90, 10, 10, 10]);
      expect(a.lastVocalMs(0, 8000), 5000);
      expect(a.lastVocalMs(0, 4000), 2000);
      expect(a.lastVocalMs(5000, 8000), isNull);
    });

    test('the curve is anchored at vocalFromMs', () {
      final a = song(<int>[90, 90, 90, 90], from: 20000);
      expect(a.vocalDense(20000, 24000), isTrue);
      expect(a.vocalDense(0, 10000), isFalse);
      expect(a.lastVocalMs(0, 30000), 24000);
    });

    test('JSON: the curve survives a round trip within the quantisation, an old row has none', () {
      final a = song(<int>[0, 3, 50, 99, 100, 17], from: 4000);
      final back = TrackAnalysis.decode(a.encode())!;
      expect(back.vocal.length, 6);
      expect(back.vocalFromMs, 4000);
      for (var i = 0; i < 6; i++) {
        expect((back.vocal[i] - a.vocal[i]).abs(), lessThanOrEqualTo(2), reason: 'second $i');
      }
      final plain = const TrackAnalysis(trackId: 'x', durationMs: 1000);
      expect(plain.encode(), isNot(contains('"vc"')));
      expect(TrackAnalysis.decode(plain.encode())!.vocal, isEmpty);
    });
  });
}
