import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'mood_art_spec.dart';

/// Draws bold, flat-colour record-sleeve artwork for one mood or genre.
///
/// Each motif bleeds boldly off the right/top/bottom edges using 3-4 flat
/// colours with clear light and shadow planes. Only a soft lower-left corner
/// shade protects the typography zone (scaling smoothly for long or large
/// labels), leaving the motif on the right crisp and untouched.
class MoodArtPainter extends CustomPainter {
  MoodArtPainter({
    required this.spec,
    required this.brightness,
    this.phase,
    this.staticPhase = 0.0,
    this.labelProtectionScale = 1.0,
  }) : super(repaint: phase);

  final MoodArtSpec spec;
  final Brightness brightness;
  final Animation<double>? phase;
  final double staticPhase;

  /// Scales the localized lower-left protection shade for long or scaled text
  /// (`1.0` normal, up to `1.5` for very long / 1.8x system text).
  final double labelProtectionScale;

  double get _t => ((phase?.value ?? staticPhase) + spec.seed) % 1.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = spec.paletteFor(brightness);
    final rect = Offset.zero & size;
    final w = size.width;
    final h = size.height;
    final u = math.min(w, h);
    final theta = _t * math.pi * 2;
    final s1 = math.sin(theta);
    final c1 = math.cos(theta);
    final s2 = math.sin(theta * 2);

    canvas.save();
    canvas.clipRect(rect);

