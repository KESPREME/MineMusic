import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/audio_analyzer.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';

/// AM4-B: the analyser records whether a song stops dead (a hard ending) and a per-second vocal
/// curve. Hard ending = loud right up to the end of the music, no closing fade, and the level
/// falls more than 20 dB within 100 ms there.
const int _rate = AudioAnalyzer.sampleRate;

final math.Random _rng = math.Random(11);

/// [seconds] of loud material: a 110 Hz + 440 Hz pair and noise, amplitude about 0.35.
Float64List _music(double seconds) {
  final n = (seconds * _rate).round();
  final x = Float64List(n);
  for (var i = 0; i < n; i++) {
    final t = i / _rate;
    x[i] = 0.2 * math.sin(2 * math.pi * 110 * t) +
        0.12 * math.sin(2 * math.pi * 440 * t) +
        0.05 * (_rng.nextDouble() * 2 - 1);
  }
  return x;
}

Int16List _pcm(List<Float64List> parts) {
  final total = parts.fold<int>(0, (a, p) => a + p.length);
  final out = Int16List(total);
  var at = 0;
  for (final p in parts) {
    for (var i = 0; i < p.length; i++) {
      out[at++] = (p[i].clamp(-1.0, 1.0) * 32767).round();
    }
  }
  return out;
}

Float64List _gap(double seconds) => Float64List((seconds * _rate).round());

TrackAnalysis _analyse(Int16List pcm) => AudioAnalyzer.analyze(pcm,
    trackId: 't', durationMs: (pcm.length * 1000 / _rate).round());

void main() {
  test('music that stops dead and is followed by silence is a hard ending', () {
    final a = _analyse(_pcm([_music(30), _gap(2)]));
    expect(a.hardEnd, isTrue);
    expect(a.contentEndMs, inInclusiveRange(30000, 30100));
  });

  test('music that runs to the last sample of the file is a hard ending too', () {
    expect(_analyse(_pcm([_music(30)])).hardEnd, isTrue);
  });

  test('a fade-out is not: the closing decay is the song ending, not a cut', () {
    final n = (6 * _rate).round();
    final fade = _music(6);
    for (var i = 0; i < n; i++) {
      fade[i] *= math.pow(10, -60.0 * i / n / 20);
    }
    final a = _analyse(_pcm([_music(24), fade, _gap(2)]));
    expect(a.outroStartMs, greaterThan(0));
    expect(a.hardEnd, isFalse);
  });

  test('a one-second decay that ends well under the loud level is not a cut either', () {
    final n = (1.5 * _rate).round();
    final tail = _music(1.5);
    for (var i = 0; i < n; i++) {
      tail[i] *= math.pow(10, -45.0 * i / n / 20);
    }
    final a = _analyse(_pcm([_music(28), tail, _gap(2)]));
    expect(a.hardEnd, isFalse);
  });

  test('a cut into a quiet tail still counts: 20 dB gone within 100 ms', () {
    final tail = _music(3);
    for (var i = 0; i < tail.length; i++) {
      tail[i] *= 0.01 * math.exp(-i / _rate / 0.8);
    }
    final a = _analyse(_pcm([_music(26), tail, _gap(1)]));
    expect(a.hardEnd, isTrue);
  });

  test('a song fading in the second before its end is not a hard ending', () {
    final n = (3 * _rate).round();
    final x = _music(3);
    for (var i = 0; i < n; i++) {
      x[i] *= 1.0 - 0.9 * i / n; // 20 dB down over the last 3 s, then cut
    }
    final a = _analyse(_pcm([_music(27), x, _gap(2)]));
    expect(a.hardEnd, isFalse, reason: 'the level before the cut is already 20 dB under the body');
  });

  test('the analysis carries a vocal curve of whole seconds and survives JSON', () {
    final a = _analyse(_pcm([_music(30), _gap(2)]));
    expect(a.vocal.length, 32);
    final back = TrackAnalysis.decode(a.encode())!;
    expect(back.hardEnd, isTrue);
    expect(back.vocal.length, 32);
  });
}
