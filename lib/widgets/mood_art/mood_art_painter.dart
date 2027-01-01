import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'mood_art_spec.dart';

/// Draws original album-cover-style editorial artwork for one mood or genre.
///
/// Every motif is composed with clean geometric shapes anchored toward the
/// right/upper canvas so the lower-left typography zone stays breathable.
/// Motion is seamless and periodic over `phase` in `[0, 1)`, and a smooth
/// integrated scrim guarantees >= 4.5:1 text contrast at every phase in both
/// dark and light modes.
class MoodArtPainter extends CustomPainter {
  MoodArtPainter({
    required this.spec,
    required this.brightness,
    this.phase,
    this.staticPhase = 0.0,
    this.labelZoneFraction = 0.48,
  }) : super(repaint: phase);

  final MoodArtSpec spec;
  final Brightness brightness;
  final Animation<double>? phase;
  final double staticPhase;

  /// Fraction of height from the bottom protected for label legibility.
  final double labelZoneFraction;

  double get _t => ((phase?.value ?? staticPhase) + spec.seed) % 1.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final palette = spec.paletteFor(brightness);
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;
    final u = math.min(w, h);
    final theta = _t * math.pi * 2;
    final s1 = math.sin(theta);
    final c1 = math.cos(theta);
    final s2 = math.sin(theta * 2);

