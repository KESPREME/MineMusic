import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/utils/color_utils.dart';
import 'package:palette_generator/palette_generator.dart';

/// The accent is taken from the cover and the backdrop is washed in it, so a
/// mark drawn in the raw accent can vanish. [ColorUtils.readableOn] keeps the
/// hue and lifts it until it can be seen.
void main() {
  PaletteGenerator palette(Color c) =>
      PaletteGenerator.fromColors([PaletteColor(c, 100)]);

  test('contrast is the WCAG ratio', () {
    expect(ColorUtils.contrastRatio(Colors.white, Colors.black),
        closeTo(21, 0.01));
    expect(ColorUtils.contrastRatio(Colors.red, Colors.red), 1);
  });

  test('a red accent on a red cover is lifted to 3:1, hue kept', () {
    for (final cover in const [
      Color(0xFFB3121B),
      Color(0xFF7A1F2B),
      Color(0xFF1B5E20),
      Color(0xFF0D47A1),
      Color(0xFF8D6E2F),
    ]) {
      final accent = ColorUtils.getVibrantAccent(palette(cover));
      final backdrop = ColorUtils.playerBackdrop(palette(cover), accent);
      final readable = ColorUtils.readableOn(accent, backdrop);
      expect(ColorUtils.contrastRatio(readable, backdrop),
          greaterThanOrEqualTo(3),
          reason: '$cover');
      expect(HSVColor.fromColor(readable).hue,
          closeTo(HSVColor.fromColor(accent).hue, 2),
          reason: 'same hue for $cover');
    }
  });

  test('an accent that already reads is left alone', () {
    const accent = Color(0xFFFFC107);
    expect(ColorUtils.readableOn(accent, const Color(0xFF101010)), accent);
  });

  test('on a backdrop too light for any tint it is white', () {
    expect(ColorUtils.readableOn(Colors.red, const Color(0xFFDDDDDD), ratio: 7),
        Colors.white);
  });
}
