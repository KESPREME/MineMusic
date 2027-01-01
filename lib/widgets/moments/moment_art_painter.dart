// The card's drawing, one per moment, on a square of 72 units.
//
// [reveal] runs 0 to 1 once; at 1 it is the still picture. Gradients and alpha
// only: no blur, no saved layer.

import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/animation.dart';
import 'package:flutter/rendering.dart';

import '../../design/tokens/motion.dart';
import '../../services/moments/moment.dart';
import 'moment_palette.dart';

typedef _P = MomentPalette;

const double _unit = 72;

class MomentArtPainter extends CustomPainter {
  MomentArtPainter(this.kind, this.reveal) : super(repaint: reveal);

  final MomentKind kind;
  final Animation<double> reveal;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final side = size.shortestSide;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    canvas.scale(side / _unit);
    final t = reveal.value.clamp(0.0, 1.0);
    switch (kind) {
      case MomentKind.diwali:
        _diwali(canvas, t);
      case MomentKind.holi:
        _holi(canvas, t);
      case MomentKind.newYear:
        _newYear(canvas, t);
      case MomentKind.valentines:
        _valentines(canvas, t);
      case MomentKind.christmas:
        _christmas(canvas, t);
      case MomentKind.independenceDay:
        _independence(canvas, t);
      case MomentKind.republicDay:
        _republic(canvas, t);
      case MomentKind.worldMusicDay:
        _wave(canvas, t);
      case MomentKind.yearInReview:
        _year(canvas, t);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(MomentArtPainter old) =>
      old.kind != kind || old.reveal != reveal;
}

// ── Shared strokes ──────────────────────────────────────────────────────────

const Rect _tile = Rect.fromLTWH(0, 0, _unit, _unit);

/// Where [t] is within [from]..[to], eased.
double _at(double t, double from, double to) =>
    Motion.enter.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

/// A fixed scatter: the same number for the same seed, every frame.
double _noise(int seed) {
  final v = math.sin(seed * 127.1 + 311.7) * 43758.5453;
  return v - v.floorToDouble();
}

void _ground(Canvas canvas, Color top, Color bottom) => canvas.drawRect(
    _tile,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [top, bottom],
      ).createShader(_tile));

/// Light falling off from a point.
void _glow(Canvas canvas, Offset c, double radius, Color color, double alpha) {
  if (alpha <= 0) return;
  final rect = Rect.fromCircle(center: c, radius: radius);
  canvas.drawCircle(
      c,
      radius,
      Paint()
        ..shader = RadialGradient(colors: [
          color.withValues(alpha: alpha),
          color.withValues(alpha: alpha * 0.35),
          color.withValues(alpha: 0),
        ], stops: const [
          0,
          0.45,
          1
        ]).createShader(rect));
}

void _dot(Canvas canvas, Offset c, double r, Color color, [double alpha = 1]) {
  if (alpha <= 0 || r <= 0) return;
  canvas.drawCircle(c, r, Paint()..color = color.withValues(alpha: alpha));
}

/// A four-pointed glint.
void _glint(Canvas canvas, Offset c, double r, Color color, double alpha) {
  if (alpha <= 0 || r <= 0) return;
  const pinch = 0.16;
  final path = Path()
    ..moveTo(c.dx, c.dy - r)
    ..quadraticBezierTo(c.dx + r * pinch, c.dy - r * pinch, c.dx + r, c.dy)
    ..quadraticBezierTo(c.dx + r * pinch, c.dy + r * pinch, c.dx, c.dy + r)
    ..quadraticBezierTo(c.dx - r * pinch, c.dy + r * pinch, c.dx - r, c.dy)
    ..quadraticBezierTo(c.dx - r * pinch, c.dy - r * pinch, c.dx, c.dy - r)
    ..close();
  canvas.drawPath(path, Paint()..color = color.withValues(alpha: alpha));
}

// ── Diwali: three lamps, lit one after another ──────────────────────────────

