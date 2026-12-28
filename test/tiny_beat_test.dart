import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/tiny_beat.dart';
import 'package:music_streaming_app/services/transition/tiny_beat_net.dart';

int _floorDiv(int a, int b) => (a / b).floor();

/// Beats every [gap] frames as sharp peaks; every other one [weak], every fourth a bar line.
TinyBeatActivations _pulse({required int gap, required int beats, double strong = 0.9, double? weak}) {
  final n = gap * (beats + 1);
  final beat = Float32List(n)..fillRange(0, n, 0.02);
  final down = Float32List(n)..fillRange(0, n, 0.02);
  final vocal = Float32List(n);
  for (var k = 0; k < beats; k++) {
    beat[(k + 1) * gap - 1] = k.isOdd && weak != null ? weak : strong;
    if (k % (weak != null ? 8 : 4) == 0) down[(k + 1) * gap - 1] = 0.85;
  }
  return TinyBeatActivations(beat, down, vocal);
}

void main() {
  test('the net gives the numbers the trainer gave', () {
    // Noise bursts every 5512 samples from an integer generator, so both sides hear the same.
    final pcm = Int16List(11025 * 20);
    var s = 1;
    for (var i = 0; i < pcm.length; i++) {
      s = (s * 1103515245 + 12345) & 0x7fffffff;
      final noise = (s >> 16) % 2001 - 1000;
      final k = i % 5512;
      final loud = (i ~/ 5512) % 4 == 0 ? 12000 : 7000;
      pcm[i] = _floorDiv(noise, 20) +
          _floorDiv(_floorDiv(loud * noise, 1000) * math.max(0, 600 - k), 600);
    }
    final a = TinyBeatNet.run(pcm)!;
    expect(a.frames, 858);
    const frames = [106, 192, 278, 343, 429, 515, 601, 666, 752];
    const beat = [0.8685, 0.8267, 0.843, 0.8509, 0.8691, 0.8547, 0.8309, 0.834, 0.8154];
    const down = [0.852, 0.8059, 0.8205, 0.8266, 0.8437, 0.833, 0.8073, 0.8036, 0.7894];
    for (var i = 0; i < frames.length; i++) {
      expect(a.beat[frames[i]], closeTo(beat[i], 0.01));
      expect(a.downbeat[frames[i]], closeTo(down[i], 0.01));
      expect(a.vocal[frames[i]], lessThan(0.05));
    }
  });

  test('an even pulse is locked, bars included', () {
    final g = TinyBeat.grid(_pulse(gap: 22, beats: 160))!;
    expect(g.bpm, closeTo(60 * TinyBeatNet.framesPerSecond / 22, 0.5));
    expect(g.beatsPerBar, 4);
    expect(g.downbeatsMs.length, closeTo(40, 1));
    expect(g.confidence, greaterThan(0.55));
  });

  test('a slow song counted at double speed is halved', () {
    final g = TinyBeat.grid(_pulse(gap: 16, beats: 200, weak: 0.55))!;
    expect(g.bpm, closeTo(60 * TinyBeatNet.framesPerSecond / 32, 1));
  });

  test('a fast song with even beats is not halved', () {
    final g = TinyBeat.grid(_pulse(gap: 16, beats: 200))!;
    expect(g.bpm, closeTo(60 * TinyBeatNet.framesPerSecond / 16, 1));
  });

  test('silence has no grid', () {
    final flat = Float32List(3000)..fillRange(0, 3000, 0.5);
    expect(TinyBeat.grid(TinyBeatActivations(flat, flat, flat)), isNull);
  });

  test('sung seconds are shares of 100', () {
    final v = Float32List(200)..fillRange(0, 90, 0.8);
    expect(TinyBeat.vocalSeconds(TinyBeatActivations(Float32List(200), Float32List(200), v), 6), [80, 80, 5, 0, 0, 0]
        .map((e) => anyOf(e, inInclusiveRange(e - 5, e + 6)))
        .toList());
  });
}
