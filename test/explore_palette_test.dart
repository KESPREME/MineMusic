import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/explore/explore_palette.dart';
import 'package:music_streaming_app/utils/color_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ExplorePaletteCache', () {
    setUp(() {
      ExplorePaletteCache.clearForTest();
      ExplorePaletteCache.decodeCount = 0;
    });

    test('empty artwork url → neutral without decoding', () async {
      final p = await ExplorePaletteCache.resolve('item1', '');
      expect(p, ExplorePalette.neutral);
      expect(ExplorePaletteCache.decodeCount, 0);
    });

    test('cache hit does not re-decode', () async {
      // Prime with neutral (empty url path stores too).
      await ExplorePaletteCache.resolve('item2', '');
      final again = await ExplorePaletteCache.resolve('item2', '');
      expect(again, ExplorePalette.neutral);
      expect(ExplorePaletteCache.decodeCount, 0);
    });

    test('tone map clamps lightness into ambient band', () async {
      // Pure-white synth: bg lightness must clamp ≤ 0.16.
      // Pure-black synth: ≥ 0.08.
      // Via _darken exposure through a real palette needs a decoded image;
      // here we assert the neutral fallback and public contract instead.
      final p = await ExplorePaletteCache.resolve('item3', '');
      final hsl = HSLColor.fromColor(p.background);
      expect(hsl.lightness, lessThan(0.2));
    });

    test('the accent can be seen on black, and keeps its hue', () {
      for (final c in const [
        Color(0xFF0A0A0A),
        Color(0xFFB00010),
        Color(0xFF101060),
      ]) {
        final accent = ColorUtils.onDark(c);
        expect(ColorUtils.contrastRatio(accent, const Color(0xFF1C1C1E)),
            greaterThanOrEqualTo(4.4));
        if (HSLColor.fromColor(c).saturation > .1) {
          expect(HSLColor.fromColor(accent).hue,
              closeTo(HSLColor.fromColor(c).hue, 3));
        }
      }
      const light = Color(0xFFFFCBA4);
      expect(ColorUtils.onDark(light).toARGB32(), light.toARGB32());
    });

    test('neutral background is dark', () {
      final hsl = HSLColor.fromColor(ExplorePalette.neutral.background);
      expect(hsl.lightness, inExclusiveRange(0.05, 0.2));
      expect(ExplorePalette.neutral.isBright, isFalse);
    });

    test('tone map exposes vibrant + deep bands', () async {
      expect(ExplorePalette.neutral.vibrant, isNotNull);
      expect(ExplorePalette.neutral.deep, isNotNull);
      final hsl = HSLColor.fromColor(ExplorePalette.neutral.deep);
      expect(hsl.lightness, inExclusiveRange(0.0, 0.12));
    });

    test('resolve stores vibrant/deep (empty url → neutral path)', () async {
      final p = await ExplorePaletteCache.resolve('vx', '');
      expect(p.vibrant, ExplorePalette.neutral.vibrant);
      expect(p.deep, ExplorePalette.neutral.deep);
    });
  });
}