/// One diya about 30 wide, its rim's middle at [at].
void _diya(Canvas canvas, Offset at, double scale, double flame) {
  canvas.save();
  canvas.translate(at.dx, at.dy);
  canvas.scale(scale);

  // The light it throws, under the clay.
  const wick = Offset(11.5, -2.5);
  _glow(canvas, wick + const Offset(0, -6), 20, _P.flameBase, 0.55 * flame);
  _glow(canvas, const Offset(1, 8), 17, _P.flameMid, 0.18 * flame);

  // The bowl, drawn out to a lip where the wick lies.
  final bowl = Path()
    ..moveTo(-13, 0)
    ..cubicTo(-11.5, 7.5, -6, 11, 0, 11)
    ..cubicTo(7, 11, 11, 5.5, 15.5, -2.5)
    ..cubicTo(9, 0.5, 5, 2.6, -1, 2.6)
    ..cubicTo(-6, 2.6, -11, 1.8, -13, 0)
    ..close();
  canvas.drawPath(
      bowl,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_P.clayLight, _P.clayDark],
        ).createShader(const Rect.fromLTRB(-13, -2, 15, 11)));
  // The foot.
  canvas.drawOval(const Rect.fromLTRB(-5, 9.6, 5, 12.4),
      Paint()..color = _P.clayDark);
  // Oil, and the brass line of the rim.
  final oil = Path()
    ..moveTo(-13, 0)
    ..cubicTo(-9, -3.4, 7, -3.8, 15.5, -2.5)
    ..cubicTo(9, 0.5, 5, 2.6, -1, 2.6)
    ..cubicTo(-6, 2.6, -11, 1.8, -13, 0)
    ..close();
  canvas.drawPath(oil, Paint()..color = _P.oil);
  canvas.drawPath(
      oil,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..strokeJoin = StrokeJoin.round
        ..color = _P.brass);
  // A painted row of dots on the belly.
  for (final (i, x) in const [-7.0, -3.5, 0.0, 3.5, 7.0].indexed) {
    _dot(canvas, Offset(x, 5.6 + (i == 0 || i == 4 ? -0.8 : (i == 2 ? 0.5 : 0))),
        0.75, _P.brass, 0.9);
  }

  if (flame > 0) {
    canvas.translate(wick.dx, wick.dy);
    canvas.scale(0.4 + 0.6 * flame);
    Path drop(double w, double h, double lean) => Path()
      ..moveTo(0, 1)
      ..cubicTo(-w, 0, -w * 0.9, -h * 0.45, lean, -h)
      ..cubicTo(w * 0.35, -h * 0.55, w * 1.15, -h * 0.28, 0, 1)
      ..close();
    canvas.drawPath(
        drop(4.6, 15, 1.2),
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              _P.flameBase.withValues(alpha: flame),
              _P.flameMid.withValues(alpha: flame),
            ],
          ).createShader(const Rect.fromLTRB(-5, -15, 5, 1)));
    canvas.drawPath(drop(2.4, 8.5, 0.5),
        Paint()..color = _P.flameCore.withValues(alpha: flame));
  }
  canvas.restore();
}

void _diwali(Canvas canvas, double t) {
  _ground(canvas, _P.diwaliSky, _P.diwaliNight);
  final first = _at(t, 0.04, 0.42);
  final second = _at(t, 0.3, 0.68);
  final third = _at(t, 0.56, 0.94);
  _glow(canvas, const Offset(36, 60), 44, _P.flameBase,
      0.1 + 0.16 * (first + second + third) / 3);

  // Sparks high up, as the lamps come on.
  for (final (i, p) in const [
    Offset(13, 13),
    Offset(35, 8),
    Offset(61, 16),
    Offset(47, 22),
    Offset(23, 24),
  ].indexed) {
    _glint(canvas, p, i.isEven ? 2.4 : 1.5, _P.brass,
        0.75 * _at(t, 0.35 + i * 0.08, 0.7 + i * 0.06));
  }

  _diya(canvas, const Offset(17, 42), 0.74, first);
  _diya(canvas, const Offset(51, 42), 0.74, third);
  _diya(canvas, const Offset(34, 55), 1.08, second);

  // A thread of rangoli dots along the floor.
  for (var i = 0; i < 9; i++) {
    final x = 12 + i * 6.0;
    final y = 66.5 + 2.2 * math.sin(i / 8 * math.pi);
    _dot(canvas, Offset(x, y), i.isEven ? 0.9 : 0.6, _P.brass, 0.55);
  }
}

