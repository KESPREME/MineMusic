// An emblem for each listening style, drawn here: one family of a plate and a
// bold glyph in two colours. Colours and the plate's outline come from the
// caller, so both themes draw them. [grow] is the story's own clock: the glyph
// moves once as the page opens, and only paint follows it.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/replay/replay_recap.dart';

class HabitEmblem extends StatelessWidget {
  const HabitEmblem({
    super.key,
    required this.habit,
    required this.plate,
    required this.fill,
    required this.ink,
    required this.accent,
    this.rim,
    this.grow = kAlwaysCompleteAnimation,
    this.size = 200,
  });

  final ListeningHabit habit;

  /// The outline behind the glyph, filled with [fill] and, with [rim], edged.
  final ShapeBorder plate;
  final Color fill;
  final Color? rim;

  /// The glyph's two colours.
  final Color ink;
  final Color accent;
  final Animation<double> grow;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${habit.title} emblem',
        image: true,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.square(size),
            painter: _EmblemPainter(
                habit, plate, fill, rim, ink, accent, grow),
          ),
        ),
      );
}

class _EmblemPainter extends CustomPainter {
  _EmblemPainter(this.habit, this.plate, this.fill, this.rim, this.ink,
      this.accent, this.grow)
      : super(repaint: grow);

  final ListeningHabit habit;
  final ShapeBorder plate;
  final Color fill;
  final Color? rim;
  final Color ink;
  final Color accent;
  final Animation<double> grow;

  /// The one stroke of the family, on a glyph 100 across.
  static const double _stroke = 7.5;

  Paint get _ink => Paint()..color = ink;
  Paint get _accent => Paint()..color = accent;

