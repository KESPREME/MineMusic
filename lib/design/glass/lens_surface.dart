import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;

import 'glass_materials.dart';

export 'glass_materials.dart' show GlassTier;
export 'package:liquid_glass_easy/liquid_glass_easy.dart' show LiquidGlassStyle;

/// liquid_glass_easy lens wrapper for shell-authored components.
///
/// Unlike [GlassSurface], this renders through liquid_glass_easy's
/// layout-driven [easy.LiquidGlassLens]: live backdrop refraction on
/// Impeller, frosted fallback on Skia. Use it only where children are
/// authored lens-safe (icons, text over transparent fills) — ListTiles and
/// Material ink surfaces inside will trigger framework warnings.
///
/// Tier → material mapping comes from [GlassMaterials.forTier] / [selected].
class LiquidLens extends StatelessWidget {
  const LiquidLens({
    super.key,
    required this.child,
    this.tier = GlassTier.floating,
    this.accent,
    this.selected = false,
    this.touch,
    this.flat = false,
  });

  final Widget child;
  final GlassTier tier;
  final Color? accent;
  final bool selected;

  /// Package touch physics (press-compress, tap-pop, hold-swell, spring
  /// wobble) via liquid_glass_easy. Null = static lens.
  final easy.LiquidGlassTouch? touch;

  /// The glass without its backdrop: the tint and a hairline rim, drawn over what
  /// is under it. No blur, no shader read, no offscreen pass.
  ///
  /// For glass that is under a fade for a moment (a player's deck during its
  /// flight): behind an opacity the lens samples only what is inside the fade, so
  /// the read costs a pass and shows little. Not for glass over a moving page.
  final bool flat;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final effectiveAccent = accent ?? scheme.primary;

    final easy.LiquidGlassStyle style = selected
        ? GlassMaterials.selected(accent: effectiveAccent)
        : GlassMaterials.forTier(
            tier == GlassTier.none ? GlassTier.floating : tier,
            accent: effectiveAccent,
          );

    if (flat) return _FlatLens(style: style, child: child);
    return easy.LiquidGlassLens(style: style, touch: touch, child: child);
  }
}

/// [LiquidLens] with nothing to read: the style's tint, its corner and a hairline
/// where the rim light is, the child clipped to the same corner the lens clips to.
class _FlatLens extends StatelessWidget {
  const _FlatLens({required this.style, required this.child});

  final easy.LiquidGlassStyle style;
  final Widget child;

  static const Color _rim = Color(0x4DFFFFFF);

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(style.shape?.cornerRadius ?? 0);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.appearance.color,
        borderRadius: radius,
        border: Border.all(color: _rim, width: style.shape?.borderWidth ?? 1),
      ),
      child: ClipRRect(borderRadius: radius, child: child),
    );
  }
}
