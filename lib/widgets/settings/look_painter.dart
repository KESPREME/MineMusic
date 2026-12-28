// lib/widgets/settings/look_painter.dart
//
// The paint behind the Look miniature: the ground and its washes, three record
// covers, and one glass bar across their lower third. The covers are what the
// glass has to work on: blurred through frosted glass, bent and magnified
// through refraction.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../liquid_switch.dart';

/// Everything about the picture that changes smoothly.
@immutable
class LookColours {
  const LookColours({
    required this.accent,
    required this.washA,
    required this.washB,
    required this.black,
    required this.frost,
  });

  final Color accent;
  final Color washA;
  final Color washB;

  /// 0 the usual ground, 1 pure black.
  final double black;

  /// 0 refracting glass, 1 frosted.
  final double frost;

  static LookColours lerp(LookColours a, LookColours b, double t) =>
      LookColours(
        accent: Color.lerp(a.accent, b.accent, t)!,
        washA: Color.lerp(a.washA, b.washA, t)!,
        washB: Color.lerp(a.washB, b.washB, t)!,
        black: lerpDouble(a.black, b.black, t)!,
        frost: lerpDouble(a.frost, b.frost, t)!,
      );

  @override
  bool operator ==(Object other) =>
      other is LookColours &&
      other.accent == accent &&
      other.washA == washA &&
      other.washB == washB &&
      other.black == black &&
      other.frost == frost;

  @override
  int get hashCode => Object.hash(accent, washA, washB, black, frost);
}

class LookColoursTween extends Tween<LookColours> {
  LookColoursTween({super.begin, super.end});

  @override
  LookColours lerp(double t) => LookColours.lerp(begin!, end!, t);
}

/// The layout, on an 8 point grid, shared by the painter and the text and
/// glyphs drawn over it.
class LookGeometry {
  LookGeometry(this.size);

  final Size size;

  bool get big => size.height >= 200;

  static const double pad = 16;
  static const double gap = 8;

  /// Where the covers start: under the two lines of text.
  double get coverTop => big ? 88 : 72;

  double get coverBottom => size.height - 16;

  Rect cover(int i) {
    final width = (size.width - pad * 2 - gap * 2) / 3;
    return Rect.fromLTRB(pad + i * (width + gap), coverTop,
        pad + i * (width + gap) + width, coverBottom);
  }

  /// One bar across the lower third of the covers.
  Rect get bar {
    final height = big ? 48.0 : 40.0;
    return Rect.fromLTWH(8, size.height - 8 - height, size.width - 16, height);
  }

  Rect get play {
    final side = bar.height - 12;
    return Rect.fromLTWH(bar.right - 6 - side, bar.top + 6, side, side);
  }

  /// The four places in the bar, left of the play disc.
  Offset glyphCentre(int i) {
    final room = play.left - 8 - (bar.left + 4);
    return Offset(bar.left + 4 + room * (i + 0.5) / 4, bar.center.dy);
  }
}

class LookPainter extends CustomPainter {
  LookPainter({required this.colours});

  final LookColours colours;

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

  static const Color _night = Color(0xFF15102B);