  Paint _line(Color color, [double width = _stroke]) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & size;
    final outline = plate.getOuterPath(whole);
    canvas.drawPath(outline, Paint()..color = fill);
    if (rim case final edge?) {
      canvas.drawPath(outline, _line(edge, 1));
    }
    // From here the glyph is drawn 100 across, its middle at zero.
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.shortestSide / 150);
    final t = grow.value.clamp(0.0, 1.0);
    switch (habit) {
      case ListeningHabit.night:
        _night(canvas, t);
      case ListeningHabit.morning:
        _morning(canvas, t);
      case ListeningHabit.weekend:
        _weekend(canvas, t);
      case ListeningHabit.loyal:
        _loyal(canvas, t);
      case ListeningHabit.repeat:
        _repeat(canvas, t);
      case ListeningHabit.explorer:
        _explorer(canvas, t);
      case ListeningHabit.allRounder:
        _allRounder(canvas, t);
    }
  }

  /// A crescent and two stars.
  void _night(Canvas canvas, double t) {
    canvas.save();
    canvas.rotate((1 - t) * .6);
    final moon = Path.combine(
      PathOperation.difference,
      Path()
        ..addOval(
            Rect.fromCircle(center: const Offset(-6, 4), radius: 38)),
      Path()
        ..addOval(
            Rect.fromCircle(center: const Offset(14, -14), radius: 33)),
    );
    canvas.drawPath(moon, _ink);
    canvas.restore();
    _star(canvas, const Offset(22, -20), 17 * t);
    _star(canvas, const Offset(36, 10), 9 * t);
  }

  void _star(Canvas canvas, Offset at, double r) {
    final k = r * .22;
    canvas.drawPath(
      Path()
        ..moveTo(at.dx, at.dy - r)
        ..quadraticBezierTo(at.dx + k, at.dy - k, at.dx + r, at.dy)
        ..quadraticBezierTo(at.dx + k, at.dy + k, at.dx, at.dy + r)
        ..quadraticBezierTo(at.dx - k, at.dy + k, at.dx - r, at.dy)
        ..quadraticBezierTo(at.dx - k, at.dy - k, at.dx, at.dy - r),
      _accent,
    );
  }

  /// A sun coming up over the horizon.
  void _morning(Canvas canvas, double t) {
    const horizon = 16.0;
    canvas.save();
    canvas.clipRect(const Rect.fromLTRB(-75, -75, 75, horizon - 5));
    final sun = Offset(0, horizon + (1 - t) * 30);
    canvas.drawCircle(sun, 25, _accent);
    for (var i = 0; i < 5; i++) {
      final angle = math.pi * (1 + (i + .5) / 5);
      final way = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(sun + way * 35, sun + way * 45, _line(ink));
    }
    canvas.restore();
    canvas.drawLine(const Offset(-44, horizon), const Offset(44, horizon),
        _line(ink));
    canvas.drawLine(const Offset(-24, horizon + 17),
        const Offset(24, horizon + 17), _line(ink));
  }

  /// A calendar leaf with its two days off.
  void _weekend(Canvas canvas, double t) {
    canvas.drawRRect(
        RRect.fromRectAndRadius(const Rect.fromLTRB(-38, -32, 38, 38),
            const Radius.circular(14)),
        _line(ink));
    canvas.drawLine(
        const Offset(-38, -12), const Offset(38, -12), _line(ink));
    for (final x in const [-18.0, 18.0]) {
      canvas.drawLine(Offset(x, -42), Offset(x, -28), _line(ink));
    }
    for (final (i, x) in const [-13.0, 13.0].indexed) {
      // Saturday, then Sunday.
      final side = 20 * ((t * 1.5) - i * .5).clamp(0.0, 1.0);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: Offset(x, 13), width: side, height: side),
              const Radius.circular(6)),
          _accent);
    }
  }

  /// A heart holding a smaller one: the few it keeps.
  void _loyal(Canvas canvas, double t) {
    canvas.save();
    canvas.scale(.72 + .28 * t);
    final heart = Path()
      ..moveTo(0, 38)
      ..cubicTo(-20, 24, -45, 6, -45, -15)
      ..cubicTo(-45, -31, -33, -40, -22, -40)
      ..cubicTo(-12, -40, -4, -34, 0, -25)
      ..cubicTo(4, -34, 12, -40, 22, -40)
      ..cubicTo(33, -40, 45, -31, 45, -15)
      ..cubicTo(45, 6, 20, 24, 0, 38)
      ..close();
    canvas.drawPath(heart, _ink);
    canvas.translate(0, -5);
    canvas.scale(.46);
    canvas.drawPath(heart, _accent);
    canvas.restore();
  }

  /// The loop of the repeat button round a dot.
  void _repeat(Canvas canvas, double t) {
    canvas.drawCircle(Offset.zero, 12, _accent);
    canvas.save();
    canvas.rotate((t - 1) * math.pi);
    const r = 35.0;
    for (var i = 0; i < 2; i++) {
      final start = math.pi * i + .35;
      const sweep = math.pi - .95;
      canvas.drawArc(Rect.fromCircle(center: Offset.zero, radius: r), start,
          sweep, false, _line(ink, 9));
      // The head points on the way round.
      final end = start + sweep;
      final at = Offset(math.cos(end), math.sin(end)) * r;
      final way = Offset(-math.sin(end), math.cos(end));
      final out = Offset(math.cos(end), math.sin(end));
      canvas.drawPath(
        Path()
          ..addPolygon([
            at + way * 17,
            at + out * 13,
            at - out * 13,
          ], true),
        _ink,
      );
    }
    canvas.restore();
  }

  /// A compass whose needle finds north-east.
  void _explorer(Canvas canvas, double t) {
    canvas.drawCircle(Offset.zero, 42, _line(ink));
    canvas.save();
    canvas.rotate(math.pi / 4 - (1 - t) * math.pi * .75);
    canvas.drawPath(
        Path()
          ..addPolygon(const [Offset(0, -30), Offset(13, 0), Offset(-13, 0)],
              true),
        _accent);
    canvas.drawPath(
        Path()
          ..addPolygon(
              const [Offset(0, 30), Offset(13, 0), Offset(-13, 0)], true),
        _ink);
    canvas.drawCircle(Offset.zero, 6, _ink);
    canvas.drawCircle(Offset.zero, 2.5, _accent);
    canvas.restore();
  }

  /// Six equal parts round a middle, none above another.
  void _allRounder(Canvas canvas, double t) {
    canvas.drawCircle(Offset.zero, 13, _ink);
    canvas.save();
    canvas.rotate((t - 1) * math.pi / 3);
    final reach = 16 + 18 * t;
    for (var i = 0; i < 6; i++) {
      final angle = -math.pi / 2 + i * math.pi / 3;
      canvas.drawCircle(Offset(math.cos(angle), math.sin(angle)) * reach, 12,
          i.isEven ? _accent : _ink);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_EmblemPainter old) =>
      old.habit != habit ||
      old.plate != plate ||
      old.fill != fill ||
      old.rim != rim ||
      old.ink != ink ||
      old.accent != accent;
}
