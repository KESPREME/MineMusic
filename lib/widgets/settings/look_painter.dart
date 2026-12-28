// lib/widgets/settings/look_painter.dart
//
// The paint behind the Look miniature: the ground and its washes, a couple of
// list rows scrolling under the dock, and the dock itself as plain paint. The
// rows are what the glass has to work on: blurred through frosted glass, bent
// and magnified through refraction.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/glass_theme.dart';

@immutable
class LookColours {
  const LookColours({
    required this.accent,
    required this.washA,
    required this.washB,
  });

  final Color accent;
  final Color washA;
  final Color washB;

  static LookColours lerp(LookColours a, LookColours b, double t) =>
      LookColours(
        accent: Color.lerp(a.accent, b.accent, t)!,
        washA: Color.lerp(a.washA, b.washA, t)!,
        washB: Color.lerp(a.washB, b.washB, t)!,
      );

  @override
  bool operator ==(Object other) =>
      other is LookColours &&
      other.accent == accent &&
      other.washA == washA &&
      other.washB == washB;

  @override
  int get hashCode => Object.hash(accent, washA, washB);
}

class LookColoursTween extends Tween<LookColours> {
  LookColoursTween({super.begin, super.end});

  @override
  LookColours lerp(double t) => LookColours.lerp(begin!, end!, t);
}

/// Where the dock sits, shared by the painter and the glyphs on top of it.
class LookGeometry {
  LookGeometry(this.size);

  final Size size;

  double get _dock => size.height >= 150 ? 42 : 36;

  double get _top => size.height - 12 - _dock;

  Rect get play => Rect.fromLTWH(size.width - 14 - _dock, _top, _dock, _dock);

  Rect get search =>
      Rect.fromLTWH(pill.right + 8, _top, _dock, _dock);

  Rect get pill => Rect.fromLTWH(
      14, _top, math.min(156, size.width - 14 * 2 - 2 * _dock - 8 - 16), _dock);

  Offset glyphCentre(int i) =>
      Offset(pill.left + pill.width * (i + 0.5) / 3, pill.center.dy);
}

class LookPainter extends CustomPainter {
  LookPainter({
    required this.colours,
    required this.amoled,
    required this.frosted,
  });

  final LookColours colours;
  final bool amoled;
  final bool frosted;

  /// Washes are dimmed so white text keeps its contrast over any artwork.
  static Color _dim(Color c) => Color.lerp(c, Colors.black, 0.3)!;

  void _ground(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect, Paint()..color = amoled ? Colors.black : const Color(0xFF17151D));
    if (amoled) return;
    void wash(Color c, Offset at, double radius, double alpha) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(colors: [
            c.withValues(alpha: alpha),
            c.withValues(alpha: 0),
          ]).createShader(Rect.fromCircle(center: at, radius: radius)),
      );
    }

    wash(_dim(colours.washA), Offset(size.width * 0.08, 0), size.width * 0.82,
        0.85);
    wash(_dim(colours.washB), Offset(size.width * 0.98, size.height * 0.7),
        size.width * 0.7, 0.7);
  }

  /// A shelf of covers passing under the dock: what the glass has to work on.
  void _shelf(Canvas canvas, Size size, LookGeometry g, {double blur = 0}) {
    final paint = Paint()
      ..maskFilter =
          blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null;
    final side = g.pill.height;
    final top = g.pill.top - side * 0.22;
    final a = colours.accent;
    final covers = <List<Color>>[
      [a, _dim(colours.washA)],
      [_dim(colours.washB), const Color(0xFF2B2145)],
      [Color.lerp(a, Colors.white, 0.35)!, _dim(a)],
      [const Color(0xFF24303F), _dim(colours.washB)],
      [_dim(colours.washA), a],
    ];
    var x = 20.0;
    for (var i = 0; x < size.width - 8; i++, x += side + 9) {
      final cover = Rect.fromLTWH(x, top, side, side);
      paint.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: covers[i % covers.length],
      ).createShader(cover);
      canvas.drawRRect(
          RRect.fromRectAndRadius(cover, const Radius.circular(9)), paint);
    }
  }

  void _glass(Canvas canvas, Size size, LookGeometry g, RRect shape) {
    canvas.save();
    canvas.clipRRect(shape);
    _ground(canvas, size);
    if (frosted) {
      _shelf(canvas, size, g, blur: 7);
      canvas.drawRRect(shape, Paint()..color = const Color(0x1CFFFFFF));
    } else {
      // A lens: what is underneath is seen larger, and pulled off its line.
      final c = shape.center;
      canvas.translate(c.dx, c.dy);
      canvas.scale(1.14, 1.34);
      canvas.translate(-c.dx, -c.dy);
      _shelf(canvas, size, g);
      canvas.drawRRect(shape, Paint()..color = const Color(0x0DFFFFFF));
    }
    canvas.restore();

    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (frosted) {
      rim.color = const Color(0x2EFFFFFF);
    } else {
      rim
        ..strokeWidth = 1.3
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xB3FFFFFF),
            Color(0x14FFFFFF),
            Color(0x14FFFFFF),
            Color(0x80FFFFFF),
          ],
          stops: [0, 0.3, 0.7, 1],
        ).createShader(shape.outerRect);
    }
    canvas.drawRRect(shape.deflate(0.5), rim);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final g = LookGeometry(size);
    _ground(canvas, size);
    _shelf(canvas, size, g);

    final round = Radius.circular(g.pill.height / 2);
    _glass(canvas, size, g, RRect.fromRectAndRadius(g.pill, round));
    _glass(canvas, size, g, RRect.fromRectAndRadius(g.search, round));
    // The tab you are on.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: g.glyphCentre(0),
              width: g.pill.width / 3 - 4,
              height: g.pill.height - 8),
          round),
      Paint()..color = const Color(0x1FFFFFFF),
    );

    // Play, in the accent.
    final c = g.play.center;
    final r = g.play.width / 2;
    canvas.drawCircle(
        c.translate(0, 3),
        r - 2,
        Paint()
          ..color = colours.accent.withValues(alpha: 0.4)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    canvas.drawCircle(c, r, Paint()..color = colours.accent);
    final s = r * 0.42;
    canvas.drawPath(
      Path()
        ..moveTo(c.dx - s * 0.62, c.dy - s)
        ..lineTo(c.dx + s * 0.98, c.dy)
        ..lineTo(c.dx - s * 0.62, c.dy + s)
        ..close(),
      Paint()..color = GlassTheme.onAccent(colours.accent),
    );
  }

  @override
  bool shouldRepaint(LookPainter old) =>
      old.colours != colours ||
      old.amoled != amoled ||
      old.frosted != frosted;
}