// ── Holi: powder thrown, blooming ───────────────────────────────────────────

/// A burst of gulal at [c]: an uneven soft heart, a cloud of grains thinning
/// outwards, and a few plumes flung further.
void _powder(
    Canvas canvas, Offset c, double r, Color color, int seed, double p) {
  if (p <= 0) return;
  final grown = r * (0.3 + 0.7 * p);
  for (var i = 0; i < 6; i++) {
    final at = c +
        Offset.fromDirection(_noise(seed * 7 + i) * 2 * math.pi,
            grown * 0.5 * _noise(seed * 19 + i));
    _glow(canvas, at, grown * (0.65 + 0.5 * _noise(seed * 3 + i)), color,
        (i == 0 ? 0.9 : 0.5) * p);
  }
  // Grains in three sizes, each drawn in one go.
  final grains = [<Offset>[], <Offset>[], <Offset>[]];
  for (var i = 0; i < 260; i++) {
    // Dense at the middle, rare far out.
    final spread = math.sqrt(-2 * math.log(0.02 + 0.98 * _noise(seed * 97 + i)));
    final angle = _noise(seed * 53 + i) * 2 * math.pi;
    final size = _noise(seed * 11 + i);
    grains[size < 0.62 ? 0 : (size < 0.92 ? 1 : 2)]
        .add(c + Offset.fromDirection(angle, grown * 0.56 * spread));
  }
  for (var plume = 0; plume < 4; plume++) {
    final heading = (plume + _noise(seed + plume) * 0.7) / 4 * 2 * math.pi;
    for (var i = 0; i < 22; i++) {
      final far = _noise(seed * 31 + plume * 41 + i);
      final sway = (_noise(seed * 13 + plume * 23 + i) - 0.5) * 0.55 * far;
      grains[far > 0.8 ? 1 : 0].add(c +
          Offset.fromDirection(heading + sway, grown * (0.7 + 1.15 * far)));
    }
  }
  for (final (i, width) in const [0.8, 1.35, 2.3].indexed) {
    canvas.drawPoints(
        PointMode.points,
        grains[i],
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = width
          ..color = color.withValues(alpha: (i == 2 ? 0.8 : 0.68) * p));
  }
}

void _holi(Canvas canvas, double t) {
  _ground(canvas, _P.holiPaper, _P.holiPaperEdge);
  _powder(canvas, const Offset(51, 20), 12.5, _P.gulalYellow, 3, _at(t, 0, 0.45));
  _powder(
      canvas, const Offset(20, 25), 14, _P.gulalPink, 5, _at(t, 0.14, 0.6));
  _powder(
      canvas, const Offset(50, 49), 14, _P.gulalTeal, 8, _at(t, 0.3, 0.76));
  _powder(
      canvas, const Offset(19, 54), 10, _P.gulalViolet, 13, _at(t, 0.44, 0.9));
  _powder(
      canvas, const Offset(36, 38), 7.5, _P.gulalGreen, 21, _at(t, 0.55, 1));
}

// ── New Year: a gold streamer curling up the night ──────────────────────────

/// A corkscrew of [turns], [length] along and [radius] round, starting at
/// [from] and heading [heading]; [lean] rounds its crests.
Offset Function(double) _curl(Offset from, double heading, double length,
    double radius, double turns, double lean) {
  final c = math.cos(heading), s = math.sin(heading);
  return (u) {
    final turn = u * turns * 2 * math.pi;
    final x = u * length + lean * math.sin(turn);
    // Opens out from the start, as a thrown roll does.
    final y = -radius * (0.6 + 0.4 * math.sin(math.pi * u)) * math.cos(turn);
    return from + Offset(x * c - y * s, x * s + y * c);
  };
}

