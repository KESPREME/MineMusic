import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as classic;

import '../../theme/glass_tokens.dart';
import '../tokens/space.dart';
import 'glass_materials.dart';
import 'painted_glass.dart';

export 'glass_materials.dart' show GlassTier, GlassPlacement, glassPlacementFor;

/// The one glass surface every screen should use.
///
/// Engine note: this widget routes every tier through the proven
/// liquid_glass_widgets shader container. For brand-new shell components
/// (nav morph pill, mini-player) that are authored with lens-safe children,
/// use [LiquidLens] from `lens_surface.dart` to get liquid_glass_easy's
/// live-backdrop refraction instead.
///
/// Rules encoded here (do not violate from call sites):
///  * GlassTier.none renders plain grounded content — no blur at all.
///  * GlassPlacement.content renders painted glass: no backdrop, no shader.
///    [placement] defaults by tier ([glassPlacementFor]): cards are content.
///  * Only GlassPlacement.floating glass reads what is behind it.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.tier = GlassTier.card,
    this.borderRadius = Radii.large,
    this.padding,
    this.accent,
    this.selected = false,
    this.placement,
    this.overArtwork = false,
  });

  final Widget child;
  final GlassTier tier;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;

  /// Override the theme accent (used for selected-state edge light).
  final Color? accent;

  /// Selected state — denser fill + stronger displacement (§21).
  final bool selected;

  /// Painted in the page or live over moving content; by tier when null.
  final GlassPlacement? placement;

  /// Painted glass lying on a picture: a denser tint keeps the glyph readable.
  final bool overArtwork;

  @override
  Widget build(BuildContext context) {
    if (tier == GlassTier.none) {
      return Padding(padding: padding ?? EdgeInsets.zero, child: child);
    }

    if ((placement ?? glassPlacementFor(tier)) == GlassPlacement.content) {
      return PaintedGlass(
        borderRadius: borderRadius,
        look: tier == GlassTier.card ? PaintedGlassLook.card : PaintedGlassLook.lit,
        overArtwork: overArtwork,
        selected: selected,
        padding: padding,
        child: child,
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final effectiveAccent = accent ?? scheme.primary;

    final bool isFloating = tier == GlassTier.floating;
    final bool isSheet = tier == GlassTier.sheet;
    final bool isRich = tier == GlassTier.rich;
    // A card only gets here when a call site floats it.
    final bool isCard = tier == GlassTier.card;

    final settings = classic.LiquidGlassSettings(
      blur: isSheet
          ? GlassTokens.blurSheet
          : isFloating || isRich
              ? GlassTokens.blurFloating
              : GlassTokens.blurCard,
      thickness: isSheet
          ? GlassTokens.thicknessSheet
          : isFloating || isRich
              ? GlassTokens.thicknessFloating
              : GlassTokens.thicknessCard,
      glassColor: selected
          ? GlassTokens.glassTint(effectiveAccent).withValues(alpha: 0.22)
          : GlassTokens.glassTint(effectiveAccent),
      refractiveIndex: isSheet || isFloating || isRich
          ? GlassTokens.refractiveFloating
          : GlassTokens.refractiveCard,
      lightIntensity: isFloating || isSheet || isRich
          ? GlassTokens.lightChrome
          : GlassTokens.lightCard,
      fresnelStrength: isFloating || isSheet || isRich
          ? GlassTokens.fresnelChrome
          : GlassTokens.fresnelCard,
      edgeAbsorption: isFloating || isSheet || isRich
          ? GlassTokens.edgeAbsorptionChrome
          : GlassTokens.edgeAbsorptionCard,
      chromaticAberration: isFloating || isSheet || isRich
          ? GlassTokens.chromaticChrome
          : GlassTokens.chromaticCard,
      saturation: GlassTokens.glassSaturation,
      glowIntensity: GlassTokens.glassGlowIntensity,
      shadowElevation: isCard ? 0.6 : 1.0,
    );

    final quality =
        isCard ? classic.GlassQuality.minimal : classic.GlassQuality.standard;

    final surface = classic.GlassContainer(
      shape: classic.LiquidRoundedSuperellipse(borderRadius: borderRadius),
      settings: settings,
      quality: quality,
      clipBehavior: Clip.antiAlias,
      padding: padding,
      child: child,
    );

    // Isolate repaints for scrollable cards so the shader doesn't rebuild
    // each frame.
    if (isCard) return RepaintBoundary(child: surface);
    return surface;
  }
}
