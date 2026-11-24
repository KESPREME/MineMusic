import 'package:flutter/material.dart';

/// Two overlapping rings with the overlap filled - the picture of one song
/// joining another. Apple Music's queue uses two overlapping turntables for
/// AutoMix; this is the same idea in the weight of the app's other glyphs.
class TransitionGlyph extends StatelessWidget {
  const TransitionGlyph({super.key, this.size = 20, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: TransitionGlyphPainter(color),
      );
}

class TransitionGlyphPainter extends CustomPainter {
  /// [overlapOf], when given, is read at paint time in place of [overlap], and [repaint] (the
  /// listenable it follows) repaints the glyph without rebuilding anything. [blurSigma] above 0
  /// paints a blurred copy (a glow); 0 is the crisp glyph.
  TransitionGlyphPainter(
    this.color, {
    this.overlap = 1.0,
    this.overlapOf,
    this.blurSigma = 0.0,
    super.repaint,
  });

  final Color color;

  /// 0..1: how far the rings have slid into each other. 1 is the resting glyph;
  /// the Now Playing badge animates it with the mix.
  final double overlap;

  /// Where the overlap comes from when it moves with something (the mix's progress); wins over
  /// [overlap].
  final double Function()? overlapOf;

  /// The blur of a glow copy, in logical pixels; 0 for the glyph itself.
  final double blurSigma;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final r = w * 0.27;
    final apart = w * (0.46 - 0.12 * (overlapOf?.call() ?? overlap).clamp(0.0, 1.0));
    final cy = size.height / 2;
    final left = Offset(w / 2 - apart / 2, cy);
    final right = Offset(w / 2 + apart / 2, cy);

    final a = Path()..addOval(Rect.fromCircle(center: left, radius: r));
    final b = Path()..addOval(Rect.fromCircle(center: right, radius: r));
    final lens = Path.combine(PathOperation.intersect, a, b);

    final blur = blurSigma > 0 ? MaskFilter.blur(BlurStyle.normal, blurSigma) : null;
    canvas.drawPath(
      lens,
      Paint()
        ..color = color.withValues(alpha: 0.38)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true
        ..maskFilter = blur,
    );
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.09
      ..isAntiAlias = true
      ..maskFilter = blur;
    canvas.drawPath(a, ring);
    canvas.drawPath(b, ring);
  }

  @override
  bool shouldRepaint(TransitionGlyphPainter old) =>
      old.color != color ||
      old.overlap != overlap ||
      old.overlapOf != overlapOf ||
      old.blurSigma != blurSigma;
}
