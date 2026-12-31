import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';

/// Colour numbers of the theme.
abstract final class M3Color {
  /// Used when the phone offers no wallpaper colours and nothing is playing.
  static const Color fallbackSeed = Color(0xFF6750A4);

  /// Cover colours the component gallery tries.
  static const Color sampleOchre = Color(0xFF7A6A00);
  static const Color sampleTeal = Color(0xFF0B6A73);
  static const Color sampleRose = Color(0xFFB3355A);

  /// OKLab chroma under this is grey: black and white covers stay below 0.005.
  /// A soft colour counts, and gives a scheme as soft as it is.
  static const double greyChroma = 0.015;

  /// A cover with less coloured area than this is a grey cover.
  static const double colourShare = 0.05;

  /// Under this chroma a hue is noise, not a colour.
  static const double _noHue = 0.004;

  /// Container tones (CIE L*) stay on one side of the middle, so text on them
  /// is always light in the dark and dark in the light. A cover scheme puts the
  /// container at the cover's own tone, and two songs could otherwise swap
  /// polarity: half way between them the text would vanish.
  static const double _darkContainerMax = 40, _darkOnMin = 90;
  static const double _lightContainerMin = 80, _lightOnMax = 20;

  /// The other containers of a cover scheme carry this share of the primary
  /// container's OKLab chroma, and never more than the cap. Red to orange
  /// looks heavier at the same chroma, so it gets a smaller share: in full
  /// within [_warmFull] degrees of [_warmHue], none from [_warmNone] on.
  static const double _quietShare = 0.55, _warmShare = 0.38;
  static const double _warmHue = 45, _warmFull = 25, _warmNone = 60;
  static const double _darkQuietMax = 0.064, _lightQuietMax = 0.047;

  /// In the light those reds and oranges go grey sooner, so they keep more.
  static const double _lightWarmShare = 0.475, _lightWarmMax = 0.058;

  /// The most chroma a surface under a cover may have.
  static const double _darkSurfaceMax = 0.012, _lightSurfaceMax = 0.008;
}

/// A scheme around [seed].
///
/// `content` is the default, for covers: measured over 12 seeds it keeps the
/// hue within 3 degrees and the cover's chroma, where `expressive` turns the hue
/// 120 degrees and `tonalSpot` washes it out. Wallpaper and accent pass
/// `tonalSpot`, as the system does.
ColorScheme schemeFromSeed(
  Color seed,
  Brightness brightness, {
  double contrast = 0,
  bool monochrome = false,
  DynamicSchemeVariant variant = DynamicSchemeVariant.content,
}) {
  final used = monochrome ? DynamicSchemeVariant.monochrome : variant;
  final scheme = _steadyContainers(ColorScheme.fromSeed(
    seedColor: seed,
    brightness: brightness,
    contrastLevel: contrast,
    dynamicSchemeVariant: used,
  ));
  return used == DynamicSchemeVariant.content ? _calmCover(scheme) : scheme;
}

/// Keeps the cover's colour for what should be seen first, the primary pairs,
/// and quietens the other containers and the surfaces. Hue and lightness stay,
/// so text keeps its contrast.
ColorScheme _calmCover(ColorScheme s) {
  final dark = s.brightness == Brightness.dark;
  final primary = _Lch.of(s.primaryContainer);
  final away =
      ((primary.h * 180 / math.pi - M3Color._warmHue + 540) % 360 - 180).abs();
  final warm = ((M3Color._warmNone - away) /
          (M3Color._warmNone - M3Color._warmFull))
      .clamp(0.0, 1.0);
  double towards(double cool, double hot) => cool + (hot - cool) * warm;
  final most = dark
      ? math.min(
          primary.c * towards(M3Color._quietShare, M3Color._warmShare),
          M3Color._darkQuietMax)
      : math.min(
          primary.c * towards(M3Color._quietShare, M3Color._lightWarmShare),
          towards(M3Color._lightQuietMax, M3Color._lightWarmMax));
  Color quiet(Color color) => _Lch.withChroma(color, most);

  Color flat(Color color) => _Lch.withChroma(
      color, dark ? M3Color._darkSurfaceMax : M3Color._lightSurfaceMax);

  return s.copyWith(
    secondaryContainer: quiet(s.secondaryContainer),
    tertiaryContainer: quiet(s.tertiaryContainer),
    surface: flat(s.surface),
    surfaceDim: flat(s.surfaceDim),
    surfaceBright: flat(s.surfaceBright),
    surfaceContainerLowest: flat(s.surfaceContainerLowest),
    surfaceContainerLow: flat(s.surfaceContainerLow),
    surfaceContainer: flat(s.surfaceContainer),
    surfaceContainerHigh: flat(s.surfaceContainerHigh),
    surfaceContainerHighest: flat(s.surfaceContainerHighest),
  );
}