  void _ground(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect,
        Paint()..color = _mix(const Color(0xFF17151D), Colors.black, colours.black));
    final light = 1 - colours.black;
    if (light <= 0) return;
    void wash(Color c, Offset at, double radius, double alpha) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(colors: [
            c.withValues(alpha: alpha * light),
            c.withValues(alpha: 0),
          ]).createShader(Rect.fromCircle(center: at, radius: radius)),
      );
    }

    // Dimmed, so white text keeps its contrast over any artwork.
    wash(_mix(colours.washA, Colors.black, 0.35), Offset(size.width * 0.1, 0),
        size.width * 0.85, 0.85);
    wash(_mix(colours.washB, Colors.black, 0.35),
        Offset(size.width, size.height * 0.6), size.width * 0.75, 0.7);
  }

  /// Three record covers, each a small picture in the current colours.
  void _covers(Canvas canvas, LookGeometry g, {double blur = 0}) {
    final soft = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null;
    Paint fill(Rect r, List<Color> colors,
            {Alignment begin = Alignment.topCenter,
            Alignment end = Alignment.bottomCenter}) =>
        Paint()
          ..maskFilter = soft
          ..shader = LinearGradient(begin: begin, end: end, colors: colors)
              .createShader(r);
    Paint flat(Color c) => Paint()
      ..maskFilter = soft
      ..color = c;

    final accent = colours.accent;
    final pale = _mix(accent, Colors.white, 0.55);
    for (var i = 0; i < 3; i++) {
      final r = g.cover(i);
      final shape = RRect.fromRectAndRadius(r, const Radius.circular(16));
      final w = r.width;
      final h = r.height;
      canvas.save();
      canvas.clipRRect(shape);
      Offset at(double x, double y) => Offset(r.left + w * x, r.top + h * y);
      switch (i) {
        case 0: // A sun going down behind two hills.
          canvas.drawRect(r,
              fill(r, [_mix(accent, _night, 0.55), _mix(accent, Colors.white, 0.1)]));
          canvas.drawCircle(at(0.62, 0.36), w * 0.18, flat(pale));
          final far = Path()
            ..moveTo(r.left, r.bottom)
            ..lineTo(at(0, 0.62).dx, at(0, 0.62).dy)
            ..quadraticBezierTo(at(0.3, 0.36).dx, at(0.3, 0.36).dy,
                at(0.68, 0.72).dx, at(0.68, 0.72).dy)
            ..lineTo(at(1, 0.9).dx, at(1, 0.9).dy)
            ..lineTo(r.right, r.bottom)
            ..close();
          canvas.drawPath(far, flat(_mix(accent, _night, 0.66)));
          final near = Path()
            ..moveTo(r.left, r.bottom)
            ..lineTo(at(0.18, 0.88).dx, at(0.18, 0.88).dy)
            ..quadraticBezierTo(at(0.72, 0.46).dx, at(0.72, 0.46).dy,
                at(1, 0.66).dx, at(1, 0.66).dy)
            ..lineTo(r.right, r.bottom)
            ..close();
          canvas.drawPath(near, flat(_mix(accent, _night, 0.82)));
        case 1: // Arcs sweeping out of one corner.
          // Only long curves reach the glass: a small closed shape behind it
          // reads as a blot once it is magnified.
          canvas.drawRect(r, flat(_night));
          final tones = [
            _mix(accent, _night, 0.7),
            _mix(accent, _night, 0.45),
            _mix(accent, _night, 0.18),
            accent,
            pale,
          ];
          for (var k = 0; k < tones.length; k++) {
            canvas.drawCircle(at(1, 0), h * (1.04 - 0.19 * k), flat(tones[k]));
          }
        case 2: // Waves.
          canvas.drawRect(
              r,
              fill(r, [pale, _mix(colours.washB, _night, 0.45)],
                  begin: Alignment.topLeft, end: Alignment.bottomRight));
          for (var k = 0; k < 3; k++) {
            final y = 0.38 + 0.18 * k;
            final wave = Path()
              ..moveTo(at(0, y).dx, at(0, y).dy)
              ..cubicTo(at(0.3, y - 0.16).dx, at(0.3, y - 0.16).dy,
                  at(0.62, y + 0.18).dx, at(0.62, y + 0.18).dy,
                  at(1, y - 0.04).dx, at(1, y - 0.04).dy)
              ..lineTo(r.right, r.bottom)
              ..lineTo(r.left, r.bottom)
              ..close();
            canvas.drawPath(wave, flat(_mix(accent, _night, 0.28 + 0.25 * k)));
          }
      }
      canvas.restore();
      // The light along the top of the sleeve.
      canvas.drawRRect(
        shape.deflate(0.5),
        Paint()
          ..maskFilter = soft
          ..style = PaintingStyle.stroke
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.center,
            colors: [Color(0x59FFFFFF), Color(0x0FFFFFFF)],
          ).createShader(r),
      );
    }
  }

  void _glass(Canvas canvas, Size size, LookGeometry g) {
    final shape = RRect.fromRectAndRadius(
        g.bar, Radius.circular(g.bar.height / 2));
    final frost = colours.frost;
    canvas.save();
    canvas.clipRRect(shape);
    _ground(canvas, size);
    // A lens shows what is underneath larger and pulled off its line; frost
    // leaves only its colour.
    final lens = 1 - frost;
    final c = g.bar.center;
    canvas.translate(c.dx, c.dy);
    canvas.scale(1 + 0.025 * lens, 1 + 0.32 * lens);
    canvas.translate(-c.dx, -c.dy);
    _covers(canvas, g, blur: 10 * frost);
    canvas.restore();

    // The tint: enough for the glyphs to read on any cover.
    canvas.drawRRect(
        shape,
        Paint()
          ..color = _mix(
              const Color(0x4D0C0A12), const Color(0x730C0A12), frost));
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.center,
          colors: [Color(0x26FFFFFF), Color(0x00FFFFFF)],
        ).createShader(g.bar),
    );

    // Refraction has a bright, directional rim; frost an even, quiet one.
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = lerpDouble(1.4, 1, frost)!
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          _mix(const Color(0xD9FFFFFF), const Color(0x3DFFFFFF), frost),
          _mix(const Color(0x1FFFFFFF), const Color(0x2EFFFFFF), frost),
          _mix(const Color(0x1FFFFFFF), const Color(0x2EFFFFFF), frost),
          _mix(const Color(0xA6FFFFFF), const Color(0x33FFFFFF), frost),
        ],
        stops: const [0, 0.22, 0.78, 1],
      ).createShader(g.bar);
    canvas.drawRRect(shape.deflate(0.6), rim);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final g = LookGeometry(size);
    _ground(canvas, size);
    _covers(canvas, g);
    _glass(canvas, size, g);

    // The tab you are on.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: g.glyphCentre(0),
              width: math.min(48, g.bar.height),
              height: g.bar.height - 12),
          Radius.circular(g.bar.height / 2)),
      Paint()..color = const Color(0x2EFFFFFF),
    );

    // On a black page the picture needs an edge of its own.
    if (colours.black > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(24))
            .deflate(0.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.white.withValues(alpha: 0.14 * colours.black),
      );
    }

    // Play, in the accent.
    final c = g.play.center;
    final r = g.play.width / 2;
    canvas.drawCircle(c, r, Paint()..color = colours.accent);
    final s = r * 0.42;
    canvas.drawPath(
      Path()
        ..moveTo(c.dx - s * 0.62, c.dy - s)
        ..lineTo(c.dx + s * 0.98, c.dy)
        ..lineTo(c.dx - s * 0.62, c.dy + s)
        ..close(),
      Paint()..color = LiquidSwitch.inkOn(colours.accent),
    );
  }

  @override
  bool shouldRepaint(LookPainter old) => old.colours != colours;
}