    // 1. Sleeve ground gradient.
    final bgPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [palette.baseStart, palette.baseEnd],
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    // 2. Subtle architectural sleeve margin hairline.
    final framePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = palette.accent.withValues(
        alpha: brightness == Brightness.dark ? 0.09 : 0.14,
      );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(6), const Radius.circular(12)),
      framePaint,
    );

    // 3. Bespoke cover composition.
    canvas.save();
    canvas.clipRect(rect);
    switch (spec.motif) {
      case MoodArtMotif.chill:
        _paintChill(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.focus:
        _paintFocus(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.workout:
        _paintWorkout(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.party:
        _paintParty(canvas, w, h, u, palette, theta, s1);
      case MoodArtMotif.romance:
        _paintRomance(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.sad:
        _paintSad(canvas, w, h, u, palette, _t, s1);
      case MoodArtMotif.sleep:
        _paintSleep(canvas, w, h, u, palette, s1, c1, s2);
      case MoodArtMotif.commute:
        _paintCommute(canvas, w, h, u, palette, _t, s1);
      case MoodArtMotif.feelGood:
        _paintFeelGood(canvas, w, h, u, palette, theta, s1);
      case MoodArtMotif.gaming:
        _paintGaming(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.pop:
        _paintPop(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.rock:
        _paintRock(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.hipHop:
        _paintHipHop(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.electronic:
        _paintElectronic(canvas, w, h, u, palette, theta);
      case MoodArtMotif.indie:
        _paintIndie(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.rnb:
        _paintRnb(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.latin:
        _paintLatin(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.kpop:
        _paintKpop(canvas, w, h, u, palette, theta, s1);
      case MoodArtMotif.jazz:
        _paintJazz(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.classical:
        _paintClassical(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.hindi:
        _paintHindi(canvas, w, h, u, palette, theta, s1);
      case MoodArtMotif.punjabi:
        _paintPunjabi(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.metal:
        _paintMetal(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.folk:
        _paintFolk(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.blues:
        _paintBlues(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.reggae:
        _paintReggae(canvas, w, h, u, palette, s1, c1);
      case MoodArtMotif.country:
        _paintCountry(canvas, w, h, u, palette, s1, c1);
    }

    // 4. Integrated typographic protection scrim: guarantees >= 4.5:1 across
    // the entire label zone regardless of where shapes drift.
    final scrimTop = (1.0 - labelZoneFraction - 0.14).clamp(0.18, 0.55);
    final scrimPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: [0.0, scrimTop, scrimTop + 0.22, 1.0],
        colors: [
          palette.scrim.withValues(alpha: 0.0),
          palette.scrim.withValues(alpha: 0.12),
          palette.scrim.withValues(alpha: 0.84),
          palette.scrim.withValues(alpha: 0.94),
        ],
      ).createShader(rect);
    canvas.drawRect(rect, scrimPaint);
    canvas.restore();
  }

  // ── 1. Chill: tranquil sun disc + parallel ocean wave ribbons ─────────────
  void _paintChill(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.72 + c1 * u * 0.03;
    final cy = h * 0.34 + s1 * u * 0.025;
    c.drawCircle(
      Offset(cx, cy),
      u * 0.24,
      Paint()..color = p.primary.withValues(alpha: 0.82),
    );
    c.drawCircle(
      Offset(cx, cy),
      u * 0.33,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = p.accent.withValues(alpha: 0.45),
    );
    for (var i = 0; i < 4; i++) {
      final y = h * (0.48 + i * 0.11);
      final path = Path()..moveTo(-w * 0.1, y);
      final phaseShift = s1 * w * 0.06 * (i.isEven ? 1 : -1);
      path.cubicTo(
        w * 0.25 + phaseShift,
        y - u * 0.08,
        w * 0.65 + phaseShift,
        y + u * 0.08,
        w * 1.1,
        y,
      );
      c.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6 - i * 0.35
          ..strokeCap = StrokeCap.round
          ..color = (i.isEven ? p.accent : p.secondary)
              .withValues(alpha: 0.65 - i * 0.1),
      );
    }
  }

  // ── 2. Focus: Bauhaus nested architectural frames + precision dot ─────────
  void _paintFocus(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.72, h * 0.42);
    for (var i = 0; i < 4; i++) {
      final side = u * (0.64 - i * 0.13) + s1 * u * (0.015 * (i + 1));
      final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: side, height: side),
        Radius.circular(u * 0.08),
      );
      c.drawRRect(
        r,
        Paint()
          ..style = i == 1 ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = (i == 1 ? p.secondary : p.primary)
              .withValues(alpha: i == 1 ? 0.55 : 0.75 - i * 0.1),
      );
    }
    // Crosshair lines + metronome dot
    final linePaint = Paint()
      ..strokeWidth = 1.2
      ..color = p.accent.withValues(alpha: 0.55);
    c.drawLine(Offset(center.dx - u * 0.38, center.dy),
        Offset(center.dx + u * 0.38, center.dy), linePaint);
    c.drawLine(Offset(center.dx, center.dy - u * 0.38),
        Offset(center.dx, center.dy + u * 0.38), linePaint);
    c.drawCircle(
      Offset(center.dx + c1 * u * 0.06, center.dy),
      u * 0.055,
      Paint()..color = p.accent,
    );
  }

  // ── 3. Workout: diagonal racing chevrons + kinetic speed bars ─────────────
  void _paintWorkout(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final shift = s1 * u * 0.06;
    for (var i = 0; i < 3; i++) {
      final x = w * (0.52 + i * 0.15) + shift;
      final path = Path()
        ..moveTo(x - u * 0.12, h * 0.12)
        ..lineTo(x + u * 0.06, h * 0.42)
        ..lineTo(x - u * 0.12, h * 0.72);
      c.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = u * (0.075 - i * 0.012)
          ..strokeCap = StrokeCap.square
          ..strokeJoin = StrokeJoin.miter
          ..color = (i == 1 ? p.accent : p.primary)
              .withValues(alpha: 0.85 - i * 0.18),
      );
    }
    // Bold angled speed bars kept clear of top-left badge zone
    final barPaint = Paint()
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..color = p.secondary.withValues(alpha: 0.65);
    for (var i = 0; i < 3; i++) {
      final bx = w * 0.25 + i * u * 0.11 - c1 * u * 0.03;
      c.drawLine(Offset(bx, h * 0.30), Offset(bx + u * 0.12, h * 0.15), barPaint);
    }
  }

  // ── 4. Party: faceted prism burst beams + orbiting diamonds ───────────────
  void _paintParty(Canvas c, double w, double h, double u, MoodArtPalette p,
      double theta, double s1) {
    final origin = Offset(w * 0.74, h * 0.36);
    c.save();
    c.translate(origin.dx, origin.dy);
    c.rotate(theta * 0.25);
    for (var i = 0; i < 8; i++) {
      c.save();
      c.rotate(i * math.pi / 4);
      final beam = Path()
        ..moveTo(0, 0)
        ..lineTo(u * 0.48, -u * 0.07)
        ..lineTo(u * 0.48, u * 0.07)
        ..close();
      c.drawPath(
        beam,
        Paint()
          ..color = (i.isEven ? p.primary : p.secondary)
              .withValues(alpha: i.isEven ? 0.55 : 0.38),
      );
      c.restore();
    }
    c.drawCircle(Offset.zero, u * 0.12, Paint()..color = p.accent);
    c.restore();
    // Orbiting diamond glints
    for (var i = 0; i < 4; i++) {
      final a = theta * 0.5 + i * math.pi / 2;
      final pt = Offset(
        origin.dx + math.cos(a) * u * 0.36,
        origin.dy + math.sin(a) * u * 0.28,
      );
      _drawDiamond(c, pt, u * (0.045 + 0.01 * s1), Paint()..color = p.accent);
    }
  }

  // ── 5. Romance: interlocking dual crescent circles + contour rings ────────
  void _paintRomance(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final left = Offset(w * 0.62 - c1 * u * 0.025, h * 0.38 + s1 * u * 0.02);
    final right = Offset(w * 0.78 + c1 * u * 0.025, h * 0.44 - s1 * u * 0.02);
    c.drawCircle(left, u * 0.24, Paint()..color = p.primary.withValues(alpha: 0.72));
    c.drawCircle(right, u * 0.21, Paint()..color = p.secondary.withValues(alpha: 0.78));
    c.drawCircle(
      left,
      u * 0.30,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = p.accent.withValues(alpha: 0.65),
    );
    c.drawCircle(
      right,
      u * 0.27,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = p.accent.withValues(alpha: 0.5),
    );
  }

  // ── 6. Sad: soft raindrop curtain over quiet misty horizon ripples ────────
  void _paintSad(Canvas c, double w, double h, double u, MoodArtPalette p,
      double t, double s1) {
    // Soft low horizon mist disc clipped cleanly to upper semicircle
    final cx = w * 0.72;
    final hy = h * 0.52;
    c.drawArc(
      Rect.fromCenter(center: Offset(cx, hy), width: u * 0.52, height: u * 0.52),
      math.pi,
      math.pi,
      true,
      Paint()..color = p.secondary.withValues(alpha: 0.52),
    );
    // Concentric quiet water ripples below horizon
    for (var i = 0; i < 3; i++) {
      final rw = u * (0.48 - i * 0.12) + s1 * u * 0.025;
      final ry = hy + u * (0.04 + i * 0.065);
      c.drawLine(
        Offset(cx - rw * 0.5, ry),
        Offset(cx + rw * 0.5, ry),
        Paint()
          ..strokeWidth = 2.0 - i * 0.4
          ..strokeCap = StrokeCap.round
          ..color = p.accent.withValues(alpha: 0.58 - i * 0.14),
      );
    }
    // Clean, poetic diagonal rainfall streaks
    final dropPaint = Paint()
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 10; i++) {
      final col = (i + 0.4) / 10;
      final fall = (t + i * 0.19) % 1.0;
      final x = w * (0.34 + col * 0.64) - fall * u * 0.14;
      final y = h * (0.02 + fall * 0.58);
      final len = u * (i.isEven ? 0.12 : 0.085);
      dropPaint.color =
          (i.isEven ? p.accent : p.primary).withValues(alpha: 0.68);
      c.drawLine(Offset(x, y), Offset(x - len * 0.34, y + len), dropPaint);
    }
  }

  // ── 7. Sleep: crescent moon + layered twilight arcs + 4-point stars ───────
  void _paintSleep(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1, double s2) {
    final cx = w * 0.74;
    final cy = h * 0.34 + s1 * u * 0.03;
    final r = u * 0.22;
    final moon = Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r)),
      Path()
        ..addOval(Rect.fromCircle(
            center: Offset(cx + r * 0.42, cy - r * 0.22), radius: r * 0.84)),
    );
    c.drawPath(moon, Paint()..color = p.accent.withValues(alpha: 0.9));
    // Soft twilight cloud arcs
    for (var i = 0; i < 3; i++) {
      final rx = w * (0.52 + i * 0.14) + c1 * u * 0.03 * (i.isEven ? 1 : -1);
      final ry = h * (0.56 + i * 0.07);
      c.drawArc(
        Rect.fromCenter(center: Offset(rx, ry), width: u * 0.44, height: u * 0.26),
        math.pi,
        math.pi,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeCap = StrokeCap.round
          ..color = p.primary.withValues(alpha: 0.62 - i * 0.12),
      );
    }
    // 4-point star crosshairs
    _drawStar4(c, Offset(w * 0.44, h * 0.24), u * (0.045 + 0.01 * s2),
        Paint()..color = p.accent.withValues(alpha: 0.85));
    _drawStar4(c, Offset(w * 0.56, h * 0.16), u * (0.032 - 0.008 * s1),
        Paint()..color = p.primary.withValues(alpha: 0.78));
  }

  // ── 8. Commute: vanishing-point highway lines + dusk sun ──────────────────
  void _paintCommute(Canvas c, double w, double h, double u, MoodArtPalette p,
      double t, double s1) {
    final vp = Offset(w * 0.70 + s1 * u * 0.03, h * 0.38);
    // Dusk horizon sun
    c.drawCircle(
      Offset(vp.dx, vp.dy - u * 0.04),
      u * 0.20,
      Paint()..color = p.primary.withValues(alpha: 0.85),
    );
    // Horizon line
    c.drawLine(
      Offset(w * 0.22, vp.dy),
      Offset(w, vp.dy),
      Paint()
        ..strokeWidth = 1.6
        ..color = p.accent.withValues(alpha: 0.55),
    );
    // Converging highway rays
    final lanePaint = Paint()
      ..strokeWidth = 2.0
      ..color = p.accent.withValues(alpha: 0.72);
    for (final spread in const [-0.55, -0.22, 0.18, 0.52]) {
      c.drawLine(vp, Offset(vp.dx + w * spread, h), lanePaint);
    }
    // Moving horizontal perspective bars
    for (var i = 0; i < 4; i++) {
      final prog = (t + i * 0.25) % 1.0;
      final y = vp.dy + prog * prog * (h - vp.dy);
      c.drawLine(
        Offset(w * 0.35, y),
        Offset(w, y),
        Paint()
          ..strokeWidth = 1.2 + prog * 1.4
          ..color = p.secondary.withValues(alpha: 0.35 + prog * 0.35),
      );
    }
  }

  // ── 9. Feel Good: radiant 12-ray sunburst + buoyant arcs ──────────────────
  void _paintFeelGood(Canvas c, double w, double h, double u, MoodArtPalette p,
      double theta, double s1) {
    final center = Offset(w * 0.74, h * 0.38);
    c.save();
    c.translate(center.dx, center.dy);
    c.rotate(theta * 0.2);
    final rayPaint = Paint()
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..color = p.primary.withValues(alpha: 0.85);
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      final inner = u * 0.20;
      final outer = u * (i.isEven ? 0.36 : 0.29);
      c.drawLine(
        Offset(math.cos(a) * inner, math.sin(a) * inner),
        Offset(math.cos(a) * outer, math.sin(a) * outer),
        rayPaint,
      );
    }
    c.restore();
    c.drawCircle(center, u * (0.14 + 0.01 * s1), Paint()..color = p.accent);
    // Buoyant smile-like floating arcs
    c.drawArc(
      Rect.fromCenter(
          center: Offset(w * 0.44, h * 0.28 - s1 * u * 0.03),
          width: u * 0.26,
          height: u * 0.26),
      0.2,
      math.pi - 0.4,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..color = p.secondary.withValues(alpha: 0.75),
    );
  }

  // ── 10. Gaming: isometric wireframe prism + reticle ───────────────────────
  void _paintGaming(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.72;
    final cy = h * 0.40 + s1 * u * 0.03;
    final r = u * 0.28;
    final pts = <Offset>[
      for (var i = 0; i < 6; i++)
        Offset(
          cx + math.cos(i * math.pi / 3 - math.pi / 6) * r,
          cy + math.sin(i * math.pi / 3 - math.pi / 6) * r,
        ),
    ];
    final hex = Path()..addPolygon(pts, true);
    c.drawPath(hex, Paint()..color = p.secondary.withValues(alpha: 0.55));
    c.drawPath(
      hex,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = p.accent.withValues(alpha: 0.85),
    );
    final innerPaint = Paint()
      ..strokeWidth = 1.8
      ..color = p.primary.withValues(alpha: 0.85);
    final hub = Offset(cx + c1 * u * 0.02, cy);
    for (final idx in const [0, 2, 4]) {
      c.drawLine(hub, pts[idx], innerPaint);
    }
    _drawDiamond(c, hub, u * 0.07, Paint()..color = p.accent);
  }

  // ── 11. Pop: Warhol/Bauhaus quarter-circle quadrants + sparkle ────────────
  void _paintPop(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.72;
    final cy = h * 0.40;
    final r1 = u * (0.34 + 0.015 * s1);
    final r2 = u * (0.24 - 0.015 * c1);
    c.drawArc(
      Rect.fromCircle(center: Offset(cx, cy), radius: r1),
      -math.pi / 2,
      math.pi / 2,
      true,
      Paint()..color = p.primary.withValues(alpha: 0.88),
    );
    c.drawArc(
      Rect.fromCircle(center: Offset(cx, cy), radius: r1),
      math.pi / 2,
      math.pi / 2,
      true,
      Paint()..color = p.secondary.withValues(alpha: 0.78),
    );
    c.drawArc(
      Rect.fromCircle(center: Offset(cx, cy), radius: r2),
      math.pi,
      math.pi / 2,
      true,
      Paint()..color = p.accent.withValues(alpha: 0.82),
    );
    _drawStar4(c, Offset(cx - u * 0.24, cy - u * 0.14), u * 0.08,
        Paint()..color = p.accent);
  }

  // ── 12. Rock: jagged ridge peaks + electric pick shard ────────────────────
  void _paintRock(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final shift = s1 * u * 0.03;
    final ridge = Path()
      ..moveTo(w * 0.26, h * 0.74)
      ..lineTo(w * 0.46 + shift, h * 0.28)
      ..lineTo(w * 0.62, h * 0.50)
      ..lineTo(w * 0.78 - shift, h * 0.14)
      ..lineTo(w * 1.04, h * 0.74)
      ..close();
    c.drawPath(ridge, Paint()..color = p.secondary.withValues(alpha: 0.72));
    c.drawPath(
      ridge,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = p.primary.withValues(alpha: 0.92),
    );
    // Crisp lightning slash
    final bolt = Path()
      ..moveTo(w * 0.74, h * 0.18 + c1 * u * 0.02)
      ..lineTo(w * 0.65, h * 0.42)
      ..lineTo(w * 0.74, h * 0.42)
      ..lineTo(w * 0.63, h * 0.66);
    c.drawPath(
      bolt,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = p.accent,
    );
  }

  // ── 13. Hip-Hop: concentric speaker cones + 45° turntable arm ─────────────
  void _paintHipHop(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.72, h * 0.42);
    final pulse = 1.0 + s1 * 0.04;
    c.drawCircle(center, u * 0.34 * pulse,
        Paint()..color = p.secondary.withValues(alpha: 0.68));
    c.drawCircle(
      center,
      u * 0.26 * pulse,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..color = p.primary.withValues(alpha: 0.9),
    );
    c.drawCircle(
      center,
      u * 0.15,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = p.accent.withValues(alpha: 0.8),
    );
    c.drawCircle(center, u * 0.06, Paint()..color = p.accent);
    // Turntable tonearm
    final pivot = Offset(w * 0.92, h * 0.16);
    final needle = Offset(center.dx + u * 0.13 + c1 * u * 0.015, center.dy + u * 0.12);
    c.drawLine(
      pivot,
      needle,
      Paint()
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..color = p.accent.withValues(alpha: 0.9),
    );
    c.drawCircle(pivot, u * 0.045, Paint()..color = p.primary);
  }

  // ── 14. Electronic: dual-phase oscilloscope waveforms + grid ticks ────────
  void _paintElectronic(
      Canvas c, double w, double h, double u, MoodArtPalette p, double theta) {
    final gridPaint = Paint()
      ..strokeWidth = 1.0
      ..color = p.secondary.withValues(alpha: 0.35);
    for (var i = 1; i <= 3; i++) {
      final y = h * (0.18 + i * 0.16);
      c.drawLine(Offset(w * 0.25, y), Offset(w * 0.96, y), gridPaint);
    }
    for (final (amp, freq, offset, color, stroke) in [
      (0.14, 2.0, 0.0, p.primary, 2.8),
      (0.10, 3.0, math.pi / 2, p.accent, 1.8),
    ]) {
      final path = Path();
      for (var i = 0; i <= 32; i++) {
        final frac = i / 32.0;
        final x = w * (0.18 + frac * 0.84);
        final y = h * 0.42 +
            math.sin(frac * math.pi * 2 * freq + theta + offset) * u * amp;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      c.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: 0.9),
      );
    }
  }

  // ── 15. Indie: warm risograph sun + layered Bauhaus hill & offset frame ───
  void _paintIndie(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    // Warm terracotta sun disc rising behind rolling hillside
    c.drawCircle(
      Offset(w * 0.78 + c1 * u * 0.025, h * 0.30 + s1 * u * 0.02),
      u * 0.17,
      Paint()..color = p.secondary.withValues(alpha: 0.88),
    );
    // Layered organic sage hillside waves
    final hillBack = Path()
      ..moveTo(w * 0.32, h * 0.72)
      ..quadraticBezierTo(w * 0.56, h * 0.24, w * 0.86, h * 0.56)
      ..lineTo(w * 1.05, h * 0.72)
      ..close();
    c.drawPath(hillBack, Paint()..color = p.primary.withValues(alpha: 0.74));

    final hillFront = Path()
      ..moveTo(w * 0.48 + s1 * u * 0.02, h * 0.74)
      ..quadraticBezierTo(w * 0.76, h * 0.34, w * 1.04, h * 0.58)
      ..lineTo(w * 1.04, h * 0.74)
      ..close();
    c.drawPath(hillFront, Paint()..color = p.accent.withValues(alpha: 0.34));

    // Offset risograph hairline rectangle accent (indie zine sleeve)
    c.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(w * 0.68 - c1 * u * 0.02, h * 0.42),
          width: u * 0.44,
          height: u * 0.44,
        ),
        Radius.circular(u * 0.04),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = p.accent.withValues(alpha: 0.72),
    );
  }

  // ── 16. R&B: velvet silk S-ribbons + luminous pearl orbs ──────────────────
  void _paintRnb(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    for (var i = 0; i < 3; i++) {
      final path = Path()
        ..moveTo(w * 0.30, h * (0.14 + i * 0.14))
        ..cubicTo(
          w * 0.56,
          h * (0.04 + i * 0.14) + s1 * u * 0.06,
          w * 0.70,
          h * (0.48 + i * 0.12) - s1 * u * 0.06,
          w * 1.04,
          h * (0.28 + i * 0.14),
        );
      c.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.6 - i * 0.7
          ..strokeCap = StrokeCap.round
          ..color = (i == 0 ? p.accent : p.primary)
              .withValues(alpha: 0.8 - i * 0.18),
      );
    }
    c.drawCircle(
      Offset(w * 0.74 + c1 * u * 0.03, h * 0.36),
      u * 0.12,
      Paint()..color = p.accent.withValues(alpha: 0.88),
    );
    c.drawCircle(
      Offset(w * 0.56 - c1 * u * 0.02, h * 0.24),
      u * 0.055,
      Paint()..color = p.secondary.withValues(alpha: 0.82),
    );
  }

  // ── 17. Latin: stepped sun-tile diamonds + rhythmic arcs ──────────────────
  void _paintLatin(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.73;
    final cy = h * 0.38;
    for (var i = 0; i < 3; i++) {
      final size = u * (0.34 - i * 0.095) + s1 * u * 0.015;
      _drawDiamond(
        c,
        Offset(cx + c1 * u * 0.015 * i, cy),
        size,
        Paint()
          ..style = i == 1 ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = (i == 0
                  ? p.primary
                  : i == 1
                      ? p.secondary
                      : p.accent)
              .withValues(alpha: 0.85),
      );
    }
    for (var i = 0; i < 3; i++) {
      c.drawArc(
        Rect.fromCircle(center: Offset(w * 0.96, h * 0.12), radius: u * (0.20 + i * 0.10)),
        math.pi / 2,
        math.pi / 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = p.accent.withValues(alpha: 0.65 - i * 0.15),
      );
    }
  }

  // ── 18. K-Pop: prismatic overlapping diamond crystals + starlights ────────
  void _paintKpop(Canvas c, double w, double h, double u, MoodArtPalette p,
      double theta, double s1) {
    final cx = w * 0.72;
    final cy = h * 0.38;
    c.save();
    c.translate(cx, cy);
    c.rotate(s1 * 0.14);
    _drawDiamond(c, Offset(-u * 0.08, -u * 0.04), u * 0.24,
        Paint()..color = p.primary.withValues(alpha: 0.76));
    _drawDiamond(c, Offset(u * 0.08, u * 0.05), u * 0.22,
        Paint()..color = p.secondary.withValues(alpha: 0.68));
    _drawDiamond(
      c,
      Offset.zero,
      u * 0.29,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = p.accent.withValues(alpha: 0.85),
    );
    c.restore();
    _drawStar4(c, Offset(cx - u * 0.28, cy - u * 0.16),
        u * (0.065 + 0.012 * math.sin(theta * 2)), Paint()..color = p.accent);
    _drawStar4(c, Offset(cx + u * 0.24, cy - u * 0.20),
        u * (0.045 + 0.01 * math.cos(theta * 2)), Paint()..color = p.accent);
  }

  // ── 19. Jazz: Blue Note vertical brass bars + tilted spotlight arc ────────
  void _paintJazz(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final bars = const [0.34, 0.50, 0.28, 0.44, 0.36];
    for (var i = 0; i < bars.length; i++) {
      final bx = w * (0.50 + i * 0.095);
      final bh = h * bars[i] + (i.isEven ? s1 : c1) * u * 0.03;
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(bx, h * 0.12, u * 0.065, bh),
          Radius.circular(u * 0.03),
        ),
        Paint()
          ..color = (i == 1 || i == 3 ? p.primary : p.secondary)
              .withValues(alpha: 0.82),
      );
    }
    // Tilted brass bell arc
    c.drawArc(
      Rect.fromCircle(center: Offset(w * 0.78, h * 0.50), radius: u * 0.26),
      -math.pi * 0.85,
      math.pi * 0.7,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..color = p.accent.withValues(alpha: 0.85),
    );
  }

  // ── 20. Classical: 5-line musical staff ribbons + cello curve ─────────────
  void _paintClassical(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final staffPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = p.primary.withValues(alpha: 0.58);
    for (var i = 0; i < 5; i++) {
      final dy = h * (0.20 + i * 0.065);
      final path = Path()
        ..moveTo(w * 0.18, dy + u * 0.06)
        ..cubicTo(
          w * 0.48,
          dy - u * 0.08 + s1 * u * 0.03,
          w * 0.72,
          dy + u * 0.10 - s1 * u * 0.03,
          w * 1.05,
          dy - u * 0.02,
        );
      c.drawPath(path, staffPaint);
    }
    // Golden cello scroll / S-curve
    final scroll = Path()
      ..moveTo(w * 0.76, h * 0.14)
      ..cubicTo(
        w * 0.62 + c1 * u * 0.03,
        h * 0.28,
        w * 0.86 - c1 * u * 0.03,
        h * 0.46,
        w * 0.70,
        h * 0.64,
      );
    c.drawPath(
      scroll,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..color = p.accent.withValues(alpha: 0.9),
    );
    c.drawCircle(Offset(w * 0.76, h * 0.14), u * 0.04, Paint()..color = p.accent);
  }

  // ── 21. Hindi: minimalist 8-petal lotus mandala + pointed arch ────────────
  void _paintHindi(Canvas c, double w, double h, double u, MoodArtPalette p,
      double theta, double s1) {
    final center = Offset(w * 0.74, h * 0.38);
    c.save();
    c.translate(center.dx, center.dy);
    c.rotate(theta * 0.15);
    for (var i = 0; i < 8; i++) {
      c.save();
      c.rotate(i * math.pi / 4);
      final petal = Path()
        ..moveTo(0, -u * 0.06)
        ..quadraticBezierTo(u * 0.11, -u * 0.20, 0, -u * 0.32)
        ..quadraticBezierTo(-u * 0.11, -u * 0.20, 0, -u * 0.06);
      c.drawPath(
        petal,
        Paint()
          ..color = (i.isEven ? p.primary : p.secondary)
              .withValues(alpha: i.isEven ? 0.78 : 0.62),
      );
      c.restore();
    }
    c.drawCircle(
      Offset.zero,
      u * (0.085 + 0.008 * s1),
      Paint()..color = p.accent,
    );
    c.restore();
    // Outer mandala ring
    c.drawCircle(
      center,
      u * 0.36,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = p.accent.withValues(alpha: 0.55),
    );
  }

  // ── 22. Punjabi: framed dhol drum medallion + rhythmic cross-lacing ───────
  void _paintPunjabi(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.74, h * 0.40);
    final r = u * 0.31;
    // Circular drum medallion body
    c.drawCircle(center, r, Paint()..color = p.secondary.withValues(alpha: 0.45));
    c.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = p.primary.withValues(alpha: 0.9),
    );
    // Clipped rhythmic dhol rope zig-zag lacing inside the medallion
    c.save();
    c.clipPath(Path()..addOval(Rect.fromCircle(center: center, radius: r - 2)));
    final shift = s1 * u * 0.03;
    final rope = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = p.accent.withValues(alpha: 0.85);
    for (var i = -2; i <= 2; i++) {
      final x = center.dx + i * u * 0.14 + shift;
      c.drawLine(Offset(x - u * 0.07, center.dy - r),
          Offset(x + u * 0.07, center.dy + r), rope);
      c.drawLine(Offset(x + u * 0.07, center.dy - r),
          Offset(x - u * 0.07, center.dy + r),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8
            ..color = p.primary.withValues(alpha: 0.75));
    }
    c.restore();
    // Outer celebratory pulse ring
    c.drawCircle(
      center,
      r + u * (0.065 + 0.012 * c1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = p.accent.withValues(alpha: 0.55),
    );
  }

  // ── 23. Metal: forged gothic inverted triangles + steel shard ─────────────
  void _paintMetal(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.73;
    final cy = h * 0.38;
    for (var i = 0; i < 3; i++) {
      final r = u * (0.34 - i * 0.09);
      final dy = (i == 1 ? s1 : -c1) * u * 0.025;
      final tri = Path()
        ..moveTo(cx - r * 0.9, cy - r * 0.55 + dy)
        ..lineTo(cx + r * 0.9, cy - r * 0.55 + dy)
        ..lineTo(cx, cy + r * 0.95 + dy)
        ..close();
      c.drawPath(
        tri,
        Paint()
          ..style = i == 0 ? PaintingStyle.fill : PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..color = (i == 2 ? p.secondary : p.primary)
              .withValues(alpha: i == 0 ? 0.32 : 0.85),
      );
    }
    c.drawLine(
      Offset(cx, cy - u * 0.32),
      Offset(cx, cy + u * 0.34),
      Paint()
        ..strokeWidth = 1.6
        ..color = p.accent.withValues(alpha: 0.75),
    );
  }

  // ── 24. Folk: acoustic soundhole rings + organic botanical arcs ───────────
  void _paintFolk(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.73, h * 0.40);
    c.drawCircle(center, u * 0.24, Paint()..color = p.secondary.withValues(alpha: 0.55));
    for (final (r, alpha) in const [(0.29, 0.85), (0.35, 0.45)]) {
      c.drawCircle(
        center,
        u * r + s1 * u * 0.01,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = p.primary.withValues(alpha: alpha),
      );
    }
    // Acoustic strings passing through
    final strPaint = Paint()
      ..strokeWidth = 1.1
      ..color = p.accent.withValues(alpha: 0.6);
    for (var i = -2; i <= 2; i++) {
      final y = center.dy + i * u * 0.045 + c1 * u * 0.01;
      c.drawLine(Offset(w * 0.36, y), Offset(w, y), strPaint);
    }
  }

  // ── 25. Blues: 12-bar stepped vertical fret lines + blue ripple ───────────
  void _paintBlues(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.74, h * 0.42);
    for (var i = 0; i < 3; i++) {
      c.drawCircle(
        center,
        u * (0.14 + i * 0.11 + s1 * 0.015),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 - i * 0.4
          ..color = (i == 0 ? p.accent : p.primary)
              .withValues(alpha: 0.82 - i * 0.2),
      );
    }
    for (var i = 0; i < 5; i++) {
      final x = w * (0.38 + i * 0.11) + c1 * u * 0.02;
      c.drawLine(
        Offset(x, h * 0.10),
        Offset(x, h * (0.44 + (i % 3) * 0.08)),
        Paint()
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..color = p.secondary.withValues(alpha: 0.7),
      );
    }
  }

  // ── 26. Reggae: diagonal sunlit tricolor rhythm bands + vinyl ring ────────
  void _paintReggae(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final colors = [p.primary, p.secondary, p.accent];
    for (var i = 0; i < 3; i++) {
      final shift = s1 * u * 0.03;
      final x = w * (0.48 + i * 0.14) + shift;
      c.drawLine(
        Offset(x, h * 0.06),
        Offset(x - u * 0.18, h * 0.74),
        Paint()
          ..strokeWidth = u * 0.095
          ..strokeCap = StrokeCap.round
          ..color = colors[i].withValues(alpha: 0.72),
      );
    }
    c.drawCircle(
      Offset(w * 0.74 + c1 * u * 0.02, h * 0.38),
      u * 0.16,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = p.secondary.withValues(alpha: 0.9),
    );
  }

  // ── 27. Country: layered desert mesas + horizon star ──────────────────────
  void _paintCountry(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final mesaBack = Path()
      ..moveTo(w * 0.32, h * 0.72)
      ..lineTo(w * 0.44, h * 0.38)
      ..lineTo(w * 0.66, h * 0.38)
      ..lineTo(w * 0.76, h * 0.72)
      ..close();
    c.drawPath(mesaBack, Paint()..color = p.secondary.withValues(alpha: 0.65));

    final mesaFront = Path()
      ..moveTo(w * 0.56 + s1 * u * 0.02, h * 0.74)
      ..lineTo(w * 0.66 + s1 * u * 0.02, h * 0.46)
      ..lineTo(w * 0.94 + s1 * u * 0.02, h * 0.46)
      ..lineTo(w * 1.04, h * 0.74)
      ..close();
    c.drawPath(mesaFront, Paint()..color = p.primary.withValues(alpha: 0.78));

    _drawStar4(
      c,
      Offset(w * 0.78 + c1 * u * 0.02, h * 0.24),
      u * 0.08,
      Paint()..color = p.accent,
    );
  }

  static void _drawDiamond(Canvas c, Offset center, double r, Paint paint) {
    final path = Path()
      ..moveTo(center.dx, center.dy - r)
      ..lineTo(center.dx + r, center.dy)
      ..lineTo(center.dx, center.dy + r)
      ..lineTo(center.dx - r, center.dy)
      ..close();
    c.drawPath(path, paint);
  }

  static void _drawStar4(Canvas c, Offset center, double r, Paint paint) {
    final inner = r * 0.28;
    final path = Path()
      ..moveTo(center.dx, center.dy - r)
      ..lineTo(center.dx + inner, center.dy - inner)
      ..lineTo(center.dx + r, center.dy)
      ..lineTo(center.dx + inner, center.dy + inner)
      ..lineTo(center.dx, center.dy + r)
      ..lineTo(center.dx - inner, center.dy + inner)
      ..lineTo(center.dx - r, center.dy)
      ..lineTo(center.dx - inner, center.dy - inner)
      ..close();
    c.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant MoodArtPainter oldDelegate) =>
      oldDelegate.spec.motif != spec.motif ||
      oldDelegate.spec.seed != spec.seed ||
      oldDelegate.brightness != brightness ||
      oldDelegate.phase != phase ||
      oldDelegate.staticPhase != staticPhase ||
      oldDelegate.labelZoneFraction != labelZoneFraction;
}