/// Moves a container and its text back to their side of the middle, keeping hue
/// and chroma.
ColorScheme _steadyContainers(ColorScheme s) {
  final dark = s.brightness == Brightness.dark;
  Color bg(Color c) => dark
      ? _Lch.atMost(c, M3Color._darkContainerMax)
      : _Lch.atLeast(c, M3Color._lightContainerMin);
  Color fg(Color c) => dark
      ? _Lch.atLeast(c, M3Color._darkOnMin)
      : _Lch.atMost(c, M3Color._lightOnMax);
  return s.copyWith(
    primaryContainer: bg(s.primaryContainer),
    onPrimaryContainer: fg(s.onPrimaryContainer),
    secondaryContainer: bg(s.secondaryContainer),
    onSecondaryContainer: fg(s.onSecondaryContainer),
    tertiaryContainer: bg(s.tertiaryContainer),
    onTertiaryContainer: fg(s.onTertiaryContainer),
    errorContainer: bg(s.errorContainer),
    onErrorContainer: fg(s.onErrorContainer),
  );
}

/// Pure black: the canvas goes black, raised surfaces keep their tones. A light
/// scheme is returned as it is.
ColorScheme blackScheme(ColorScheme scheme) {
  if (scheme.brightness != Brightness.dark) return scheme;
  const black = Color(0xFF000000);
  return scheme.copyWith(
    surface: black,
    surfaceDim: black,
    surfaceContainerLowest: black,
  );
}

/// The seed of a cover: the swatch with the most area times chroma.
({Color seed, bool monochrome}) seedFromPalette(Iterable<PaletteColor> colors) {
  var total = 0, coloured = 0;
  var best = 0.0;
  Color? seed;
  for (final swatch in colors) {
    final chroma = _Lch.of(swatch.color).c;
    total += swatch.population;
    if (chroma < M3Color.greyChroma) continue;
    coloured += swatch.population;
    if (swatch.population * chroma > best) {
      best = swatch.population * chroma;
      seed = swatch.color;
    }
  }
  if (seed == null || coloured < total * M3Color.colourShare) {
    return (seed: M3Color.fallbackSeed, monochrome: true);
  }
  return (seed: seed, monochrome: false);
}

/// Android 12's wallpaper shades, as `AppChannel` "systemPalette" sends them.
@immutable
class M3SystemPalette {
  const M3SystemPalette._(
      this._accent1, this._accent2, this._accent3, this._neutral1, this._neutral2);

  final List<Color> _accent1, _accent2, _accent3, _neutral1, _neutral2;

  /// The tones of Android's shades 0, 10, 50, 100 .. 1000.
  static const List<int> _tones = [
    100, 99, 95, 90, 80, 70, 60, 50, 40, 30, 20, 10, 0 //
  ];

  /// Null unless the host sent all five ramps.
  static M3SystemPalette? fromMap(Map<Object?, Object?>? map) {
    if (map == null) return null;
    List<Color>? ramp(String name) {
      final raw = map[name];
      if (raw is! List || raw.length != _tones.length) return null;
      if (raw.any((v) => v is! int)) return null;
      return [for (final v in raw) Color(v as int)];
    }

    final a1 = ramp('accent1'), a2 = ramp('accent2'), a3 = ramp('accent3');
    final n1 = ramp('neutral1'), n2 = ramp('neutral2');
    if (a1 == null || a2 == null || a3 == null || n1 == null || n2 == null) {
      return null;
    }
    return M3SystemPalette._(a1, a2, a3, n1, n2);
  }

