import 'package:flutter/material.dart';

import '../../theme/app_font.dart';

/// This theme's own face, bundled (OFL, assets/m3_fonts).
const String kM3FontFamily = 'Google Sans Flex';

/// The Material 3 type scale: 15 baseline styles and 15 emphasized ones.
class M3Type {
  const M3Type(this.baseline, this.emphasized);

  final TextTheme baseline;
  final TextTheme emphasized;

  static M3Type of(BuildContext context) {
    final theme = Theme.of(context);
    return M3Type(
      theme.textTheme,
      theme.extension<M3Emphasized>()?.styles ?? theme.textTheme,
    );
  }

  /// Digits of one width, so a running time does not shake.
  static TextStyle tabular(TextStyle style) =>
      style.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

  static M3Type build({required Color color}) =>
      M3Type(_scale(color, false), _scale(color, true));

  static TextTheme _scale(Color color, bool loud) {
    // The emphasized weights are one or two steps up: 400 to 500, 500 to 700.
    // Display and headline styles go to 600 and sit tighter.
    TextStyle s(double size, double line, double tracking, int weight,
            {bool round = false}) =>
        _style(
          color: color,
          size: size,
          line: line,
          tracking: loud && round ? -0.5 : tracking,
          weight: !loud
              ? weight
              : round
                  ? 600
                  : (weight == 400 ? 500 : 700),
          roundness: loud && round ? 100 : 0,
        );

    return TextTheme(
      displayLarge: s(57, 64, -0.25, 400, round: true),
      displayMedium: s(45, 52, 0, 400, round: true),
      displaySmall: s(36, 44, 0, 400, round: true),
      headlineLarge: s(32, 40, 0, 400, round: true),
      headlineMedium: s(28, 36, 0, 400, round: true),
      headlineSmall: s(24, 32, 0, 400, round: true),
      titleLarge: s(22, 28, 0, 400),
      titleMedium: s(16, 24, 0.15, 500),
      titleSmall: s(14, 20, 0.1, 500),
      bodyLarge: s(16, 24, 0.5, 400),
      bodyMedium: s(14, 20, 0.25, 400),
      bodySmall: s(12, 16, 0.4, 400),
      labelLarge: s(14, 20, 0.1, 500),
      labelMedium: s(12, 16, 0.5, 500),
      labelSmall: s(11, 16, 0.5, 500),
    );
  }

  static TextStyle _style({
    required Color color,
    required double size,
    required double line,
    required double tracking,
    required int weight,
    required double roundness,
  }) {
    final base = TextStyle(
      // As the styles of a localized theme are: a theme switch lerps between
      // the two, and that throws if they differ here.
      inherit: false,
      color: color,
      fontSize: size,
      height: line / size,
      leadingDistribution: TextLeadingDistribution.even,
      letterSpacing: tracking,
      textBaseline: TextBaseline.alphabetic,
    );
    final asked = FontWeight.values[weight ~/ 100 - 1];
    // A family picked in Settings wins. Its default there is the glass face,
    // which here means "no choice made".
    if (AppFont.family != AppFont.defaultFamily) {
      return AppFont.style(textStyle: base, fontWeight: asked);
    }
    final shown = AppFont.shift(asked)!;
    return base.copyWith(
      fontFamily: kM3FontFamily,
      fontWeight: shown,
      fontVariations: [
        FontVariation('wght', shown.value.toDouble()),
        // Flutter does not set the optical size by itself.
        FontVariation('opsz', size),
        FontVariation('ROND', roundness),
      ],
    );
  }
}

/// The emphasized styles, carried in the theme.
@immutable
class M3Emphasized extends ThemeExtension<M3Emphasized> {
  const M3Emphasized(this.styles);

  final TextTheme styles;

  @override
  M3Emphasized copyWith({TextTheme? styles}) =>
      M3Emphasized(styles ?? this.styles);

  @override
  M3Emphasized lerp(covariant M3Emphasized? other, double t) => other == null
      ? this
      : M3Emphasized(TextTheme.lerp(styles, other.styles, t));
}

/// [title] with a last word of three letters or less tied to the one before it,
/// so that a second line never holds "J)" alone. A short title has one line.
String m3NoOrphan(String title) {
  final at = title.lastIndexOf(' ');
  final last = title.length - at - 1;
  return at <= 0 || last > 3 || title.length < 16
      ? title
      : title.replaceRange(at, at + 1, '\u00A0');
}