/// A flat ribbon along [line] up to [end], its width lying along [axis]: broad
/// where the line crosses it, edge-on where the two meet. The far side of each
/// turn is drawn first, darker, and the near side over it.
void _ribbon(Canvas canvas, Offset Function(double) line, double axis,
    double width, double end, Color front, Color frontLit, Color back) {
  const steps = 150;
  if (end <= 0) return;
  final nib = Offset.fromDirection(axis);
  for (final near in [false, true]) {
    var last = line(0);
    for (var i = 1; i <= (steps * end).ceil(); i++) {
      final u = math.min(i / steps, end);
      final next = line(u);
      final d = next - last;
      final cross =
          (nib.dx * d.dy - nib.dy * d.dx) / math.max(0.0001, d.distance);
      final from = last;
      last = next;
      if ((cross >= 0) != near) continue;
      final taper = math.pow(math.sin(math.pi * (0.05 + 0.9 * u)), 0.45);
      final half = nib * (width * taper);
      final color = near
          ? Color.lerp(front, frontLit, cross.abs())!
          : Color.lerp(front, back, cross.abs())!;
      final quad = Path()
        ..moveTo(from.dx + half.dx, from.dy + half.dy)
        ..lineTo(next.dx + half.dx, next.dy + half.dy)
        ..lineTo(next.dx - half.dx, next.dy - half.dy)
        ..lineTo(from.dx - half.dx, from.dy - half.dy)
        ..close();
      canvas.drawPath(quad, Paint()..color = color);
      // Closes the hairline between quads, and gives the edge a thickness.
      canvas.drawPath(
          quad,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.1 * taper
            ..strokeJoin = StrokeJoin.round
            ..color = color);
    }
  }
}

void _newYear(Canvas canvas, double t) {
  _ground(canvas, _P.midnightTop, _P.midnight);
  _glow(canvas, const Offset(44, 30), 40, _P.gold, 0.2 * _at(t, 0.3, 1));
  _ribbon(canvas, _curl(const Offset(8, 63), -0.76, 68, 10.5, 2.5, 3.6), -0.76,
      4.6, _at(t, 0, 0.72), _P.gold, _P.goldLight, _P.goldDeep);
  _ribbon(canvas, _curl(const Offset(4, 17), 0.08, 24, 3.8, 1.75, 1.1), 0.08,
      1.7, _at(t, 0.25, 0.8), _P.rose, _P.blush, _P.carnation);
  // Paper flecks falling round them.
  for (final (i, f) in const [
    (Offset(31, 9), _P.ice, -0.2),
    (Offset(62, 45), _P.rose, -0.4),
    (Offset(47, 61), _P.ice, 0.9),
    (Offset(12, 36), _P.goldLight, 1.2),
    (Offset(65, 27), _P.goldLight, 0.3),
    (Offset(33, 65), _P.rose, 0.6),
    (Offset(21, 30), _P.ice, -0.9),
  ].indexed) {
    final p = _at(t, 0.35 + i * 0.05, 0.75 + i * 0.035);
    if (p <= 0) continue;
    canvas.save();
    canvas.translate(f.$1.dx, f.$1.dy - 6 * (1 - p));
    canvas.rotate(f.$3);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: 3.8, height: 1.7),
            const Radius.circular(0.8)),
        Paint()..color = f.$2.withValues(alpha: p));
    canvas.restore();
  }
  _glint(canvas, const Offset(45, 11), 5.5 * _at(t, 0.62, 1), _P.goldLight, 1);
  _glint(canvas, const Offset(60, 61), 3.4 * _at(t, 0.72, 1), _P.white, 0.9);
  _glint(canvas, const Offset(10, 50), 2.6 * _at(t, 0.8, 1), _P.goldLight, 0.9);
}

// ── Valentine's Day: one line that draws itself into a heart ────────────────

Path _heartLine() => Path()
  ..moveTo(5, 59)
  ..cubicTo(16, 63, 29, 61, 38, 54)
  ..cubicTo(26, 47, 13, 38, 13.5, 27)
  ..cubicTo(14, 14, 32, 12, 37, 26)
  ..cubicTo(40, 10, 60, 11, 60.5, 26)
  ..cubicTo(61, 39, 49, 48, 38, 54)
  ..cubicTo(33, 58, 33, 65, 41, 65)
  ..cubicTo(50, 65, 55, 55, 68, 55);

