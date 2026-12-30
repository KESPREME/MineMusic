import 'package:flutter/material.dart';

/// Which pair of roles a control is filled with. A role, never a colour, so
/// that it follows the scheme of the song.
enum M3Tone {
  primary,
  secondary,
  tertiary,
  primaryContainer,
  secondaryContainer,
  tertiaryContainer,

  /// Quiet: for controls that should not ask for attention.
  surface;

  Color container(ColorScheme scheme) => switch (this) {
        primary => scheme.primary,
        secondary => scheme.secondary,
        tertiary => scheme.tertiary,
        primaryContainer => scheme.primaryContainer,
        secondaryContainer => scheme.secondaryContainer,
        tertiaryContainer => scheme.tertiaryContainer,
        surface => scheme.surfaceContainer,
      };

  Color content(ColorScheme scheme) => switch (this) {
        primary => scheme.onPrimary,
        secondary => scheme.onSecondary,
        tertiary => scheme.onTertiary,
        primaryContainer => scheme.onPrimaryContainer,
        secondaryContainer => scheme.onSecondaryContainer,
        tertiaryContainer => scheme.onTertiaryContainer,
        surface => scheme.onSurfaceVariant,
      };
}

/// [ink] stepped back for a second line on [fill]: 80 %, or as much more as it
/// takes to keep the text readable (4.5 to 1).
Color m3QuietOn(Color fill, Color ink) {
  final ground = fill.computeLuminance();
  for (var alpha = 0.8; alpha < 1; alpha += 0.02) {
    final shown = Color.alphaBlend(ink.withValues(alpha: alpha), fill);
    final text = shown.computeLuminance();
    final (light, dark) = text > ground ? (text, ground) : (ground, text);
    if ((light + 0.05) / (dark + 0.05) >= 4.5) return shown;
  }
  return ink;
}

/// A hairline round what floats, only on pure black, where a shadow cannot be
/// seen.
BorderSide m3FloatingEdge(ColorScheme scheme) =>
    scheme.brightness == Brightness.dark &&
            scheme.surface.computeLuminance() == 0
        ? BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.28))
        : BorderSide.none;

/// The fill of a control that cannot be used.
Color m3DisabledContainer(ColorScheme scheme) =>
    scheme.onSurface.withValues(alpha: 0.12);

/// Text and icons of a control that cannot be used.
Color m3DisabledContent(ColorScheme scheme) =>
    scheme.onSurface.withValues(alpha: 0.38);

/// The size one line of [text] takes here, at the reader's text size.
Size m3MeasureText(BuildContext context, String text, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final size = painter.size;
  painter.dispose();
  return size;
}
