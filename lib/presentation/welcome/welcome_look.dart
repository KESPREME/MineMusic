// How the welcome looks in each theme: its colours, type and ribbons.

import 'package:flutter/material.dart';

import '../../m3/tokens/m3_type.dart';
import '../../theme/app_font.dart';
import 'ribbon.dart';

@immutable
class WelcomeLook {
  const WelcomeLook({
    required this.materialYou,
    required this.ground,
    required this.glowA,
    required this.glowB,
    required this.ink,
    required this.soft,
    required this.accent,
    required this.onAccent,
    required this.panel,
    required this.edge,
    required this.ribbon,
    required this.songA,
    required this.songB,
    required this.title,
    required this.body,
    required this.label,
    this.scheme,
  });

  /// Material You's colours; null in Liquid Glass.
  final ColorScheme? scheme;

  final bool materialYou;

  /// The page, and the two lights in it.
  final Color ground, glowA, glowB;

  /// Words, and quieter words.
  final Color ink, soft;
  final Color accent, onAccent;

  /// Cards on the page.
  final Color panel, edge;
  final RibbonInk ribbon, songA, songB;
  final TextStyle title, body, label;

  static WelcomeLook of(
    BuildContext context, {
    required bool materialYou,
    required bool black,
  }) =>
      materialYou
          ? _material(context, black: black)
          : _glass(black: black, narrow: _narrow(context));

  /// Narrow phones: smaller headlines, so that they keep to two lines.
  static bool _narrow(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 380;

  static WelcomeLook _glass({required bool black, required bool narrow}) {
    const ink = Color(0xFFF7F9FF);
    return WelcomeLook(
      materialYou: false,
      ground: black ? const Color(0xFF000000) : const Color(0xFF070A11),
      glowA: black ? const Color(0x00000000) : const Color(0xFF1C3F78),
      glowB: black ? const Color(0x00000000) : const Color(0xFF6A3A2A),
      ink: ink,
      soft: const Color(0xFFB4BCCD),
      accent: ink,
      onAccent: const Color(0xFF0A0D14),
      panel: const Color(0x14FFFFFF),
      edge: const Color(0x24FFFFFF),
      ribbon: RibbonInk.ice,
      songA: const RibbonInk(
        deep: Color(0xFF40201A),
        body: Color(0xFFE28A62),
        lit: Color(0xFFFFEEDD),
        rim: Color(0xFFFFF4EA),
      ),
      songB: const RibbonInk(
        deep: Color(0xFF122A4C),
        body: Color(0xFF5C97E6),
        lit: Color(0xFFE2F0FF),
        rim: Color(0xFFF0F7FF),
      ),
      title: AppFont.style(
          fontSize: narrow ? 28 : 32,
          height: 1.12,
          letterSpacing: -.9,
          fontWeight: FontWeight.w800,
          color: ink),
      body: AppFont.style(
          fontSize: 16,
          height: 1.45,
          fontWeight: FontWeight.w500,
          color: const Color(0xFFB4BCCD)),
      label: AppFont.style(
          fontSize: 15, fontWeight: FontWeight.w700, color: ink),
    );
  }

  /// The other song's colour: across the wheel from the theme's own, so that
  /// the two are told apart whatever the wallpaper.
  static RibbonInk _other(
      ColorScheme scheme, RibbonInk Function(Color, Color) from) {
    Color across(Color c, double least) {
      final h = HSLColor.fromColor(c);
      return h
          .withHue((h.hue + 130) % 360)
          .withSaturation(h.saturation.clamp(least, .8))
          // On a light page it has to hold its own.
          .withLightness(scheme.brightness == Brightness.light
              ? h.lightness * .80
              : h.lightness)
          .toColor();
    }

    return from(
        across(scheme.primary, .55), across(scheme.primaryContainer, .45));
  }

  static WelcomeLook _material(BuildContext context, {required bool black}) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final light = scheme.brightness == Brightness.light;
    const white = Color(0xFFFFFFFF);
    Color mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;
    RibbonInk from(Color c, Color container) => light
        ? RibbonInk(
            deep: mix(c, const Color(0xFF000000), .10),
            body: mix(c, container, .30),
            lit: mix(container, white, .70),
            rim: mix(c, white, .10),
            density: .74,
          )
        : RibbonInk(
            deep: mix(container, scheme.surface, .10),
            body: mix(c, container, .12),
            lit: mix(c, white, .72),
            rim: mix(c, white, .80),
          );
    return WelcomeLook(
      materialYou: true,
      scheme: scheme,
      ground: black ? const Color(0xFF000000) : scheme.surface,
      glowA: black ? const Color(0x00000000) : scheme.primaryContainer,
      glowB: black ? const Color(0x00000000) : scheme.tertiaryContainer,
      ink: scheme.onSurface,
      soft: scheme.onSurfaceVariant,
      accent: scheme.primary,
      onAccent: scheme.onPrimary,
      panel: scheme.surfaceContainerHigh,
      edge: const Color(0x00000000),
      ribbon: from(scheme.primary, scheme.primaryContainer),
      songA: _other(scheme, from),
      songB: from(scheme.primary, scheme.primaryContainer),
      title: type.emphasized.displaySmall!
          .copyWith(
              fontSize: _narrow(context) ? 29 : 34, height: 1.12, color: scheme.onSurface),
      body: type.baseline.bodyLarge!.copyWith(color: scheme.onSurfaceVariant),
      label: type.emphasized.titleMedium!.copyWith(color: scheme.onSurface),
    );
  }
}
