// AppFont.style asks google_fonts once per distinct style, not once per build.
//
// `GoogleFonts.plusJakartaSans` is not free: it copies the style twice, scans the
// family's variants for the closest weight, builds a descriptor and two strings
// to ask whether the face is loaded. Home, the player and the sheets call it
// from `build` for every text they draw, and a profile of Home scrolling showed
// `AppFont.style` at 189 of 5143 samples. A TextStyle is immutable, so one answer
// per distinct request is every answer, until the family or the weight setting
// changes.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/theme/app_font.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late bool fetching;
  setUpAll(() {
    // The default family is bundled; nothing here may reach for the network.
    fetching = GoogleFonts.config.allowRuntimeFetching;
    GoogleFonts.config.allowRuntimeFetching = false;
  });
  tearDownAll(() => GoogleFonts.config.allowRuntimeFetching = fetching);
  setUp(AppFont.debugReset);
  tearDown(AppFont.debugReset);

  group('a repeated request', () {
    test('returns the same style and does not ask google_fonts again', () {
      final first = AppFont.style(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: Colors.white,
        height: 1.2,
      );
      expect(AppFont.debugGoogleFontsCalls, 1);

      final second = AppFont.style(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: Colors.white,
        height: 1.2,
      );
      expect(AppFont.debugGoogleFontsCalls, 1,
          reason: 'the second call went to google_fonts again');
      expect(identical(second, first), isTrue);
    });

    test('a request built from equal but separate objects is the same request',
        () {
      // A build makes its colors, lists and base styles fresh every time.
      TextStyle call() => AppFont.style(
            textStyle: const TextStyle(fontSize: 13, color: Color(0xCCFFFFFF)),
            color: Colors.white.withValues(alpha: 0.7),
            letterSpacing: 0.2,
            shadows: [const Shadow(blurRadius: 4, color: Color(0x40000000))],
            fontFeatures: [const FontFeature.tabularFigures()],
          );
      final first = call();
      final second = call();
      expect(AppFont.debugGoogleFontsCalls, 1);
      expect(identical(second, first), isTrue);
    });

    test('equal to what google_fonts returns without the cache', () {
      final cases = <_Args>[
        const _Args(),
        const _Args(fontSize: 14),
        const _Args(fontSize: 14, fontWeight: FontWeight.w600),
        const _Args(fontSize: 12, fontStyle: FontStyle.italic),
        const _Args(
            fontSize: 12, fontWeight: FontWeight.w300, fontStyle: FontStyle.italic),
        const _Args(color: Color(0xFF123456), height: 1.4, letterSpacing: -0.3),
        const _Args(
            textStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const _Args(decoration: TextDecoration.underline, fontWeight: FontWeight.w900),
        const _Args(
          fontSize: 30,
          shadows: [Shadow(blurRadius: 8, color: Color(0x80000000))],
        ),
      ];
      for (final c in cases) {
        final fresh = c.viaGoogleFonts();
        final first = c.viaAppFont();
        final again = c.viaAppFont();
        expect(first, fresh, reason: '$c, first call');
        expect(again, fresh, reason: '$c, answered from the cache');
        expect(identical(again, first), isTrue, reason: '$c');
      }
    });

    test('requests that differ in any one field are different styles', () {
      final base = AppFont.style(fontSize: 14, fontWeight: FontWeight.w500);
      final variants = <TextStyle>[
        AppFont.style(fontSize: 15, fontWeight: FontWeight.w500),
        AppFont.style(fontSize: 14, fontWeight: FontWeight.w600),
        AppFont.style(fontSize: 14, fontWeight: FontWeight.w500, color: Colors.red),
        AppFont.style(fontSize: 14, fontWeight: FontWeight.w500, height: 1.5),
        AppFont.style(fontSize: 14, fontWeight: FontWeight.w500, letterSpacing: 1),
        AppFont.style(
            fontSize: 14, fontWeight: FontWeight.w500, fontStyle: FontStyle.italic),
        AppFont.style(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            decoration: TextDecoration.lineThrough),
        AppFont.style(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            textStyle: const TextStyle(wordSpacing: 3)),
      ];
      for (var i = 0; i < variants.length; i++) {
        expect(variants[i], isNot(base), reason: 'variant $i came back as the base');
      }
      expect(variants.toSet(), hasLength(variants.length));
      expect(AppFont.style(fontSize: 14, fontWeight: FontWeight.w500), base);
    });

    test('a Paint is mutable, so a style that carries one is never remembered',
        () {
      final paint = Paint()..color = const Color(0xFFFF0000);
      final first = AppFont.style(fontSize: 14, foreground: paint);
      paint.color = const Color(0xFF00FF00);
      final second = AppFont.style(fontSize: 14, foreground: paint);
      expect(AppFont.debugGoogleFontsCalls, 2);
      expect(identical(second, first), isFalse);
    });

    test('a list the caller changes afterwards does not change what was cached',
        () {
      final shadows = [const Shadow(blurRadius: 2)];
      final first = AppFont.style(fontSize: 14, shadows: shadows);
      expect(first.shadows, [const Shadow(blurRadius: 2)]);

      shadows[0] = const Shadow(blurRadius: 9);
      final second = AppFont.style(fontSize: 14, shadows: shadows);
      expect(second.shadows, [const Shadow(blurRadius: 9)]);
      expect(first.shadows, [const Shadow(blurRadius: 2)]);

      // The first request, asked again with its own content, still has its own
      // answer.
      final third =
          AppFont.style(fontSize: 14, shadows: [const Shadow(blurRadius: 2)]);
      expect(identical(third, first), isTrue);
    });
  });

  group('the memory', () {
    test('is bounded, oldest out, however many distinct requests come', () {
      // A color animated through AppFont.style is a new request every frame.
      final first = AppFont.style(fontSize: 14, color: const Color(0xFF000001));
      for (var i = 2; i <= AppFont.cacheLimit + 100; i++) {
        AppFont.style(fontSize: 14, color: Color(0xFF000000 + i));
      }
      expect(AppFont.debugCacheSize, AppFont.cacheLimit);

      // The oldest was let go (asked again, it is made again), the newest kept.
      final calls = AppFont.debugGoogleFontsCalls;
      AppFont.style(fontSize: 14, color: const Color(0xFF000000 + AppFont.cacheLimit + 100));
      expect(AppFont.debugGoogleFontsCalls, calls, reason: 'the newest was forgotten');
      final again = AppFont.style(fontSize: 14, color: const Color(0xFF000001));
      expect(AppFont.debugGoogleFontsCalls, calls + 1, reason: 'the oldest was kept');
      expect(again, first, reason: 'made again, it is still the same style');
    });

    test('keeps nothing for a style that carries a Paint', () {
      AppFont.style(fontSize: 14, foreground: Paint());
      expect(AppFont.debugCacheSize, 0);
    });
  });

  group('a change of setting', () {
    test('the weight setting drops what was remembered', () {
      final regular = AppFont.style(fontSize: 14, fontWeight: FontWeight.w400);
      expect(regular.fontWeight, FontWeight.w400);

      AppFont.apply(weightDelta: 1);
      final bolder = AppFont.style(fontSize: 14, fontWeight: FontWeight.w400);
      expect(bolder.fontWeight, FontWeight.w500);
      expect(identical(bolder, regular), isFalse);

      AppFont.apply(weightDelta: -1);
      final lighter = AppFont.style(fontSize: 14, fontWeight: FontWeight.w400);
      expect(lighter.fontWeight, FontWeight.w300);

      AppFont.apply(weightDelta: 0);
      final back = AppFont.style(fontSize: 14, fontWeight: FontWeight.w400);
      expect(back.fontWeight, FontWeight.w400);
      expect(back, regular);
    });

    test('a textStyle weight is shifted by the setting, cached or not', () {
      const base = TextStyle(fontWeight: FontWeight.w300);
      expect(AppFont.style(textStyle: base).fontWeight, FontWeight.w300);
      AppFont.apply(weightDelta: 1);
      expect(AppFont.style(textStyle: base).fontWeight, FontWeight.w400);
      expect(AppFont.style(textStyle: base).fontWeight, FontWeight.w400);
    });

    test('the family setting drops what was remembered', () {
      AppFont.style(fontSize: 14);
      AppFont.style(fontSize: 15);
      expect(AppFont.debugCacheSize, 2);

      // Only the cache is looked at: asking google_fonts for Inter would try to
      // fetch a face that is neither bundled nor reachable in a test.
      AppFont.apply(family: 'Inter');
      expect(AppFont.debugCacheSize, 0,
          reason: 'the next style would come out in the old family');
    });
    test('a setting applied again with the same value keeps what was remembered',
        () {
      final first = AppFont.style(fontSize: 14);
      AppFont.apply(weightDelta: 0);
      AppFont.apply(family: AppFont.defaultFamily);
      final second = AppFont.style(fontSize: 14);
      expect(identical(second, first), isTrue);
      expect(AppFont.debugGoogleFontsCalls, 1);
    });
  });
}

