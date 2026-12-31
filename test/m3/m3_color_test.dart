import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:palette_generator/palette_generator.dart';

/// OKLab chroma and hue, written again here so the code is not its own judge.
({double c, double h}) lch(Color color) {
  double lin(double v) => v <= 0.04045
      ? v / 12.92
      : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  double cbrt(double v) => math.pow(v, 1 / 3).toDouble();
  final r = lin(color.r), g = lin(color.g), b = lin(color.b);
  final l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  final x = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  final y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
  return (c: math.sqrt(x * x + y * y), h: math.atan2(y, x) * 180 / math.pi);
}

double hueGap(Color a, Color b) =>
    ((lch(a).h - lch(b).h + 540) % 360 - 180).abs();

double contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Every role the app can paint with.
Map<String, Color> roles(ColorScheme s) => {
      'primary': s.primary,
      'onPrimary': s.onPrimary,
      'primaryContainer': s.primaryContainer,
      'onPrimaryContainer': s.onPrimaryContainer,
      'primaryFixed': s.primaryFixed,
      'primaryFixedDim': s.primaryFixedDim,
      'onPrimaryFixed': s.onPrimaryFixed,
      'onPrimaryFixedVariant': s.onPrimaryFixedVariant,
      'secondary': s.secondary,
      'onSecondary': s.onSecondary,
      'secondaryContainer': s.secondaryContainer,
      'onSecondaryContainer': s.onSecondaryContainer,
      'secondaryFixed': s.secondaryFixed,
      'secondaryFixedDim': s.secondaryFixedDim,
      'onSecondaryFixed': s.onSecondaryFixed,
      'onSecondaryFixedVariant': s.onSecondaryFixedVariant,
      'tertiary': s.tertiary,
      'onTertiary': s.onTertiary,
      'tertiaryContainer': s.tertiaryContainer,
      'onTertiaryContainer': s.onTertiaryContainer,
      'tertiaryFixed': s.tertiaryFixed,
      'tertiaryFixedDim': s.tertiaryFixedDim,
      'onTertiaryFixed': s.onTertiaryFixed,
      'onTertiaryFixedVariant': s.onTertiaryFixedVariant,
      'error': s.error,
      'onError': s.onError,
      'errorContainer': s.errorContainer,
      'onErrorContainer': s.onErrorContainer,
      'surface': s.surface,
      'onSurface': s.onSurface,
      'surfaceDim': s.surfaceDim,
      'surfaceBright': s.surfaceBright,
      'surfaceContainerLowest': s.surfaceContainerLowest,
      'surfaceContainerLow': s.surfaceContainerLow,
      'surfaceContainer': s.surfaceContainer,
      'surfaceContainerHigh': s.surfaceContainerHigh,
      'surfaceContainerHighest': s.surfaceContainerHighest,
      'onSurfaceVariant': s.onSurfaceVariant,
      'outline': s.outline,
      'outlineVariant': s.outlineVariant,
      'shadow': s.shadow,
      'scrim': s.scrim,
      'inverseSurface': s.inverseSurface,
      'onInverseSurface': s.onInverseSurface,
      'inversePrimary': s.inversePrimary,
      'surfaceTint': s.surfaceTint,
    };

/// Text against what it sits on.
List<(String, Color, Color)> textPairs(ColorScheme s) => [
      ('onPrimary', s.onPrimary, s.primary),
      ('onPrimaryContainer', s.onPrimaryContainer, s.primaryContainer),
      ('onSecondary', s.onSecondary, s.secondary),
      ('onSecondaryContainer', s.onSecondaryContainer, s.secondaryContainer),
      ('onTertiary', s.onTertiary, s.tertiary),
      ('onTertiaryContainer', s.onTertiaryContainer, s.tertiaryContainer),
      ('onError', s.onError, s.error),
      ('onErrorContainer', s.onErrorContainer, s.errorContainer),
      ('onSurface', s.onSurface, s.surface),
      ('onSurface/highest', s.onSurface, s.surfaceContainerHighest),
      ('onSurfaceVariant', s.onSurfaceVariant, s.surface),
      ('onInverseSurface', s.onInverseSurface, s.inverseSurface),
      ('onPrimaryFixed', s.onPrimaryFixed, s.primaryFixed),
      ('onPrimaryFixedVariant', s.onPrimaryFixedVariant, s.primaryFixed),
    ];

PaletteColor swatch(int argb, int population) =>
    PaletteColor(Color(argb), population);