void _valentines(Canvas canvas, double t) {
  _ground(canvas, _P.wine, _P.wineDeep);
  _glow(canvas, const Offset(37, 33), 36, _P.carnation, 0.3 * _at(t, 0.3, 1));
  final metric = _heartLine().computeMetrics().first;
  final end = _at(t, 0, 0.85);
  const steps = 150;
  final shader = const LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: [_P.blush, _P.carnation],
  ).createShader(_tile);
  var last = metric.getTangentForOffset(0)!.position;
  for (var i = 1; i <= (steps * end).round(); i++) {
    final u = i / steps;
    final next = metric.getTangentForOffset(metric.length * u)!.position;
    // A pen's line: thin where it starts and ends, full round the heart.
    final press = math.sin(math.pi * u.clamp(0.02, 0.98));
    canvas.drawLine(
        last,
        next,
        Paint()
          ..shader = shader
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 0.9 + 3.1 * math.pow(press, 1.4));
    last = next;
  }
  _glint(canvas, const Offset(63, 13), 4 * _at(t, 0.7, 1), _P.blush, 0.95);
  _glint(canvas, const Offset(10, 43), 2.4 * _at(t, 0.8, 1), _P.blush, 0.8);
  _dot(canvas, const Offset(55, 45), 1, _P.blush, 0.7 * _at(t, 0.85, 1));
}

// ── Christmas: two swags of lamps ───────────────────────────────────────────

const _lamps = [_P.lampRed, _P.lampGold, _P.lampTeal, _P.lampWarm];

Offset _quad(Offset a, Offset b, Offset c, double u) =>
    a * ((1 - u) * (1 - u)) + b * (2 * u * (1 - u)) + c * (u * u);

void _christmas(Canvas canvas, double t) {
  _ground(canvas, _P.firTop, _P.fir);
  const swags = [
    (Offset(-4, 7), Offset(30, 33), Offset(76, 11), [0.17, 0.39, 0.62, 0.84]),
    (Offset(-4, 39), Offset(44, 67), Offset(76, 35), [0.13, 0.36, 0.6, 0.83]),
  ];
  var n = 0;
  for (final (a, b, c, at) in swags) {
    canvas.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(b.dx, b.dy, c.dx, c.dy),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = _P.wire);
    for (final u in at) {
      final color = _lamps[(n * 3 + 1) % _lamps.length];
      final on = _at(t, 0.04 + n * 0.09, 0.3 + n * 0.09);
      final hang = _quad(a, b, c, u);
      final tilt = (_noise(n + 4) - 0.5) * 0.5;
      canvas.save();
      canvas.translate(hang.dx, hang.dy);
      canvas.rotate(tilt);
      _glow(canvas, const Offset(0, 7.5), 13, color, 0.5 * on);
      canvas.drawRRect(
          RRect.fromRectAndRadius(const Rect.fromLTRB(-2, -0.3, 2, 3),
              const Radius.circular(0.8)),
          Paint()..color = _P.socket);
      final bulb = Path()
        ..moveTo(-1.9, 3)
        ..cubicTo(-5.2, 5.5, -4.2, 10.5, 0, 12.8)
        ..cubicTo(4.2, 10.5, 5.2, 5.5, 1.9, 3)
        ..close();
      // Dim glass until it is lit.
      canvas.drawPath(
          bulb,
          Paint()
            ..color =
                Color.lerp(Color.lerp(color, _P.fir, 0.68), color, on)!);
      _dot(canvas, const Offset(-1.4, 6.4), 0.95, _P.white, 0.2 + 0.6 * on);
      canvas.restore();
      n++;
    }
  }
  for (var i = 0; i < 16; i++) {
    final p = Offset(3 + 66 * _noise(i * 7 + 1), 42 + 28 * _noise(i * 13 + 2));
    _dot(canvas, p, 0.4 + 0.7 * _noise(i + 40), _P.white,
        (0.25 + 0.35 * _noise(i + 9)) * _at(t, 0.3, 0.9));
  }
}