  /// [tone] of a ramp. Surface tones fall between shades; a plain sRGB mix is
  /// within a tone of right for colours this close.
  static Color _tone(List<Color> ramp, int tone) {
    var i = 0;
    while (_tones[i + 1] > tone) {
      i++;
    }
    final hi = _tones[i], lo = _tones[i + 1];
    if (tone == lo) return ramp[i + 1];
    return Color.lerp(ramp[i + 1], ramp[i], (tone - lo) / (hi - lo))!;
  }

  /// The Material 3 role-to-tone table over the phone's ramps. Error colours are
  /// not part of a wallpaper, so they come from the baseline scheme.
  ColorScheme scheme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    Color a1(int t) => _tone(_accent1, t);
    Color a2(int t) => _tone(_accent2, t);
    Color a3(int t) => _tone(_accent3, t);
    Color n1(int t) => _tone(_neutral1, t);
    Color n2(int t) => _tone(_neutral2, t);
    int pick(int light, int night) => dark ? night : light;

    return schemeFromSeed(a1(40), brightness,
            variant: DynamicSchemeVariant.tonalSpot)
        .copyWith(
      primary: a1(pick(40, 80)),
      onPrimary: a1(pick(100, 20)),
      primaryContainer: a1(pick(90, 30)),
      onPrimaryContainer: a1(pick(30, 90)),
      primaryFixed: a1(90),
      primaryFixedDim: a1(80),
      onPrimaryFixed: a1(10),
      onPrimaryFixedVariant: a1(30),
      secondary: a2(pick(40, 80)),
      onSecondary: a2(pick(100, 20)),
      secondaryContainer: a2(pick(90, 30)),
      onSecondaryContainer: a2(pick(30, 90)),
      secondaryFixed: a2(90),
      secondaryFixedDim: a2(80),
      onSecondaryFixed: a2(10),
      onSecondaryFixedVariant: a2(30),
      tertiary: a3(pick(40, 80)),
      onTertiary: a3(pick(100, 20)),
      tertiaryContainer: a3(pick(90, 30)),
      onTertiaryContainer: a3(pick(30, 90)),
      tertiaryFixed: a3(90),
      tertiaryFixedDim: a3(80),
      onTertiaryFixed: a3(10),
      onTertiaryFixedVariant: a3(30),
      surface: n1(pick(98, 6)),
      onSurface: n1(pick(10, 90)),
      surfaceDim: n1(pick(87, 6)),
      surfaceBright: n1(pick(98, 24)),
      surfaceContainerLowest: n1(pick(100, 4)),
      surfaceContainerLow: n1(pick(96, 10)),
      surfaceContainer: n1(pick(94, 12)),
      surfaceContainerHigh: n1(pick(92, 17)),
      surfaceContainerHighest: n1(pick(90, 22)),
      onSurfaceVariant: n2(pick(30, 80)),
      outline: n2(pick(50, 60)),
      outlineVariant: n2(pick(80, 30)),
      shadow: n1(0),
      scrim: n1(0),
      inverseSurface: n1(pick(20, 90)),
      onInverseSurface: n1(pick(95, 20)),
      inversePrimary: a1(pick(80, 40)),
      surfaceTint: a1(pick(40, 80)),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is M3SystemPalette &&
      _same(other._accent1, _accent1) &&
      _same(other._accent2, _accent2) &&
      _same(other._accent3, _accent3) &&
      _same(other._neutral1, _neutral1) &&
      _same(other._neutral2, _neutral2);

  static bool _same(List<Color> a, List<Color> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hashAll([..._accent1, ..._accent2, ..._accent3, ..._neutral1]);
}

/// Every role from [a] to [b] through OKLCH, so two vivid colours stay vivid
/// half way (an sRGB mix goes through grey). [t] is clamped: colour never
/// overshoots. The ends are the schemes themselves.
ColorScheme lerpScheme(ColorScheme a, ColorScheme b, double t) {
  if (t <= 0) return a;
  if (t >= 1) return b;
  Color m(Color x, Color y) => x == y ? x : _Lch.mix(x, y, t);
  return ColorScheme(
    brightness: t < 0.5 ? a.brightness : b.brightness,
    primary: m(a.primary, b.primary),
    onPrimary: m(a.onPrimary, b.onPrimary),
    primaryContainer: m(a.primaryContainer, b.primaryContainer),
    onPrimaryContainer: m(a.onPrimaryContainer, b.onPrimaryContainer),
    primaryFixed: m(a.primaryFixed, b.primaryFixed),
    primaryFixedDim: m(a.primaryFixedDim, b.primaryFixedDim),
    onPrimaryFixed: m(a.onPrimaryFixed, b.onPrimaryFixed),
    onPrimaryFixedVariant:
        m(a.onPrimaryFixedVariant, b.onPrimaryFixedVariant),
    secondary: m(a.secondary, b.secondary),
    onSecondary: m(a.onSecondary, b.onSecondary),
    secondaryContainer: m(a.secondaryContainer, b.secondaryContainer),
    onSecondaryContainer: m(a.onSecondaryContainer, b.onSecondaryContainer),
    secondaryFixed: m(a.secondaryFixed, b.secondaryFixed),
    secondaryFixedDim: m(a.secondaryFixedDim, b.secondaryFixedDim),
    onSecondaryFixed: m(a.onSecondaryFixed, b.onSecondaryFixed),
    onSecondaryFixedVariant:
        m(a.onSecondaryFixedVariant, b.onSecondaryFixedVariant),
    tertiary: m(a.tertiary, b.tertiary),
    onTertiary: m(a.onTertiary, b.onTertiary),
    tertiaryContainer: m(a.tertiaryContainer, b.tertiaryContainer),
    onTertiaryContainer: m(a.onTertiaryContainer, b.onTertiaryContainer),
    tertiaryFixed: m(a.tertiaryFixed, b.tertiaryFixed),
    tertiaryFixedDim: m(a.tertiaryFixedDim, b.tertiaryFixedDim),
    onTertiaryFixed: m(a.onTertiaryFixed, b.onTertiaryFixed),
    onTertiaryFixedVariant:
        m(a.onTertiaryFixedVariant, b.onTertiaryFixedVariant),
    error: m(a.error, b.error),
    onError: m(a.onError, b.onError),
    errorContainer: m(a.errorContainer, b.errorContainer),
    onErrorContainer: m(a.onErrorContainer, b.onErrorContainer),
    surface: m(a.surface, b.surface),
    onSurface: m(a.onSurface, b.onSurface),
    surfaceDim: m(a.surfaceDim, b.surfaceDim),
    surfaceBright: m(a.surfaceBright, b.surfaceBright),
    surfaceContainerLowest:
        m(a.surfaceContainerLowest, b.surfaceContainerLowest),
    surfaceContainerLow: m(a.surfaceContainerLow, b.surfaceContainerLow),
    surfaceContainer: m(a.surfaceContainer, b.surfaceContainer),
    surfaceContainerHigh: m(a.surfaceContainerHigh, b.surfaceContainerHigh),
    surfaceContainerHighest:
        m(a.surfaceContainerHighest, b.surfaceContainerHighest),
    onSurfaceVariant: m(a.onSurfaceVariant, b.onSurfaceVariant),
    outline: m(a.outline, b.outline),
    outlineVariant: m(a.outlineVariant, b.outlineVariant),
    shadow: m(a.shadow, b.shadow),
    scrim: m(a.scrim, b.scrim),
    inverseSurface: m(a.inverseSurface, b.inverseSurface),
    onInverseSurface: m(a.onInverseSurface, b.onInverseSurface),
    inversePrimary: m(a.inversePrimary, b.inversePrimary),
    surfaceTint: m(a.surfaceTint, b.surfaceTint),
  );
}

/// OKLab in polar form (Björn Ottosson's published matrices).
class _Lch {
  const _Lch(this.l, this.c, this.h);

  final double l, c, h;

  static double _linear(double v) => v <= 0.04045
      ? v / 12.92
      : math.pow((v + 0.055) / 1.055, 2.4).toDouble();

  static double _encoded(double v) => v <= 0.0031308
      ? v * 12.92
      : 1.055 * math.pow(v, 1 / 2.4).toDouble() - 0.055;

  static double _cbrt(double v) => math.pow(v, 1 / 3).toDouble();

  static _Lch of(Color color) {
    final r = _linear(color.r), g = _linear(color.g), b = _linear(color.b);
    final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
    final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
    final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
    final x = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    final y = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    return _Lch(
      0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
      math.sqrt(x * x + y * y),
      math.atan2(y, x),
    );
  }

  /// Relative luminance of a CIE L*.
  static double _luminance(double tone) =>
      math.pow((tone + 16) / 116, 3).toDouble();

  /// [color] with no more than [most] chroma.
  static Color withChroma(Color color, double most) {
    final from = of(color);
    return from.c <= most
        ? color
        : _Lch(from.l, most, from.h)._color(color.a);
  }

  static Color atMost(Color color, double tone) =>
      color.computeLuminance() <= _luminance(tone)
          ? color
          : _atTone(color, tone);

  static Color atLeast(Color color, double tone) =>
      color.computeLuminance() >= _luminance(tone)
          ? color
          : _atTone(color, tone);

  /// [color]'s hue and chroma at [tone]: a grey of luminance Y has OKLab
  /// lightness cbrt(Y).
  static Color _atTone(Color color, double tone) {
    final from = of(color);
    return _Lch(_cbrt(_luminance(tone)), from.c, from.h)._color(color.a);
  }

  /// Shortest way round the hue circle; a grey end takes the other's hue.
  static Color mix(Color from, Color to, double t) {
    final a = of(from), b = of(to);
    final ha = a.c < M3Color._noHue ? b.h : a.h;
    final hb = b.c < M3Color._noHue ? ha : b.h;
    var turn = (hb - ha) % (2 * math.pi);
    if (turn > math.pi) turn -= 2 * math.pi;
    return _Lch(
      a.l + (b.l - a.l) * t,
      a.c + (b.c - a.c) * t,
      ha + turn * t,
    )._color(from.a + (to.a - from.a) * t);
  }

  /// Linear sRGB at [chroma], possibly outside the gamut.
  (double, double, double) _rgb(double chroma) {
    final x = chroma * math.cos(h), y = chroma * math.sin(h);
    double cube(double v) => v * v * v;
    final lp = cube(l + 0.3963377774 * x + 0.2158037573 * y);
    final mp = cube(l - 0.1055613458 * x - 0.0638541728 * y);
    final sp = cube(l - 0.0894841775 * x - 1.2914855480 * y);
    return (
      4.0767416621 * lp - 3.3077115913 * mp + 0.2309699292 * sp,
      -1.2684380046 * lp + 2.6097574011 * mp - 0.3413193965 * sp,
      -0.0041960863 * lp - 0.7034186147 * mp + 1.7076147010 * sp,
    );
  }

  static bool _fits((double, double, double) v) {
    bool ok(double x) => x >= -0.0005 && x <= 1.0005;
    return ok(v.$1) && ok(v.$2) && ok(v.$3);
  }

  /// Outside sRGB, chroma gives way and lightness is kept, so text keeps its
  /// contrast.
  Color _color(double alpha) {
    var rgb = _rgb(c);
    if (!_fits(rgb)) {
      var lo = 0.0, hi = c;
      for (var i = 0; i < 12; i++) {
        final mid = (lo + hi) / 2;
        if (_fits(_rgb(mid))) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      rgb = _rgb(lo);
    }
    double out(double v) => _encoded(v.clamp(0.0, 1.0));
    return Color.from(
      alpha: alpha,
      red: out(rgb.$1),
      green: out(rgb.$2),
      blue: out(rgb.$3),
    );
  }
}