/// 13 shades as Android orders them (0, 10, 50, 100 .. 1000).
M3SystemPalette fakeSystem() {
  const tones = [100, 99, 95, 90, 80, 70, 60, 50, 40, 30, 20, 10, 0];
  List<int> ramp(int rgbMask) => [
        for (final t in tones)
          0xFF000000 | ((t * 255 ~/ 100) * 0x010101 & rgbMask),
      ];
  return M3SystemPalette.fromMap(<Object?, Object?>{
    'accent1': ramp(0xFF0000),
    'accent2': ramp(0x00FF00),
    'accent3': ramp(0x0000FF),
    'neutral1': ramp(0xFFFFFF),
    'neutral2': ramp(0xFFFF00),
  })!;
}

void main() {
  group('schemeFromSeed', () {
    const covers = [0xFFD32F2F, 0xFFF9C80E, 0xFF2E7D32, 0xFF1565C0, 0xFF6A1B9A];

    test('album colours look like the cover', () {
      for (final argb in covers) {
        for (final brightness in Brightness.values) {
          final s = schemeFromSeed(Color(argb), brightness);
          expect(hueGap(s.primary, Color(argb)), lessThan(12));
          expect(hueGap(s.primaryContainer, Color(argb)), lessThan(12));
          expect(s.brightness, brightness);
        }
      }
    });

    test('a dark cover keeps all of its colour', () {
      // Tone under the container ceiling: nothing needs to move.
      for (final argb in [0xFF7A1010, 0xFF0D3B8C, 0xFF4A1470]) {
        final s = schemeFromSeed(Color(argb), Brightness.dark);
        expect(lch(s.primaryContainer).c,
            greaterThan(lch(Color(argb)).c * 0.85));
      }
    });

    test('container text never changes sides', () {
      for (final argb in [0xFFF9C80E, 0xFF0D3B8C, 0xFFEEEEEE, 0xFF101010]) {
        for (final contrastLevel in [0.0, 1.0]) {
          final dark = schemeFromSeed(Color(argb), Brightness.dark,
              contrast: contrastLevel);
          final light = schemeFromSeed(Color(argb), Brightness.light,
              contrast: contrastLevel);
          expect(dark.onPrimaryContainer.computeLuminance(),
              greaterThan(dark.primaryContainer.computeLuminance()));
          expect(light.onPrimaryContainer.computeLuminance(),
              lessThan(light.primaryContainer.computeLuminance()));
        }
      }
    });

    test('monochrome has no colour', () {
      final s = schemeFromSeed(const Color(0xFFD32F2F), Brightness.dark,
          monochrome: true);
      for (final c in [s.primary, s.primaryContainer, s.surfaceContainer]) {
        expect(lch(c).c, lessThan(0.005));
      }
    });

    test('contrast raises the text contrast', () {
      final normal =
          schemeFromSeed(const Color(0xFF1565C0), Brightness.light);
      final high = schemeFromSeed(const Color(0xFF1565C0), Brightness.light,
          contrast: 1);
      expect(contrast(high.onSurfaceVariant, high.surface),
          greaterThan(contrast(normal.onSurfaceVariant, normal.surface)));
    });
  });

  group('cover colours', () {
    const seeds = {
      'red': 0xFFD32F2F,
      'orange': 0xFFEF6C00,
      'pink': 0xFFE91E63,
      'brown': 0xFF795548,
      'yellow': 0xFFF9C80E,
      'green': 0xFF2E7D32,
      'teal': 0xFF00897B,
      'blue': 0xFF1565C0,
      'violet': 0xFF6A1B9A,
      'near grey': 0xFF8A8580,
      'black': 0xFF000000,
      'white': 0xFFFFFFFF,
    };

    void each(void Function(String, ColorScheme, bool) check) {
      for (final MapEntry(key: name, value: argb) in seeds.entries) {
        for (final brightness in Brightness.values) {
          check(name, schemeFromSeed(Color(argb), brightness),
              brightness == Brightness.dark);
        }
      }
    }

    test('the other containers stay well under the primary one', () {
      each((name, s, dark) {
        final most = lch(s.primaryContainer).c;
        final warm = name == 'red' || name == 'orange';
        for (final c in [s.secondaryContainer, s.tertiaryContainer]) {
          final why = '$name ${s.brightness.name} $c';
          final share = !warm ? .6 : (dark ? .42 : .5);
          expect(lch(c).c, lessThanOrEqualTo(most * share + .004), reason: why);
          final cap = dark ? .065 : (warm ? .06 : .053);
          expect(lch(c).c, lessThanOrEqualTo(cap), reason: why);
        }
      });
    });

    test('a red or orange cover keeps warm buttons in light mode', () {
      for (final name in ['red', 'orange']) {
        final s = schemeFromSeed(Color(seeds[name]!), Brightness.light);
        expect(lch(s.secondaryContainer).c,
            greaterThan(lch(s.primaryContainer).c * .43),
            reason: name);
      }
    });

    test('surfaces stay close to neutral, softest in light mode', () {
      each((name, s, dark) {
        for (final c in [
          s.surface,
          s.surfaceDim,
          s.surfaceBright,
          s.surfaceContainerLowest,
          s.surfaceContainerLow,
          s.surfaceContainer,
          s.surfaceContainerHigh,
          s.surfaceContainerHighest,
        ]) {
          expect(lch(c).c, lessThanOrEqualTo(dark ? .014 : .01),
              reason: '$name ${s.brightness.name} $c');
        }
      });
    });

    test('the hue stays the cover\'s and the mini player keeps its colour', () {
      for (final name in ['red', 'orange', 'pink', 'blue', 'violet']) {
        for (final brightness in Brightness.values) {
          final s = schemeFromSeed(Color(seeds[name]!), brightness);
          final raw = ColorScheme.fromSeed(
              seedColor: Color(seeds[name]!),
              brightness: brightness,
              dynamicSchemeVariant: DynamicSchemeVariant.content);
          expect(hueGap(s.secondaryContainer, raw.secondaryContainer),
              lessThan(6));
          expect(lch(s.primaryContainer).c, greaterThan(.08), reason: name);
          expect(s.primary, raw.primary);
        }
      }
    });

    test('every pair reads and no container changes sides', () {
      each((name, s, dark) {
        for (final (pair, fg, bg) in textPairs(s)) {
          expect(contrast(fg, bg), greaterThanOrEqualTo(4.5),
              reason: '$name ${s.brightness.name} $pair');
        }
        for (final (fg, bg) in [
          (s.onPrimaryContainer, s.primaryContainer),
          (s.onSecondaryContainer, s.secondaryContainer),
          (s.onTertiaryContainer, s.tertiaryContainer),
        ]) {
          expect(fg.computeLuminance() > bg.computeLuminance(), dark,
              reason: name);
        }
      });
    });

    test('a grey cover is neutral all through', () {
      for (final brightness in Brightness.values) {
        final grey = seedFromPalette([swatch(0xFF777777, 1000)]);
        final s = schemeFromSeed(grey.seed, brightness,
            monochrome: grey.monochrome);
        for (final MapEntry(key: role, value: c) in roles(s).entries) {
          if (role.toLowerCase().contains('error')) continue;
          expect(lch(c).c, lessThan(.005), reason: role);
        }
      }
    });

    test('wallpaper and accent schemes are left alone', () {
      for (final brightness in Brightness.values) {
        final s = schemeFromSeed(const Color(0xFFD32F2F), brightness,
            variant: DynamicSchemeVariant.tonalSpot);
        final raw = ColorScheme.fromSeed(
            seedColor: const Color(0xFFD32F2F),
            brightness: brightness,
            dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot);
        expect(s.surface, raw.surface);
        expect(s.surfaceContainerHighest, raw.surfaceContainerHighest);
        expect(s.secondaryContainer, raw.secondaryContainer);
        expect(s.tertiaryContainer, raw.tertiaryContainer);
      }
    });
  });

  group('blackScheme', () {
    test('canvas black, containers stay tonal and stepped', () {
      final dark = schemeFromSeed(const Color(0xFF1565C0), Brightness.dark);
      final black = blackScheme(dark);
      const zero = Color(0xFF000000);
      expect(black.surface, zero);
      expect(black.surfaceContainerLowest, zero);
      expect(black.surfaceDim, zero);
      expect(black.surfaceContainer, dark.surfaceContainer);
      final steps = [
        black.surface,
        black.surfaceContainerLow,
        black.surfaceContainer,
        black.surfaceContainerHigh,
        black.surfaceContainerHighest,
      ].map((c) => c.computeLuminance()).toList();
      for (var i = 1; i < steps.length; i++) {
        expect(steps[i], greaterThan(steps[i - 1]));
      }
      expect(black.primary, dark.primary);
    });

    test('a light scheme is left alone', () {
      final light = schemeFromSeed(const Color(0xFF1565C0), Brightness.light);
      expect(blackScheme(light), light);
    });
  });

  group('seedFromPalette', () {
    test('a vivid patch beats a larger dull one', () {
      final seed = seedFromPalette([
        swatch(0xFF8A7F78, 600),
        swatch(0xFFD32F2F, 300),
      ]);
      expect(seed.monochrome, isFalse);
      expect(seed.seed, const Color(0xFFD32F2F));
    });

    test('a grey cover with a speck of colour is monochrome', () {
      final seed = seedFromPalette([
        swatch(0xFF777777, 980),
        swatch(0xFFD32F2F, 20),
      ]);
      expect(seed.monochrome, isTrue);
    });

    test('a grey cover with a real red area takes the red', () {
      final seed = seedFromPalette([
        swatch(0xFF777777, 800),
        swatch(0xFFD32F2F, 200),
      ]);
      expect(seed.monochrome, isFalse);
      expect(seed.seed, const Color(0xFFD32F2F));
    });

    test('a soft colour is a colour, and stays soft', () {
      // A pale blue wall and dark hair.
      final seed = seedFromPalette([
        swatch(0xFF8C9AA4, 600),
        swatch(0xFF382724, 200),
        swatch(0xFF040404, 500),
      ]);
      expect(seed.monochrome, isFalse);
      expect(seed.seed, const Color(0xFF8C9AA4));
      for (final brightness in Brightness.values) {
        final s = schemeFromSeed(seed.seed, brightness);
        expect(lch(s.primary).c, inExclusiveRange(.012, .06));
      }
    });

    test('a black and white photograph with a slight cast is not', () {
      final seed = seedFromPalette([
        swatch(0xFF7A7877, 600),
        swatch(0xFF2C2C2D, 400),
      ]);
      expect(seed.monochrome, isTrue);
    });

    test('no swatches at all is monochrome', () {
      expect(seedFromPalette(const []).monochrome, isTrue);
    });
  });

  group('M3SystemPalette', () {
    test('roles come from the phone\'s shades', () {
      final system = fakeSystem();
      final light = system.scheme(Brightness.light);
      final dark = system.scheme(Brightness.dark);
      Color red(int tone) => Color.fromARGB(255, tone * 255 ~/ 100, 0, 0);
      expect(light.primary, red(40));
      expect(light.primaryContainer, red(90));
      expect(dark.primary, red(80));
      expect(dark.onPrimary, red(20));
      expect(light.secondary.g, greaterThan(0));
      expect(light.secondary.r, 0);
      expect(light.tertiary.b, greaterThan(0));
      expect(light.outline.b, 0, reason: 'outline is neutral2');
      expect(dark.surface.r, closeTo(0.06, 0.01), reason: 'tone 6');
      expect(dark.surfaceContainerHigh.r, closeTo(0.17, 0.01));
      expect(light.surface.r, closeTo(0.98, 0.01));
      expect(dark.brightness, Brightness.dark);
    });

    test('a half answer is no answer', () {
      expect(M3SystemPalette.fromMap(null), isNull);
      expect(
          M3SystemPalette.fromMap(<Object?, Object?>{
            'accent1': [1, 2, 3]
          }),
          isNull);
    });
  });

  group('lerpScheme', () {
    final a = schemeFromSeed(const Color(0xFFD32F2F), Brightness.dark);
    final b = schemeFromSeed(const Color(0xFF00897B), Brightness.dark);

    test('the ends are exact and it never overshoots', () {
      expect(lerpScheme(a, b, 0), a);
      expect(lerpScheme(a, b, 1), b);
      expect(lerpScheme(a, b, -0.3), a);
      expect(lerpScheme(a, b, 1.3), b);
    });

    test('every role moves', () {
      final light = schemeFromSeed(const Color(0xFF00897B), Brightness.light);
      final half = roles(lerpScheme(a, light, 0.5));
      final from = roles(a), to = roles(light);
      for (final name in half.keys) {
        if (from[name] == to[name]) continue;
        expect(half[name], isNot(from[name]), reason: name);
        expect(half[name], isNot(to[name]), reason: name);
      }
    });

    test('saturated pairs keep their chroma half way, complements included',
        () {
      // Ends every hue can show at this lightness, so nothing but the mix
      // could lose colour.
      const hues = [
        0xFFE18AA0, 0xFFD6956A, 0xFFB7A54F, 0xFF85B46F, 0xFF4FBBA1,
        0xFF4FB6CF, 0xFF82A9E8, 0xFFB29AE0, 0xFFD38BC4, //
      ];
      for (final x in hues) {
        for (final y in hues) {
          final from = a.copyWith(primary: Color(x));
          final to = a.copyWith(primary: Color(y));
          final ends = math.min(lch(Color(x)).c, lch(Color(y)).c);
          for (var i = 1; i < 10; i++) {
            expect(lch(lerpScheme(from, to, i / 10).primary).c,
                greaterThanOrEqualTo(ends * 0.9),
                reason: '$x $y $i');
          }
        }
      }
    });

    test('scheme pairs lose chroma only where the screen runs out', () {
      // Half way from green to blue is a cyan that sRGB cannot show this
      // strong at this lightness. Anywhere else, the colour must stay.
      bool atEdge(Color c) =>
          [c.r, c.g, c.b].any((v) => v < 0.01 || v > 0.99);
      for (var hue = 0; hue < 360; hue += 30) {
        for (final turn in [60, 120, 180]) {
          for (final brightness in Brightness.values) {
            ColorScheme of(int h) => schemeFromSeed(
                HSVColor.fromAHSV(1, h % 360.0, 0.85, 0.8).toColor(),
                brightness);
            final from = of(hue), to = of(hue + turn);
            final ends = math.min(lch(from.primary).c, lch(to.primary).c);
            for (var i = 1; i < 10; i++) {
              final mid = lerpScheme(from, to, i / 10).primary;
              expect(lch(mid).c >= ends * 0.9 || atEdge(mid), isTrue,
                  reason: 'hue $hue +$turn ${brightness.name} $i $mid');
            }
          }
        }
      }
    });

    test('grey borrows the other hue', () {
      final grey = schemeFromSeed(const Color(0xFFD32F2F), Brightness.dark,
          monochrome: true);
      final half = lerpScheme(grey, b, 0.5);
      expect(hueGap(half.primary, b.primary), lessThan(3));
      expect(hueGap(lerpScheme(b, grey, 0.5).primary, b.primary), lessThan(3));
    });
  });

  group('contrast on random seeds', () {
    // Seeded: the same 200 colours every run.
    final random = math.Random(7);
    final seeds = [
      for (var i = 0; i < 200; i++)
        Color(0xFF000000 | random.nextInt(0x1000000)),
    ];

    for (final variant in [
      DynamicSchemeVariant.content,
      DynamicSchemeVariant.tonalSpot,
    ]) {
      for (final mode in ['light', 'dark', 'black']) {
        test('${variant.name} $mode', () {
          final brightness =
              mode == 'light' ? Brightness.light : Brightness.dark;
          ColorScheme of(Color seed) {
            final s = schemeFromSeed(seed, brightness, variant: variant);
            return mode == 'black' ? blackScheme(s) : s;
          }

          final bad = <String>[];
          ColorScheme? before;
          for (final seed in seeds) {
            final s = of(seed);
            for (final (name, fg, bg) in textPairs(s)) {
              final r = contrast(fg, bg);
              if (r < 4.5) bad.add('$seed $name ${r.toStringAsFixed(2)}');
            }
            final edge = contrast(s.outline, s.surface);
            if (edge < 3) bad.add('$seed outline ${edge.toStringAsFixed(2)}');
            if (before != null) {
              for (final (name, fg, bg)
                  in textPairs(lerpScheme(before, s, 0.5))) {
                final r = contrast(fg, bg);
                if (r < 3) bad.add('$seed half $name ${r.toStringAsFixed(2)}');
              }
            }
            before = s;
          }
          expect(bad.take(8).toList(), isEmpty, reason: '${bad.length} fail');
        });
      }
    }

    test('the phone palette reads too', () {
      // Tones are what carry contrast, so grey shades stand for any hue.
      const tones = [100, 99, 95, 90, 80, 70, 60, 50, 40, 30, 20, 10, 0];
      final greys = [
        for (final t in tones)
          HSLColor.fromAHSL(1, 0, 0, _srgbForTone(t)).toColor().toARGB32(),
      ];
      final system = M3SystemPalette.fromMap(<Object?, Object?>{
        for (final k in [
          'accent1',
          'accent2',
          'accent3',
          'neutral1',
          'neutral2'
        ])
          k: greys,
      })!;
      for (final brightness in Brightness.values) {
        final s = system.scheme(brightness);
        for (final (name, fg, bg) in textPairs(s)) {
          expect(contrast(fg, bg), greaterThanOrEqualTo(4.5),
              reason: '${brightness.name} $name');
        }
        expect(contrast(s.outline, s.surface), greaterThanOrEqualTo(3));
      }
    });
  });
}

/// The sRGB grey whose CIE lightness is [tone].
double _srgbForTone(int tone) {
  final y = tone > 8
      ? math.pow((tone + 16) / 116, 3).toDouble()
      : tone / 903.3;
  return y <= 0.0031308
      ? y * 12.92
      : 1.055 * math.pow(y, 1 / 2.4).toDouble() - 0.055;
}