// ── Independence Day: the three colours as one length of silk ───────────────

void _independence(Canvas canvas, double t) {
  _ground(canvas, _P.navyTop, _P.navy);
  final end = -6 + 84 * _at(t, 0, 0.9);
  double wave(double x) =>
      36 - 7.5 * math.sin(x / 72 * math.pi * 2.1 + 0.35) - 0.16 * (x - 36);

  canvas.save();
  canvas.clipRect(Rect.fromLTRB(-8, 0, end, _unit));
  Path band(double from, double to) {
    final path = Path();
    for (var x = -6.0; x <= 78; x += 2) {
      final y = wave(x) + from;
      x == -6.0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    for (var x = 78.0; x >= -6; x -= 2) {
      path.lineTo(x, wave(x) + to);
    }
    return path..close();
  }

  // Saffron on top, white, green. The bands overlap by a hair, no seam.
  canvas.drawPath(band(-13.5, -4.2), Paint()..color = _P.saffron);
  canvas.drawPath(band(4.2, 13.5), Paint()..color = _P.flagGreen);
  canvas.drawPath(band(-4.5, 4.5), Paint()..color = _P.flagWhite);

  // The folds: light and shade along the silk, the same for all three.
  canvas.drawPath(
      band(-13.5, 13.5),
      Paint()
        ..shader = LinearGradient(colors: [
          for (final a in const [0.26, 0.0, 0.0, 0.3, 0.06, 0.0, 0.24])
            _P.shade.withValues(alpha: a)
        ], stops: const [
          0.0,
          0.16,
          0.34,
          0.55,
          0.68,
          0.8,
          1.0
        ]).createShader(_tile));
  canvas.restore();

  for (final (i, p) in const [Offset(15, 11), Offset(58, 62), Offset(34, 66)]
      .indexed) {
    _glint(canvas, p, i == 0 ? 2.8 : 1.8, _P.white,
        0.7 * _at(t, 0.6 + i * 0.1, 1));
  }
}

// ── Republic Day: three trails climbing, as in the flypast ──────────────────

void _republic(Canvas canvas, double t) {
  _ground(canvas, _P.skyTop, _P.skyLow);
  final end = _at(t, 0, 0.88);
  // Saffron on top, white, green.
  for (final (i, color)
      in const [_P.saffron, _P.flagWhite, _P.flagGreen].indexed) {
    Offset line(double u) => Offset(
        -9 + 61 * u + 7 * i,
        52 + 8.5 * i - 43 * math.pow(u, 1.7).toDouble() + 2 * i * u);
    if (end <= 0) continue;
    const steps = 40;
    final upper = <Offset>[], lower = <Offset>[];
    for (var s = 0; s <= steps; s++) {
      final u = s / steps * end;
      final d = line(u + 0.01) - line(math.max(0, u - 0.01));
      final n = Offset(-d.dy, d.dx) / math.max(0.0001, d.distance);
      // Smoke spreads behind and is narrow at the nose.
      final half = 3.5 * math.sin(math.pi * (0.5 + 0.44 * (s / steps)));
      upper.add(line(u) - n * half);
      lower.add(line(u) + n * half);
    }
    final smoke = Path()..addPolygon([...upper, ...lower.reversed], true);
    final head = line(end);
    canvas.drawPath(
        smoke,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: [
              color.withValues(alpha: 0.15),
              color,
              color,
            ],
            stops: const [0, 0.55, 1],
          ).createShader(Rect.fromPoints(line(0), line(1))));
    _dot(canvas, head, 0.5 * (upper.last - lower.last).distance, color);
    _glint(canvas, head + const Offset(1.4, -1.6), 3.2, _P.white,
        0.95 * _at(t, 0.75, 1));
  }
}

// ── World Music Day: many voices in one wave ────────────────────────────────

