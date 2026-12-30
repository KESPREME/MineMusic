import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_tone.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

void main() {
  test('a second line is quieter than the first and still readable', () {
    final random = math.Random(7);
    var stepped = 0;
    for (var i = 0; i < 200; i++) {
      final seed = Color(0xFF000000 | random.nextInt(0x1000000));
      for (final brightness in Brightness.values) {
        final s = schemeFromSeed(seed, brightness);
        for (final (fill, ink) in [
          (s.primaryContainer, s.onPrimaryContainer),
          (s.secondaryContainer, s.onSecondaryContainer),
        ]) {
          final quiet = m3QuietOn(fill, ink);
          expect(_contrast(quiet, fill), greaterThanOrEqualTo(4.5),
              reason: '$seed $brightness');
          if (quiet != ink) stepped++;
        }
      }
    }
    expect(stepped, greaterThan(700), reason: 'nearly always a step');
  });

  test('only pure black outlines what floats', () {
    for (final brightness in Brightness.values) {
      final s = schemeFromSeed(M3Color.fallbackSeed, brightness);
      expect(m3FloatingEdge(s), BorderSide.none);
    }
    final black = blackScheme(
        schemeFromSeed(M3Color.fallbackSeed, Brightness.dark));
    expect(m3FloatingEdge(black).width, 1);
    expect(m3FloatingEdge(black).color,
        black.outlineVariant.withValues(alpha: 0.28));
  });
}