    // 1. Confident saturated mid-tone sleeve ground.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.ground, p.groundShadow],
        ).createShader(rect),
    );

    // 2. Bold edge-bleeding record-sleeve composition.
    switch (spec.motif) {
      case MoodArtMotif.chill:
        _paintChill(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.focus:
        _paintFocus(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.workout:
        _paintWorkout(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.party:
        _paintParty(canvas, w, h, u, p, theta, s1);
      case MoodArtMotif.romance:
        _paintRomance(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.sad:
        _paintSad(canvas, w, h, u, p, _t, s1);
      case MoodArtMotif.sleep:
        _paintSleep(canvas, w, h, u, p, s1, c1, s2);
      case MoodArtMotif.commute:
        _paintCommute(canvas, w, h, u, p, _t, s1);
      case MoodArtMotif.feelGood:
        _paintFeelGood(canvas, w, h, u, p, theta, s1);
      case MoodArtMotif.gaming:
        _paintGaming(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.pop:
        _paintPop(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.rock:
        _paintRock(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.hipHop:
        _paintHipHop(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.electronic:
        _paintElectronic(canvas, w, h, u, p, theta);
      case MoodArtMotif.indie:
        _paintIndie(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.rnb:
        _paintRnb(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.latin:
        _paintLatin(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.kpop:
        _paintKpop(canvas, w, h, u, p, theta, s1);
      case MoodArtMotif.jazz:
        _paintJazz(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.classical:
        _paintClassical(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.hindi:
        _paintHindi(canvas, w, h, u, p, theta, s1);
      case MoodArtMotif.punjabi:
        _paintPunjabi(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.metal:
        _paintMetal(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.folk:
        _paintFolk(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.blues:
        _paintBlues(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.reggae:
        _paintReggae(canvas, w, h, u, p, s1, c1);
      case MoodArtMotif.country:
        _paintCountry(canvas, w, h, u, p, s1, c1);
    }

    // 3. Soft corner shade strictly behind the lower-left typography.
    // Uses a blurred rounded pillow anchored off the left/bottom edges so the
    // entire label box (including its upper-right corner) stays >= 4.5:1 while
    // falling off cleanly before the motif on the right.
    final tScale =
        ((labelProtectionScale.clamp(1.0, 1.65) - 1.0) / 0.55).clamp(0.0, 1.18);
    final sigma = (u * 0.085).clamp(6.0, 14.0);
    final shadeRight = w * (0.56 + 0.16 * tScale) + u * 0.12;
    final shadeTop = h * (0.64 - 0.12 * tScale) - u * 0.11;
    final cornerR = Radius.circular(u * 0.22);
    final shadeRRect = RRect.fromRectAndCorners(
      Rect.fromLTRB(-sigma * 3, shadeTop, shadeRight, h + sigma * 3),
      topRight: cornerR,
    );
    canvas.drawRRect(
      shadeRRect,
      Paint()
        ..color = p.scrim.withValues(alpha: 0.90)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
    );

    canvas.restore();
  }

  // ── 1. Chill: bold aqua sun sinking behind crisp layered tide waves ───────
  void _paintChill(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.78 + c1 * u * 0.03;
    final cy = h * 0.40 + s1 * u * 0.025;
    // Shadow halo disc
    c.drawCircle(Offset(cx - u * 0.04, cy + u * 0.04), u * 0.36,
        Paint()..color = p.shadow.withValues(alpha: 0.45));
    // Crisp sunlit sea disc
    c.drawCircle(Offset(cx, cy), u * 0.34, Paint()..color = p.primary);
    // Upper highlight crescent
    c.drawArc(
      Rect.fromCircle(center: Offset(cx, cy), radius: u * 0.34),
      -math.pi * 0.9,
      math.pi * 0.7,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u * 0.045
        ..strokeCap = StrokeCap.round
        ..color = p.highlight,
    );
    // Two bold graphic wave swells bleeding off the right/bottom
    final shift = s1 * w * 0.05;
    final waveBack = Path()
      ..moveTo(w * 0.20, h * 0.64)
      ..cubicTo(w * 0.48 + shift, h * 0.42, w * 0.76 + shift, h * 0.78, w * 1.12, h * 0.50)
      ..lineTo(w * 1.12, h * 1.10)
      ..lineTo(w * 0.20, h * 1.10)
      ..close();
    c.drawPath(waveBack, Paint()..color = p.secondary);

    final waveFront = Path()
      ..moveTo(w * 0.42, h * 0.80)
      ..cubicTo(w * 0.64 - shift, h * 0.58, w * 0.86 - shift, h * 0.90, w * 1.12, h * 0.68)
      ..lineTo(w * 1.12, h * 1.10)
      ..lineTo(w * 0.42, h * 1.10)
      ..close();
    c.drawPath(waveFront, Paint()..color = p.shadow);

    // Crisp foam crest line
    final crest = Path()
      ..moveTo(w * 0.42, h * 0.80)
      ..cubicTo(w * 0.64 - shift, h * 0.58, w * 0.86 - shift, h * 0.90, w * 1.12, h * 0.68);
    c.drawPath(
      crest,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..color = p.highlight,
    );
  }

  // ── 2. Focus: Swiss Bauhaus concentric blocks + precision bullseye ────────
  void _paintFocus(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.78, h * 0.44);
    // Hard offset architectural shadow block
    c.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: center + Offset(-u * 0.06, u * 0.06),
            width: u * 0.92,
            height: u * 0.92),
        Radius.circular(u * 0.14),
      ),
      Paint()..color = p.shadow,
    );
    // Outer Bauhaus square bleeding off top/right
    c.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: u * 0.90, height: u * 0.90),
        Radius.circular(u * 0.14),
      ),
      Paint()..color = p.secondary,
    );
    // Mid square with subtle breathing
    final mid = u * (0.60 + 0.025 * s1);
    c.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: mid, height: mid),
        Radius.circular(u * 0.10),
      ),
      Paint()..color = p.primary,
    );
    // Inner dark square
    c.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: u * 0.30, height: u * 0.30),
        Radius.circular(u * 0.06),
      ),
      Paint()..color = p.shadow,
    );
    // Crisp Swiss crosshair & gliding pendulum dot
    final axis = Paint()
      ..strokeWidth = 2.0
      ..color = p.highlight.withValues(alpha: 0.72);
    c.drawLine(Offset(w * 0.38, center.dy), Offset(w, center.dy), axis);
    c.drawLine(Offset(center.dx, 0), Offset(center.dx, h), axis);
    c.drawCircle(
      Offset(center.dx + c1 * u * 0.055, center.dy),
      u * 0.075,
      Paint()..color = p.highlight,
    );
  }

  // ── 3. Workout: oversized bold racing chevrons bleeding off top/bottom ────
  void _paintWorkout(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final shift = s1 * u * 0.05;
    final colors = [p.shadow, p.primary, p.secondary, p.highlight];
    for (var i = 0; i < 4; i++) {
      final x = w * (0.48 + i * 0.15) + shift;
      final chev = Path()
        ..moveTo(x - u * 0.14, -h * 0.08)
        ..lineTo(x + u * 0.02, -h * 0.08)
        ..lineTo(x + u * 0.24, h * 0.48)
        ..lineTo(x + u * 0.02, h * 1.08)
        ..lineTo(x - u * 0.14, h * 1.08)
        ..lineTo(x + u * 0.08, h * 0.48)
        ..close();
      c.drawPath(chev, Paint()..color = colors[i]);
    }
    // Crisp kinetic slash accents
    final barPaint = Paint()
      ..strokeWidth = u * 0.045
      ..strokeCap = StrokeCap.square
      ..color = p.secondary;
    for (var i = 0; i < 2; i++) {
      final bx = w * 0.18 + i * u * 0.12 - c1 * u * 0.025;
      c.drawLine(Offset(bx, h * 0.26), Offset(bx + u * 0.12, h * 0.08), barPaint);
    }
  }

  // ── 4. Party: bold geometric starburst wedges + confetti diamonds ─────────
  void _paintParty(Canvas c, double w, double h, double u, MoodArtPalette p,
      double theta, double s1) {
    final origin = Offset(w * 0.80, h * 0.40);
    c.save();
    c.translate(origin.dx, origin.dy);
    c.rotate(theta * 0.22);
    for (var i = 0; i < 10; i++) {
      c.save();
      c.rotate(i * math.pi / 5);
      final wedge = Path()
        ..moveTo(0, 0)
        ..lineTo(u * 0.78, -u * 0.12)
        ..lineTo(u * 0.78, u * 0.12)
        ..close();
      c.drawPath(
        wedge,
        Paint()..color = i.isEven ? p.primary : p.secondary,
      );
      c.restore();
    }
    c.restore();
    // Bold shadow ring + hot-gold disco center
    c.drawCircle(origin + Offset(-u * 0.03, u * 0.04), u * 0.20,
        Paint()..color = p.shadow);
    c.drawCircle(origin, u * 0.19, Paint()..color = p.highlight);
    // Crisp orbiting confetti diamonds
    for (var i = 0; i < 4; i++) {
      final a = theta * 0.45 + i * math.pi / 2 + 0.3;
      final pt = Offset(
        origin.dx + math.cos(a) * u * 0.46,
        origin.dy + math.sin(a) * u * 0.34,
      );
      _drawDiamond(
        c,
        pt,
        u * (0.065 + 0.01 * s1),
        Paint()..color = i.isEven ? p.highlight : p.primary,
      );
    }
  }

  // ── 5. Romance: oversized sculptural interlocking rose-heart lobes ────────
  void _paintRomance(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final left = Offset(w * 0.66 - c1 * u * 0.025, h * 0.44 + s1 * u * 0.02);
    final right = Offset(w * 0.88 + c1 * u * 0.025, h * 0.48 - s1 * u * 0.02);
    final rL = u * 0.36;
    final rR = u * 0.34;

    // Cast shadow plane
    c.drawCircle(left + Offset(-u * 0.04, u * 0.05), rL, Paint()..color = p.shadow);
    // Bold flat rose discs
    c.drawCircle(right, rR, Paint()..color = p.secondary);
    c.drawCircle(left, rL, Paint()..color = p.primary);

    // Bright sculptural intersection lens (the warm heart core!)
    final lens = Path.combine(
      PathOperation.intersect,
      Path()..addOval(Rect.fromCircle(center: left, radius: rL)),
      Path()..addOval(Rect.fromCircle(center: right, radius: rR)),
    );
    c.drawPath(lens, Paint()..color = p.highlight);

    // Crisp outer rim ring
    c.drawCircle(
      right,
      rR + u * 0.07,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = p.highlight.withValues(alpha: 0.7),
    );
  }

  // ── 6. Sad: bold layered storm cloud + vivid diagonal raindrop capsules ───
  void _paintSad(Canvas c, double w, double h, double u, MoodArtPalette p,
      double t, double s1) {
    // Bold flat storm-cloud silhouette bleeding off upper-right
    final cloudShift = s1 * u * 0.025;
    final cloudShadow = Path()
      ..addOval(Rect.fromCircle(
          center: Offset(w * 0.66 + cloudShift, h * 0.32), radius: u * 0.25))
      ..addOval(Rect.fromCircle(
          center: Offset(w * 0.86 + cloudShift, h * 0.26), radius: u * 0.30))
      ..addOval(Rect.fromCircle(
          center: Offset(w * 1.02 + cloudShift, h * 0.34), radius: u * 0.24))
      ..addRRect(RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.54 + cloudShift, h * 0.28, w * 0.55, u * 0.26),
          Radius.circular(u * 0.13)));
    c.drawPath(cloudShadow.shift(Offset(-u * 0.04, u * 0.05)),
        Paint()..color = p.shadow);
    c.drawPath(cloudShadow, Paint()..color = p.secondary);

    // Upper silver-blue cloud crest (light plane)
    final cloudTop = Path()
      ..addOval(Rect.fromCircle(
          center: Offset(w * 0.68 + cloudShift, h * 0.27), radius: u * 0.21))
      ..addOval(Rect.fromCircle(
          center: Offset(w * 0.87 + cloudShift, h * 0.21), radius: u * 0.26))
      ..addRRect(RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.58 + cloudShift, h * 0.24, w * 0.48, u * 0.20),
          Radius.circular(u * 0.10)));
    c.drawPath(cloudTop, Paint()..color = p.primary);

    // Crisp bright cloud highlight arc
    c.drawArc(
      Rect.fromCircle(
          center: Offset(w * 0.87 + cloudShift, h * 0.21), radius: u * 0.24),
      -math.pi * 0.85,
      math.pi * 0.55,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..color = p.highlight,
    );

    // Bold, unmistakable diagonal raindrop streaks falling from the cloud
    final dropPaint = Paint()
      ..strokeWidth = u * 0.042
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 6; i++) {
      final col = i / 5.0;
      final fall = (t + i * 0.23) % 1.0;
      final x = w * (0.52 + col * 0.44) - fall * u * 0.16;
      final y = h * (0.44 + fall * 0.46);
      final len = u * (i.isEven ? 0.16 : 0.12);
      dropPaint.color = i.isEven ? p.highlight : p.primary;
      c.drawLine(Offset(x, y), Offset(x - len * 0.36, y + len), dropPaint);
    }

    // Crisp ripple ovals on the lower-right water plane
    c.drawOval(
      Rect.fromCenter(
          center: Offset(w * 0.80, h * 0.90),
          width: u * (0.44 + 0.04 * s1),
          height: u * 0.11),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = p.highlight.withValues(alpha: 0.8),
    );
  }

  // ── 7. Sleep: giant butter-cream crescent moon + pillow clouds + stars ────
  void _paintSleep(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1, double s2) {
    final cx = w * 0.80;
    final cy = h * 0.36 + s1 * u * 0.03;
    final r = u * 0.34;
    // Deep shadow crescent behind moon
    final moon = Path.combine(
      PathOperation.difference,
      Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r)),
      Path()
        ..addOval(Rect.fromCircle(
            center: Offset(cx + r * 0.46, cy - r * 0.20), radius: r * 0.84)),
    );
    c.drawPath(moon.shift(Offset(-u * 0.04, u * 0.04)), Paint()..color = p.shadow);
    c.drawPath(moon, Paint()..color = p.highlight);

    // Sculptural layered cloud pillows bleeding off bottom-right
    final cloudShift = c1 * u * 0.03;
    c.drawCircle(Offset(w * 0.68 + cloudShift, h * 0.86), u * 0.28,
        Paint()..color = p.secondary);
    c.drawCircle(Offset(w * 0.90 - cloudShift, h * 0.82), u * 0.34,
        Paint()..color = p.primary);
    c.drawCircle(Offset(w * 0.82 + cloudShift, h * 0.96), u * 0.26,
        Paint()..color = p.shadow);

    // Crisp 4-point stars
    _drawStar4(c, Offset(w * 0.46, h * 0.24), u * (0.075 + 0.012 * s2),
        Paint()..color = p.highlight);
    _drawStar4(c, Offset(w * 0.58, h * 0.14), u * (0.048 - 0.008 * s1),
        Paint()..color = p.primary);
  }

  // ── 8. Commute: retro travel poster — bold sun + asphalt highway & dashes ─
  void _paintCommute(Canvas c, double w, double h, double u, MoodArtPalette p,
      double t, double s1) {
    final horizonY = h * 0.46;
    final vp = Offset(w * 0.78 + s1 * u * 0.025, horizonY);

    // Giant sunset disc resting on the horizon
    c.drawCircle(Offset(vp.dx, horizonY - u * 0.04), u * 0.34,
        Paint()..color = p.primary);
    c.drawCircle(Offset(vp.dx, horizonY - u * 0.04), u * 0.21,
        Paint()..color = p.highlight);

    // Lower desert/dusk ground plane (clips bottom half of sun cleanly!)
    c.drawRect(
      Rect.fromLTRB(0, horizonY, w, h),
      Paint()..color = p.groundShadow,
    );
    // Bright horizon ribbon
    c.drawLine(
      Offset(0, horizonY),
      Offset(w, horizonY),
      Paint()
        ..strokeWidth = 2.6
        ..color = p.highlight,
    );

    // Bold dark highway trapezoid rushing toward the bottom-right
    final road = Path()
      ..moveTo(vp.dx - u * 0.05, horizonY)
      ..lineTo(vp.dx + u * 0.05, horizonY)
      ..lineTo(w * 1.16, h)
      ..lineTo(w * 0.38, h)
      ..close();
    c.drawPath(road, Paint()..color = p.shadow);

    // Bright shoulder lane lines
    final edgePaint = Paint()
      ..strokeWidth = 2.4
      ..color = p.primary;
    c.drawLine(Offset(vp.dx - u * 0.045, horizonY), Offset(w * 0.41, h), edgePaint);
    c.drawLine(Offset(vp.dx + u * 0.045, horizonY), Offset(w * 1.12, h), edgePaint);

    // Moving bold center highway dashes!
    final dashPaint = Paint()
      ..color = p.highlight
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 4; i++) {
      final p0 = (t + i * 0.25) % 1.0;
      final p1 = (p0 + 0.12).clamp(0.0, 1.0);
      final q0 = p0 * p0;
      final q1 = p1 * p1;
      final x0 = vp.dx + (w * 0.77 - vp.dx) * q0;
      final y0 = horizonY + (h - horizonY) * q0;
      final x1 = vp.dx + (w * 0.77 - vp.dx) * q1;
      final y1 = horizonY + (h - horizonY) * q1;
      dashPaint.strokeWidth = 2.0 + q0 * 5.0;
      c.drawLine(Offset(x0, y0), Offset(x1, y1), dashPaint);
    }
  }

  // ── 9. Feel Good: giant 12-ray sunburst + joyful rainbow double-arc ───────
  void _paintFeelGood(Canvas c, double w, double h, double u, MoodArtPalette p,
      double theta, double s1) {
    final center = Offset(w * 0.80, h * 0.40);
    // Joyful sweeping coral & gold arcs bleeding off right/bottom
    for (final (r, col, sw) in [
      (0.68, p.secondary, u * 0.11),
      (0.54, p.primary, u * 0.09),
    ]) {
      c.drawArc(
        Rect.fromCircle(center: Offset(w * 0.94, h * 0.98), radius: u * r),
        math.pi,
        math.pi * 0.65,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = sw
          ..color = col,
      );
    }
    // Rotating bold sunburst rays
    c.save();
    c.translate(center.dx, center.dy);
    c.rotate(theta * 0.18);
    for (var i = 0; i < 12; i++) {
      c.save();
      c.rotate(i * math.pi / 6);
      final ray = Path()
        ..moveTo(-u * 0.04, -u * 0.24)
        ..lineTo(0, -u * (i.isEven ? 0.46 : 0.36))
        ..lineTo(u * 0.04, -u * 0.24)
        ..close();
      c.drawPath(ray, Paint()..color = i.isEven ? p.primary : p.highlight);
      c.restore();
    }
    c.restore();
    c.drawCircle(center + Offset(-u * 0.03, u * 0.03), u * 0.22,
        Paint()..color = p.shadow);
    c.drawCircle(center, u * (0.21 + 0.012 * s1), Paint()..color = p.highlight);
  }

  // ── 10. Gaming: bold 3-face isometric 3D cube + neon arcade accents ───────
  void _paintGaming(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.78;
    final cy = h * 0.44 + s1 * u * 0.03;
    final r = u * 0.42;
    // 6 hexagon vertices around isometric cube center
    final top = Offset(cx, cy - r);
    final topRight = Offset(cx + r * 0.866, cy - r * 0.5);
    final botRight = Offset(cx + r * 0.866, cy + r * 0.5);
    final bot = Offset(cx, cy + r);
    final botLeft = Offset(cx - r * 0.866, cy + r * 0.5);
    final topLeft = Offset(cx - r * 0.866, cy - r * 0.5);
    final mid = Offset(cx, cy);

    // Top face (bright light plane)
    c.drawPath(
      Path()..addPolygon([top, topRight, mid, topLeft], true),
      Paint()..color = p.highlight,
    );
    // Left face (saturated mid plane)
    c.drawPath(
      Path()..addPolygon([topLeft, mid, bot, botLeft], true),
      Paint()..color = p.primary,
    );
    // Right face (deep shadow plane)
    c.drawPath(
      Path()..addPolygon([mid, topRight, botRight, bot], true),
      Paint()..color = p.shadow,
    );
    // Crisp glowing edges
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = p.secondary;
    c.drawLine(mid, topLeft, edge);
    c.drawLine(mid, topRight, edge);
    c.drawLine(mid, bot, edge);

    // Floating pixel square accent
    final px = Offset(w * 0.46 + c1 * u * 0.03, h * 0.24);
    c.drawRect(
      Rect.fromCenter(center: px, width: u * 0.11, height: u * 0.11),
      Paint()..color = p.primary,
    );
  }

  // ── 11. Pop: bold Warhol colour-block disc bleeding off right + sparkle ───
  void _paintPop(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.80;
    final cy = h * 0.46;
    final r1 = u * (0.48 + 0.015 * s1);
    final r2 = u * (0.34 - 0.015 * c1);

    // Hard offset shadow circle
    c.drawCircle(Offset(cx - u * 0.05, cy + u * 0.05), r1,
        Paint()..color = p.shadow);
    // 4 graphic Pop-Art colour quadrants
    c.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: r1), -math.pi / 2,
        math.pi / 2, true, Paint()..color = p.primary);
    c.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: r1), 0,
        math.pi / 2, true, Paint()..color = p.secondary);
    c.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: r1), math.pi / 2,
        math.pi / 2, true, Paint()..color = p.shadow);
    c.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: r2), math.pi,
        math.pi / 2, true, Paint()..color = p.highlight);

    // Bold 4-point pop sparkle
    _drawStar4(c, Offset(cx - u * 0.34, cy - u * 0.22), u * 0.13,
        Paint()..color = p.highlight);
  }

  // ── 12. Rock: bold jagged amp peaks + high-contrast electric lightning ────
  void _paintRock(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final shift = s1 * u * 0.025;
    // Left peak (deep shadow)
    c.drawPath(
      Path()
        ..moveTo(w * 0.30, h * 1.05)
        ..lineTo(w * 0.56 + shift, h * 0.22)
        ..lineTo(w * 0.80, h * 1.05)
        ..close(),
      Paint()..color = p.shadow,
    );
    // Right peak (vivid crimson) bleeding off right edge
    c.drawPath(
      Path()
        ..moveTo(w * 0.54, h * 1.05)
        ..lineTo(w * 0.84 - shift, h * 0.06)
        ..lineTo(w * 1.14, h * 1.05)
        ..close(),
      Paint()..color = p.primary,
    );
    // Right peak hard shadow face
    c.drawPath(
      Path()
        ..moveTo(w * 0.84 - shift, h * 0.06)
        ..lineTo(w * 0.96, h * 1.05)
        ..lineTo(w * 1.14, h * 1.05)
        ..close(),
      Paint()..color = p.secondary,
    );
    // Solid bold electric lightning bolt slicing down the center-right
    final bolt = Path()
      ..moveTo(w * 0.80, h * 0.06 + c1 * u * 0.02)
      ..lineTo(w * 0.63, h * 0.48)
      ..lineTo(w * 0.74, h * 0.48)
      ..lineTo(w * 0.60, h * 0.88)
      ..lineTo(w * 0.86, h * 0.40)
      ..lineTo(w * 0.75, h * 0.40)
      ..close();
    c.drawPath(bolt.shift(Offset(-u * 0.03, u * 0.03)), Paint()..color = p.shadow);
    c.drawPath(bolt, Paint()..color = p.highlight);
  }

  // ── 13. Hip-Hop: bold vinyl record platter + gold label + tonearm ─────────
  void _paintHipHop(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.82, h * 0.50);
    final outerR = u * (0.52 + 0.015 * s1);
    // Solid obsidian vinyl disc bleeding off right/bottom
    c.drawCircle(center, outerR, Paint()..color = p.shadow);
    // Graphic vinyl sheen wedge
    c.drawArc(
      Rect.fromCircle(center: center, radius: outerR),
      -math.pi * 0.82,
      math.pi * 0.28,
      true,
      Paint()..color = p.secondary.withValues(alpha: 0.42),
    );
    // Crisp concentric gold grooves
    for (final frac in const [0.84, 0.68]) {
      c.drawCircle(
        center,
        outerR * frac,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = p.primary.withValues(alpha: 0.65),
      );
    }
    // Bold gold vinyl center label + spindle hole
    c.drawCircle(center, outerR * 0.40, Paint()..color = p.primary);
    c.drawCircle(center, outerR * 0.12, Paint()..color = p.shadow);

    // Bold turntable tonearm & headshell
    final pivot = Offset(w * 0.94, h * 0.12);
    final bend = Offset(w * 0.92, h * 0.34);
    final tip = Offset(center.dx + u * 0.12 + c1 * u * 0.015, center.dy + u * 0.16);
    final arm = Path()
      ..moveTo(pivot.dx, pivot.dy)
      ..lineTo(bend.dx, bend.dy)
      ..lineTo(tip.dx, tip.dy);
    c.drawPath(
      arm,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u * 0.045
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = p.highlight,
    );
    c.drawCircle(pivot, u * 0.07, Paint()..color = p.primary);
  }

  // ── 14. Electronic: bold neon oscilloscope waves + spectrum bars ──────────
  void _paintElectronic(
      Canvas c, double w, double h, double u, MoodArtPalette p, double theta) {
    // Crisp equalizer spectrum pillars along right background
    const heights = [0.28, 0.48, 0.36, 0.60, 0.42, 0.54];
    for (var i = 0; i < heights.length; i++) {
      final bx = w * (0.46 + i * 0.09);
      final bh = h * heights[i] + math.sin(theta + i * 0.9) * u * 0.04;
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(bx, h - bh, u * 0.065, bh + 10),
          Radius.circular(u * 0.03),
        ),
        Paint()..color = i.isEven ? p.shadow : p.secondary.withValues(alpha: 0.72),
      );
    }

    // Filled bold synth wave ribbon
    final wave = Path();
    for (var i = 0; i <= 32; i++) {
      final frac = i / 32.0;
      final x = w * (0.28 + frac * 0.78);
      final y = h * 0.44 + math.sin(frac * math.pi * 4 + theta) * u * 0.19;
      if (i == 0) {
        wave.moveTo(x, y);
      } else {
        wave.lineTo(x, y);
      }
    }
    c.drawPath(
      wave,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u * 0.06
        ..strokeCap = StrokeCap.round
        ..color = p.primary,
    );
    // Secondary crisp highlight phase
    final wave2 = Path();
    for (var i = 0; i <= 32; i++) {
      final frac = i / 32.0;
      final x = w * (0.28 + frac * 0.78);
      final y = h * 0.44 + math.sin(frac * math.pi * 6 + theta + 1.2) * u * 0.12;
      if (i == 0) {
        wave2.moveTo(x, y);
      } else {
        wave2.lineTo(x, y);
      }
    }
    c.drawPath(
      wave2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..color = p.highlight,
    );
  }

  // ── 15. Indie: bold risograph terracotta sun + layered hills & zine frame ─
  void _paintIndie(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    // Big warm terracotta sun disc
    c.drawCircle(
      Offset(w * 0.82 + c1 * u * 0.025, h * 0.30 + s1 * u * 0.02),
      u * 0.28,
      Paint()..color = p.secondary,
    );
    // Rolling sage hill back
    final hillBack = Path()
      ..moveTo(w * 0.30, h * 1.05)
      ..quadraticBezierTo(w * 0.58, h * 0.26, w * 0.90, h * 0.68)
      ..lineTo(w * 1.12, h * 1.05)
      ..close();
    c.drawPath(hillBack, Paint()..color = p.primary);
    // Deep pine hill front
    final hillFront = Path()
      ..moveTo(w * 0.48 + s1 * u * 0.02, h * 1.05)
      ..quadraticBezierTo(w * 0.80, h * 0.42, w * 1.14, h * 0.66)
      ..lineTo(w * 1.14, h * 1.05)
      ..close();
    c.drawPath(hillFront, Paint()..color = p.shadow);
    // Bold crisp cream zine-cover graphic frame offset over hills
    c.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(w * 0.72 - c1 * u * 0.02, h * 0.44),
          width: u * 0.54,
          height: u * 0.54,
        ),
        Radius.circular(u * 0.06),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..color = p.highlight,
    );
  }

  // ── 16. R&B: sculpted velvet silk waves + gleaming champagne pearl disc ───
  void _paintRnb(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    // Sweeping solid silk-fold wave ribbons bleeding off top-right & bottom-right
    final wave1 = Path()
      ..moveTo(w * 0.36, -h * 0.05)
      ..cubicTo(w * 0.62, h * 0.20 + s1 * u * 0.05, w * 0.52, h * 0.75, w * 0.94, h * 1.08)
      ..lineTo(w * 1.12, h * 1.08)
      ..lineTo(w * 1.12, -h * 0.05)
      ..close();
    c.drawPath(wave1, Paint()..color = p.secondary);

    final wave2 = Path()
      ..moveTo(w * 0.54, -h * 0.05)
      ..cubicTo(w * 0.80, h * 0.24 - s1 * u * 0.05, w * 0.66, h * 0.76, w * 1.06, h * 1.08)
      ..lineTo(w * 1.14, h * 1.08)
      ..lineTo(w * 1.14, -h * 0.05)
      ..close();
    c.drawPath(wave2, Paint()..color = p.shadow);

    // Bold luminous silk edge highlight ribbon
    final edge = Path()
      ..moveTo(w * 0.54, -h * 0.05)
      ..cubicTo(w * 0.80, h * 0.24 - s1 * u * 0.05, w * 0.66, h * 0.76, w * 1.06, h * 1.08);
    c.drawPath(
      edge,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u * 0.055
        ..color = p.primary,
    );

    // Gleaming champagne pearl sphere nestled in the velvet fold
    final pearl = Offset(w * 0.80 + c1 * u * 0.03, h * 0.42);
    c.drawCircle(pearl + Offset(-u * 0.04, u * 0.04), u * 0.21,
        Paint()..color = p.shadow);
    c.drawCircle(pearl, u * 0.20, Paint()..color = p.highlight);
    c.drawCircle(
      pearl + Offset(u * 0.05, -u * 0.05),
      u * 0.06,
      Paint()..color = Colors.white,
    );
  }

  // ── 17. Latin: bold fiesta stepped diamond sun-tile + corner fan ──────────
  void _paintLatin(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.80, h * 0.46);
    // Bold fiesta fan arcs bleeding off top-right
    for (var i = 0; i < 3; i++) {
      c.drawArc(
        Rect.fromCircle(
            center: Offset(w * 1.02, h * 0.04), radius: u * (0.36 + i * 0.14)),
        math.pi / 2,
        math.pi / 2,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = u * 0.05
          ..color = i.isEven ? p.highlight : p.primary,
      );
    }
    // Layered flat stepped terracotta/saffron/crimson diamonds
    _drawDiamond(c, center + Offset(-u * 0.04, u * 0.05), u * 0.48,
        Paint()..color = p.shadow);
    _drawDiamond(c, center, u * (0.46 + 0.015 * s1), Paint()..color = p.primary);
    _drawDiamond(c, center + Offset(c1 * u * 0.015, 0), u * 0.32,
        Paint()..color = p.secondary);
    _drawDiamond(c, center, u * 0.16, Paint()..color = p.highlight);
  }

  // ── 18. K-Pop: oversized faceted 3D holographic crystal prism + sparkles ──
  void _paintKpop(Canvas c, double w, double h, double u, MoodArtPalette p,
      double theta, double s1) {
    final cx = w * 0.78;
    final cy = h * 0.44;
    final r = u * 0.44;
    c.save();
    c.translate(cx, cy);
    c.rotate(s1 * 0.10);
    final top = Offset(0, -r);
    final right = Offset(r * 0.82, 0);
    final bot = Offset(0, r);
    final left = Offset(-r * 0.82, 0);
    final core = Offset(r * 0.10, -r * 0.12);

    // 4 crisp distinct prism facets (light/mid/secondary/shadow)
    c.drawPath(Path()..addPolygon([top, left, core], true),
        Paint()..color = p.highlight);
    c.drawPath(Path()..addPolygon([top, right, core], true),
        Paint()..color = p.secondary);
    c.drawPath(Path()..addPolygon([left, bot, core], true),
        Paint()..color = p.primary);
    c.drawPath(Path()..addPolygon([right, bot, core], true),
        Paint()..color = p.shadow);
    c.restore();

    _drawStar4(c, Offset(cx - u * 0.36, cy - u * 0.24),
        u * (0.10 + 0.015 * math.sin(theta * 2)), Paint()..color = p.highlight);
    _drawStar4(c, Offset(cx + u * 0.28, cy - u * 0.28),
        u * (0.065 + 0.01 * math.cos(theta * 2)), Paint()..color = p.secondary);
  }

  // ── 19. Jazz: Blue Note spotlight wedge + bold brass saxophone silhouette ─
  void _paintJazz(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    // Dramatic Blue Note diagonal spotlight beam from upper-right
    final beam = Path()
      ..moveTo(w * 0.92, -h * 0.05)
      ..lineTo(w * 1.12, -h * 0.05)
      ..lineTo(w * 0.72, h * 1.05)
      ..lineTo(w * 0.32, h * 1.05)
      ..close();
    c.drawPath(beam, Paint()..color = p.secondary);

    // Bold sculptural brass saxophone J-curve rising from bottom-right!
    final sway = s1 * u * 0.025;
    final saxBody = Path()
      ..moveTo(w * 0.86 + sway, h * 0.14)
      ..cubicTo(w * 0.84 + sway, h * 0.56, w * 0.84, h * 0.84, w * 0.68, h * 0.82)
      ..cubicTo(w * 0.56, h * 0.80, w * 0.56, h * 0.62, w * 0.62, h * 0.44);
    // Cast shadow behind horn
    c.drawPath(
      saxBody.shift(Offset(-u * 0.04, u * 0.04)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u * 0.16
        ..strokeCap = StrokeCap.round
        ..color = p.shadow,
    );
    // Brass horn body
    c.drawPath(
      saxBody,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = u * 0.15
        ..strokeCap = StrokeCap.round
        ..color = p.primary,
    );
    // Flared brass saxophone bell mouth (unmistakable silhouette!)
    c.save();
    c.translate(w * 0.62, h * 0.44);
    c.rotate(-0.32 + c1 * 0.04);
    c.drawOval(
      Rect.fromCenter(center: Offset.zero, width: u * 0.28, height: u * 0.14),
      Paint()..color = p.highlight,
    );
    c.drawOval(
      Rect.fromCenter(
          center: Offset(0, u * 0.015), width: u * 0.18, height: u * 0.08),
      Paint()..color = p.shadow,
    );
    c.restore();

    // Crisp brass pearl key buttons along the horn stack
    for (var i = 0; i < 3; i++) {
      c.drawCircle(
        Offset(w * 0.83 + sway, h * (0.28 + i * 0.15)),
        u * 0.045,
        Paint()..color = p.highlight,
      );
    }
  }

  // ── 20. Classical: bold angled grand piano keys + golden resonance arcs ───
  void _paintClassical(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    // Warm golden acoustic resonance arcs behind the keyboard
    for (var i = 0; i < 3; i++) {
      c.drawCircle(
        Offset(w * 0.90, h * 0.78),
        u * (0.36 + i * 0.15 + s1 * 0.015),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = p.secondary.withValues(alpha: 0.85 - i * 0.2),
      );
    }

    // Crisp angled ivory & ebony grand piano keyboard bleeding off top-right!
    c.save();
    c.translate(w * 0.76, h * 0.34 + c1 * u * 0.02);
    c.rotate(-0.24);
    final keyW = u * 0.135;
    final keyH = u * 0.62;
    final totalW = keyW * 6;
    final origin = Offset(-totalW * 0.42, -keyH * 0.56);

    // Cast shadow beneath keyboard
    c.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(origin.dx - u * 0.04, origin.dy + u * 0.05, totalW, keyH),
        Radius.circular(u * 0.05),
      ),
      Paint()..color = p.shadow,
    );
    // Ivory white keys
    for (var i = 0; i < 6; i++) {
      final kr = RRect.fromRectAndCorners(
        Rect.fromLTWH(origin.dx + i * keyW + 1.2, origin.dy, keyW - 2.4, keyH),
        bottomLeft: Radius.circular(u * 0.03),
        bottomRight: Radius.circular(u * 0.03),
      );
      c.drawRRect(kr, Paint()..color = p.highlight);
    }
    // Ebony black sharp keys (standard 2-3 piano grouping!)
    for (final slot in const [0, 1, 3, 4]) {
      final bx = origin.dx + (slot + 1) * keyW - keyW * 0.32;
      c.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(bx, origin.dy, keyW * 0.64, keyH * 0.60),
          bottomLeft: Radius.circular(u * 0.025),
          bottomRight: Radius.circular(u * 0.025),
        ),
        Paint()..color = p.shadow,
      );
    }
    c.restore();
  }

  // ── 21. Hindi: giant marigold & vermilion lotus mandala bleeding off right ─
  void _paintHindi(Canvas c, double w, double h, double u, MoodArtPalette p,
      double theta, double s1) {
    final center = Offset(w * 0.80, h * 0.44);
    // Deep scalloped outer halo
    c.drawCircle(center, u * 0.50, Paint()..color = p.shadow);
    c.drawCircle(
      center,
      u * 0.49,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..color = p.primary,
    );

    c.save();
    c.translate(center.dx, center.dy);
    c.rotate(theta * 0.14);
    // 10 bold alternating marigold & vermilion lotus petals
    for (var i = 0; i < 10; i++) {
      c.save();
      c.rotate(i * math.pi / 5);
      final petal = Path()
        ..moveTo(0, -u * 0.08)
        ..quadraticBezierTo(u * 0.14, -u * 0.28, 0, -u * 0.46)
        ..quadraticBezierTo(-u * 0.14, -u * 0.28, 0, -u * 0.08);
      c.drawPath(petal, Paint()..color = i.isEven ? p.primary : p.secondary);
      c.restore();
    }
    // Luminous golden center bindu
    c.drawCircle(Offset.zero, u * 0.15, Paint()..color = p.shadow);
    c.drawCircle(Offset.zero, u * (0.12 + 0.01 * s1), Paint()..color = p.highlight);
    c.restore();
  }

  // ── 22. Punjabi: angled festive dhol drum with sunlit head & zig-zag ropes ─
  void _paintPunjabi(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    c.save();
    c.translate(w * 0.80, h * 0.46);
    c.rotate(-0.34 + s1 * 0.04);

    final bodyRect = Rect.fromCenter(
      center: Offset.zero,
      width: u * 0.72,
      height: u * 0.56,
    );
    // Hard cast shadow
    c.drawRRect(
      RRect.fromRectAndRadius(
          bodyRect.shift(Offset(-u * 0.04, u * 0.06)), Radius.circular(u * 0.12)),
      Paint()..color = p.shadow,
    );
    // Vibrant crimson drum cylinder body
    c.drawRRect(
      RRect.fromRectAndRadius(bodyRect, Radius.circular(u * 0.12)),
      Paint()..color = p.secondary,
    );
    // Crisp sunlit-gold zig-zag tension ropes across cylinder
    final rope = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..strokeJoin = StrokeJoin.round
      ..color = p.highlight;
    final zig = Path()..moveTo(bodyRect.left + u * 0.08, bodyRect.top + 3);
    for (var i = 0; i < 4; i++) {
      final x1 = bodyRect.left + u * (0.16 + i * 0.14);
      final x2 = x1 + u * 0.07;
      zig.lineTo(x1, bodyRect.bottom - 3);
      zig.lineTo(x2, bodyRect.top + 3);
    }
    c.drawPath(zig, rope);

    // Bright golden left drumhead face
    final head = Rect.fromCenter(
      center: Offset(bodyRect.left + u * 0.04, 0),
      width: u * 0.22,
      height: u * 0.54,
    );
    c.drawOval(head, Paint()..color = p.primary);
    c.drawOval(
      head.deflate(u * 0.045),
      Paint()..color = p.highlight,
    );
    // Subtle drumstick accent
    c.drawLine(
      Offset(-u * 0.26, -u * 0.28 + c1 * u * 0.02),
      Offset(-u * 0.04, -u * 0.06),
      Paint()
        ..strokeWidth = u * 0.04
        ..strokeCap = StrokeCap.round
        ..color = p.highlight,
    );
    c.restore();
  }

  // ── 23. Metal: forged chrome & crimson gothic shard emblem ────────────────
  void _paintMetal(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final cx = w * 0.78;
    final cy = h * 0.44;
    final dy = s1 * u * 0.025;
    // Giant inverted steel chevron-shield bleeding off top/right
    final outer = Path()
      ..moveTo(cx - u * 0.42, cy - u * 0.34 + dy)
      ..lineTo(cx + u * 0.44, cy - u * 0.34 + dy)
      ..lineTo(cx, cy + u * 0.48 + dy)
      ..close();
    c.drawPath(outer.shift(Offset(-u * 0.04, u * 0.05)), Paint()..color = p.shadow);
    c.drawPath(outer, Paint()..color = p.primary);
    // Right-half forged shadow bevel
    c.drawPath(
      Path()
        ..moveTo(cx, cy - u * 0.34 + dy)
        ..lineTo(cx + u * 0.44, cy - u * 0.34 + dy)
        ..lineTo(cx, cy + u * 0.48 + dy)
        ..close(),
      Paint()..color = p.shadow.withValues(alpha: 0.55),
    );
    // Sharp crimson inner spike
    final inner = Path()
      ..moveTo(cx - u * 0.22, cy - u * 0.20 - c1 * u * 0.02)
      ..lineTo(cx + u * 0.22, cy - u * 0.20 - c1 * u * 0.02)
      ..lineTo(cx, cy + u * 0.28 - c1 * u * 0.02)
      ..close();
    c.drawPath(inner, Paint()..color = p.secondary);
    // Crisp chrome center spine
    c.drawLine(
      Offset(cx, cy - u * 0.38),
      Offset(cx, cy + u * 0.48),
      Paint()
        ..strokeWidth = 2.4
        ..color = p.highlight,
    );
  }

  // ── 24. Folk: warm honey acoustic guitar body, soundhole & taut strings ───
  void _paintFolk(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final center = Offset(w * 0.80, h * 0.48);
    // Giant warm wooden acoustic guitar body curve bleeding off right/bottom
    c.drawCircle(center + Offset(-u * 0.04, u * 0.05), u * 0.56,
        Paint()..color = p.shadow);
    c.drawCircle(center, u * 0.54, Paint()..color = p.primary);
    // Decorative acoustic rosette rings
    c.drawCircle(
      center,
      u * (0.29 + 0.01 * s1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..color = p.highlight,
    );
    c.drawCircle(
      center,
      u * 0.24,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = p.secondary,
    );
    // Deep acoustic soundhole
    c.drawCircle(center, u * 0.20, Paint()..color = p.shadow);
    // 6 taut acoustic strings sweeping cleanly across the soundhole
    final strPaint = Paint()
      ..strokeWidth = 1.5
      ..color = p.highlight;
    for (var i = -2; i <= 2; i++) {
      final y = center.dy + i * u * 0.06 + c1 * u * 0.008;
      c.drawLine(Offset(w * 0.40, y), Offset(w, y), strPaint);
    }
  }

  // ── 25. Blues: angled midnight guitar fretboard + glowing blue/gold dots ──
  void _paintBlues(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    // Bold diagonal spotlight beams
    c.drawPath(
      Path()
        ..moveTo(w * 0.42, 0)
        ..lineTo(w * 0.64, 0)
        ..lineTo(w * 0.90, h)
        ..lineTo(w * 0.66, h)
        ..close(),
      Paint()..color = p.secondary,
    );

    // Bold angled fretboard neck bleeding off top-right & bottom-right
    c.save();
    c.translate(w * 0.78, h * 0.46 + s1 * u * 0.02);
    c.rotate(-0.32);
    final neck = Rect.fromCenter(center: Offset.zero, width: u * 0.44, height: u * 1.35);
    c.drawRect(neck.shift(Offset(-u * 0.04, u * 0.04)), Paint()..color = p.shadow);
    c.drawRect(neck, Paint()..color = p.shadow);
    // Fret bars
    final fret = Paint()
      ..strokeWidth = 2.4
      ..color = p.primary;
    for (var i = -3; i <= 3; i++) {
      final y = i * u * 0.17;
      c.drawLine(Offset(neck.left, y), Offset(neck.right, y), fret);
    }
    // 4 taut strings
    final str = Paint()
      ..strokeWidth = 1.4
      ..color = p.primary.withValues(alpha: 0.75);
    for (var i = 0; i < 4; i++) {
      final x = neck.left + u * (0.07 + i * 0.10);
      c.drawLine(Offset(x, neck.top), Offset(x, neck.bottom), str);
    }
    // Glowing golden chord-inlay dots!
    c.drawCircle(Offset(0, -u * 0.085 + c1 * u * 0.01), u * 0.055,
        Paint()..color = p.highlight);
    c.drawCircle(Offset(0, u * 0.255), u * 0.055, Paint()..color = p.highlight);
    c.restore();
  }

  // ── 26. Reggae: bold diagonal tricolor ribbons + overlapping vinyl disc ───
  void _paintReggae(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    final shift = s1 * u * 0.03;
    final stripes = [p.highlight, p.primary, p.secondary];
    for (var i = 0; i < 3; i++) {
      final x = w * (0.50 + i * 0.16) + shift;
      final band = Path()
        ..moveTo(x, -h * 0.05)
        ..lineTo(x + u * 0.16, -h * 0.05)
        ..lineTo(x - u * 0.14, h * 1.05)
        ..lineTo(x - u * 0.30, h * 1.05)
        ..close();
      c.drawPath(band, Paint()..color = stripes[i]);
    }
    // Crisp vinyl record medallion overlapping the stripes
    final center = Offset(w * 0.80 + c1 * u * 0.02, h * 0.46);
    c.drawCircle(center, u * 0.27, Paint()..color = p.shadow);
    c.drawCircle(center, u * 0.11, Paint()..color = p.primary);
    c.drawCircle(center, u * 0.035, Paint()..color = p.shadow);
  }

  // ── 27. Country: bold desert sunset + flat-topped canyon mesas & star ─────
  void _paintCountry(Canvas c, double w, double h, double u, MoodArtPalette p,
      double s1, double c1) {
    // Glowing western sun disc
    c.drawCircle(
      Offset(w * 0.78 + c1 * u * 0.025, h * 0.34),
      u * 0.26,
      Paint()..color = p.highlight,
    );
    // Back canyon mesa
    final mesaBack = Path()
      ..moveTo(w * 0.34, h * 1.05)
      ..lineTo(w * 0.46, h * 0.46)
      ..lineTo(w * 0.74, h * 0.46)
      ..lineTo(w * 0.86, h * 1.05)
      ..close();
    c.drawPath(mesaBack, Paint()..color = p.secondary);
    // Foreground bold sunlit mesa bleeding off right
    final mesaFront = Path()
      ..moveTo(w * 0.56 + s1 * u * 0.02, h * 1.05)
      ..lineTo(w * 0.66 + s1 * u * 0.02, h * 0.58)
      ..lineTo(w * 0.96 + s1 * u * 0.02, h * 0.58)
      ..lineTo(w * 1.12, h * 1.05)
      ..close();
    c.drawPath(mesaFront, Paint()..color = p.primary);
    // Deep canyon shadow base
    c.drawPath(
      Path()
        ..moveTo(w * 0.66 + s1 * u * 0.02, h * 0.58)
        ..lineTo(w * 0.78 + s1 * u * 0.02, h * 1.05)
        ..lineTo(w * 0.56 + s1 * u * 0.02, h * 1.05)
        ..close(),
      Paint()..color = p.shadow,
    );
    // Crisp western star
    _drawStar4(c, Offset(w * 0.54, h * 0.24), u * 0.085,
        Paint()..color = p.highlight);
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
      oldDelegate.labelProtectionScale != labelProtectionScale;
}
