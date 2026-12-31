// lib/widgets/eq/eq_curve_glyph.dart
//
// A thumbnail of the equalizer's setting: what the Settings tile shows in
// place of an icon, so the tile is a picture of the sound you have set. It runs
// smoothly through the bands' gains, the shape of the sliders; the summed
// filter response, with its roll-off near the top of hearing, is for the
// Equalizer screen.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/eq/eq_curves.dart';
import '../../services/eq/eq_models.dart';

class EqCurveGlyph extends StatelessWidget {
  const EqCurveGlyph({
    super.key,
    required this.bands,
    required this.gains,
    required this.color,
    this.active = true,
    this.height = 38,
  });

  final List<EqBand> bands;
  final List<double> gains;
  final Color color;

  /// Off is a calm flat line.
  final bool active;
  final double height;

  /// [count] gains from 20 Hz to 20 kHz, each as a share of full scale.
  List<double> _samples(int count) {
    final n = math.min(bands.length, gains.length);
    if (!active || n == 0) return List<double>.filled(count, 0);
    final hz = [for (var i = 0; i < n; i++) bands[i].centerHz];
    final db = gains.sublist(0, n);
    return [
      for (var i = 0; i < count; i++)
        (interpolateDb(hz, db, 20.0 * math.pow(1000, i / (count - 1))) / 12)
            .clamp(-1.0, 1.0)
            .toDouble()
    ];
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _GlyphPainter(
          samples: _samples(96),
          color: color,
          active: active,
        ),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter({required this.samples, required this.color, required this.active});

  final List<double> samples;
  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Inset by the cap, so neither end is clipped by the picture's edge.
    double x(int i) => 1.5 + (size.width - 3) * i / (samples.length - 1);
    if (!active) {
      canvas.drawLine(Offset(x(0), mid), Offset(x(samples.length - 1), mid),
          stroke..color = Colors.white.withValues(alpha: 0.35));
      return;
    }
    canvas.drawLine(
      Offset(0, mid),
      Offset(size.width, mid),
      Paint()
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.14),
    );
    final path = Path();
    for (var i = 0; i < samples.length; i++) {
      final y = mid - samples[i] * size.height * 0.46;
      i == 0 ? path.moveTo(x(i), y) : path.lineTo(x(i), y);
    }
    final fill = Path.from(path)
      ..lineTo(x(samples.length - 1), mid)
      ..lineTo(x(0), mid)
      ..close();
    final area = Offset.zero & size;
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.34),
            color.withValues(alpha: 0.06),
            color.withValues(alpha: 0.34),
          ],
        ).createShader(area),
    );
    canvas.drawPath(path, stroke..color = color);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.active != active || old.color != color || old.samples != samples;
}