void _wave(Canvas canvas, double t) {
  _ground(canvas, _P.deepSea, _P.deepViolet);
  _glow(canvas, const Offset(36, 36), 34, _P.sky, 0.16);
  final end = 72 * _at(t, 0, 0.9);
  const voices = [
    (_P.lilac, 23.0, 1.5, 0.0, 1.2),
    (_P.sky, 18.0, 2.0, 1.6, 1.4),
    (_P.mint, 14.0, 2.5, 3.4, 1.6),
    (_P.amber, 10.5, 3.0, 4.7, 1.8),
    (_P.coral, 7.0, 3.5, 2.2, 2.2),
  ];
  for (final (color, height, turns, phase, width) in voices) {
    double y(double x) {
      final env = math.pow(math.sin(math.pi * (x / 72).clamp(0.0, 1.0)), 1.6);
      return 36 +
          height * env * math.sin(x / 72 * math.pi * 2 * turns + phase);
    }

    if (end <= 0) continue;
    final path = Path()..moveTo(0, y(0));
    for (var x = 1.0; x < end; x += 1) {
      path.lineTo(x, y(x));
    }
    path.lineTo(end, y(end));
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = width
          ..color = color.withValues(alpha: 0.95));
  }
  for (final (i, d) in const [
    (Offset(14, 16), _P.amber),
    (Offset(57, 13), _P.mint),
    (Offset(60, 59), _P.coral),
    (Offset(19, 58), _P.sky),
  ].indexed) {
    _dot(canvas, d.$1, i.isEven ? 1.5 : 1.1, d.$2,
        0.85 * _at(t, 0.45 + i * 0.1, 0.9));
  }
}

// ── The year: a record coming out of its sleeve ─────────────────────────────

void _year(Canvas canvas, double t) {
  _ground(canvas, _P.yearTop, _P.yearLow);
  _glow(canvas, const Offset(44, 36), 38, _P.lilac, 0.26);

  // The record slides out to the right, turning a little as it comes.
  final out = _at(t, 0.1, 0.7);
  final disc = Offset(31 + 18 * out, 36);
  _dot(canvas, disc, 19.5, _P.yearLow);
  for (final (i, r) in const [19.5, 16.6, 13.8, 11.2].indexed) {
    canvas.drawCircle(
        disc,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = i == 0 ? 0.9 : 0.5
          ..color = _P.white.withValues(alpha: i == 0 ? 0.38 : 0.17));
  }
  // Light across the grooves.
  for (final start in [-1.15, 1.99]) {
    canvas.drawArc(
        Rect.fromCircle(center: disc, radius: 15.2),
        start + 0.9 * (1 - out),
        0.55,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 3.2
          ..color = _P.white.withValues(alpha: 0.13));
  }
  _dot(canvas, disc, 7.2, _P.coral);
  _dot(canvas, disc, 1.4, _P.yearLow);

  // The sleeve: the year's twelve months, each as tall as it was full.
  final sleeve = RRect.fromRectAndRadius(
      const Rect.fromLTWH(8, 15, 40, 42), const Radius.circular(5));
  canvas.drawRRect(sleeve.shift(const Offset(2.2, 1.6)),
      Paint()..color = _P.shade.withValues(alpha: 0.28));
  canvas.drawRRect(
      sleeve,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_P.lilac, _P.carnation, _P.amber],
        ).createShader(sleeve.outerRect));
  const months = [
    0.34, 0.26, 0.46, 0.38, 0.6, 0.5, 0.72, 0.56, 0.44, 0.66, 0.8, 1.0, //
  ];
  for (var i = 0; i < 12; i++) {
    final p = _at(t, 0.3 + i * 0.035, 0.66 + i * 0.03);
    final x = 12.4 + i * 2.84;
    final height = 1.2 + 23 * months[i] * p;
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTRB(x, 51.5 - height, x + 1.75, 51.5),
            const Radius.circular(0.9)),
        Paint()..color = _P.white.withValues(alpha: i == 11 ? 1 : 0.82));
  }
  _glint(canvas, const Offset(44.6, 22.5), 4.2 * _at(t, 0.75, 1), _P.white, 1);
  _glint(canvas, const Offset(63, 11), 3 * _at(t, 0.8, 1), _P.goldLight, 0.95);
  _glint(canvas, const Offset(13, 65), 2 * _at(t, 0.85, 1), _P.lilac, 0.9);
}
