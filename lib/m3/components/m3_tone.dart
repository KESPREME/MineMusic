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
