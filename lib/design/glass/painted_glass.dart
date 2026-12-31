// lib/design/glass/painted_glass.dart
//
// GLASS WITHOUT A BACKDROP.
//
// Live glass reads what is behind it: one BackdropFilter per surface, each an
// extra GPU pass on every frame that is drawn, whether the surface moved or not.
// Glass that sits IN a page has nothing to read but the ambient backdrop, which
// is a soft gradient: blurring it gives the same pixels back. So that glass is
// painted: the same shape, tint, rim light and inner light, as plain draws with
// no backdrop, no save layer and no fragment shader.
//
// The colours are the ones liquid_glass_widgets puts on a dark theme: worked out
// from its shader and rim painter for the GlassTokens this app passes, then
// matched against phone screenshots of the live surfaces, so a painted surface
// and a live one side by side read as one material.
//
// Glass that floats over moving content stays live (GlassPlacement.floating).

import 'package:flutter/material.dart';

/// Which of the two live looks a painted surface copies.
enum PaintedGlassLook {
  /// The package's minimal tier (cards, small discs, toggles): a flat thin white
  /// tint and a rim so faint it only shows at the upper left and lower right.
  card,

  /// The package's standard tier (round header buttons, pills): the tint is a
  /// little brighter at the top, and the rim is a clear hairline all round.
  lit,
}

/// Glass drawn with a [CustomPainter] instead of a backdrop.
class PaintedGlass extends StatelessWidget {
  const PaintedGlass({
    super.key,
    required this.child,
    required this.borderRadius,
    this.look = PaintedGlassLook.card,
    this.overArtwork = false,
    this.selected = false,
    this.padding,
    this.clipBehavior = Clip.antiAlias,
  });

  final Widget child;

  /// Corner radius of the superellipse; clamped to half the shorter side.
  final double borderRadius;

  final PaintedGlassLook look;

  /// The surface sits on a picture and nothing blurs it: a darker body and a
  /// soft shadow keep the glyph readable.
  final bool overArtwork;

  /// The denser tint of a selected control.
  final bool selected;

  final EdgeInsetsGeometry? padding;

  /// Clips [child] to the glass shape, as the live surface does.
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    Widget content = child;
    if (padding != null) content = Padding(padding: padding!, child: content);
    if (clipBehavior != Clip.none) {
      content = ClipRSuperellipse(
        borderRadius: BorderRadius.circular(borderRadius),
        clipBehavior: clipBehavior,
        child: content,
      );
    }
    return CustomPaint(
      painter: PaintedGlassPainter(
        borderRadius: borderRadius,
        look: look,
        overArtwork: overArtwork,
        selected: selected,
      ),
      child: content,
    );
  }
}

/// The painting of [PaintedGlass]: shadow (on artwork only), body, rim.
@visibleForTesting
class PaintedGlassPainter extends CustomPainter {
  const PaintedGlassPainter({
    required this.borderRadius,
    required this.look,
    this.overArtwork = false,
    this.selected = false,
  });

  final double borderRadius;
  final PaintedGlassLook look;
  final bool overArtwork;
  final bool selected;

  // The lit look's body: the shader's frost floor and ambient darkening, which
  // add up to a light grey that thins towards the bottom.
  static const Color litTop = Color(0x28767676);
  static const Color litBottom = Color(0x30646464);

  // The card look's body: GlassTokens.glassTint plus what the live surface's
  // second, saturating pass lifts a dark backdrop by.
  static const Color cardTint = Color(0x16FFFFFF);

  static const Color selectedTint = Color(0x22FFFFFF);
  // Dense enough that lettering in the picture, which live glass would blur away,
  // does not compete with the glyph.
  static const Color artworkScrim = Color(0x99000000);
  static const Color artworkShadow = Color(0x47000000);

  // Rim of the lit look: a grey hairline, brighter where the light (from the
  // upper left) catches it and, less, where it leaves.
  static const Color litRim = Color(0x8A707070);
  static const Color litRimKey = Color(0x82A8A8A8);
  static const Color litRimKick = Color(0x7A8C8C8C);
  static const double litRimWidth = 1.0;

  // Rim of the card look: only the two lit corners show.
  static const Color cardRimLit = Color(0x14FFFFFF);
  static const Color cardRimDim = Color(0x05FFFFFF);
  static const double cardRimWidth = 0.65;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final radius = borderRadius.clamp(0.0, size.shortestSide / 2);
    final shape = RSuperellipse.fromRectAndRadius(rect, Radius.circular(radius));
    final lit = look == PaintedGlassLook.lit;

    if (overArtwork) {
      // A blurred rounded rect is drawn analytically by Impeller: no blur pass.
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect.shift(const Offset(0, 3)), Radius.circular(radius)),
        Paint()
          ..color = artworkShadow
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawRSuperellipse(shape, Paint()..color = artworkScrim);
    }

    final body = Paint();
    if (selected) {
      body.color = selectedTint;
    } else if (lit) {
      body.shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [litTop, litBottom],
      ).createShader(rect);
    } else {
      body.color = cardTint;
    }
    canvas.drawRSuperellipse(shape, body);

    final width = lit ? litRimWidth : cardRimWidth;
    if (size.shortestSide <= width * 2) return;
    // Inside the shape, so the rim's outer edge is the glass's edge.
    canvas.drawRSuperellipse(
      RSuperellipse.fromRectAndRadius(
        rect.deflate(width / 2),
        Radius.circular((radius - width / 2).clamp(0.0, radius)),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: lit
              ? const [litRimKey, litRim, litRim, litRimKick]
              : const [cardRimLit, cardRimDim, cardRimDim, cardRimLit],
          // The light sits on the corner arcs; the straight edges keep the base.
          stops: lit ? const [0.14, 0.27, 0.73, 0.86] : const [0.0, 0.42, 0.58, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(PaintedGlassPainter old) =>
      old.borderRadius != borderRadius ||
      old.look != look ||
      old.overArtwork != overArtwork ||
      old.selected != selected;
}