/// One request, made through [AppFont.style] and, for the answer it must equal,
/// straight to google_fonts (the weight setting is 0 in the tests that use it).
class _Args {
  const _Args({
    this.textStyle,
    this.color,
    this.fontSize,
    this.fontWeight,
    this.fontStyle,
    this.letterSpacing,
    this.height,
    this.shadows,
    this.decoration,
  });

  final TextStyle? textStyle;
  final Color? color;
  final double? fontSize;
  final FontWeight? fontWeight;
  final FontStyle? fontStyle;
  final double? letterSpacing;
  final double? height;
  final List<Shadow>? shadows;
  final TextDecoration? decoration;

  TextStyle viaAppFont() => AppFont.style(
        textStyle: textStyle,
        color: color,
        fontSize: fontSize,
        fontWeight: fontWeight,
        fontStyle: fontStyle,
        letterSpacing: letterSpacing,
        height: height,
        shadows: shadows,
        decoration: decoration,
      );

  TextStyle viaGoogleFonts() => GoogleFonts.plusJakartaSans(
        textStyle: textStyle,
        color: color,
        fontSize: fontSize,
        fontWeight: fontWeight,
        fontStyle: fontStyle,
        letterSpacing: letterSpacing,
        height: height,
        shadows: shadows,
        decoration: decoration,
      );

  @override
  String toString() => '_Args(size $fontSize, weight $fontWeight, style $fontStyle, '
      'color $color, height $height, spacing $letterSpacing, textStyle $textStyle, '
      'shadows $shadows, decoration $decoration)';
}