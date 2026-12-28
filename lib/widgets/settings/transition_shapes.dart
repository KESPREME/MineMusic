// lib/widgets/settings/transition_shapes.dart
//
// Two songs, one leaving and one arriving, as two shapes: how much they share
// is the transition you have set. Off, they only touch; a crossfade overlaps
// them for as long as its seconds, on the player's own gain curves; AutoMix
// overlaps them on a beat.

import 'package:flutter/material.dart';

import '../../services/transition/fade_curves.dart';
import '../../services/transition/transition_settings.dart';

class TransitionShapes extends StatelessWidget {
  const TransitionShapes({
    super.key,
    required this.enabled,
    required this.style,
    required this.seconds,
    this.height = 76,
  });

  final bool enabled;
  final TransitionStyle style;
  final int seconds;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(double.infinity, height),
          painter: TransitionShapesPainter(
            enabled: enabled,
            automix: style == TransitionStyle.automix,
            seconds: seconds,
            accent: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

class TransitionShapesPainter extends CustomPainter {
  TransitionShapesPainter({
    required this.enabled,
    required this.automix,
    required this.seconds,
    required this.accent,
  });

  final bool enabled;
  final bool automix;
  final int seconds;
  final Color accent;

  /// Half the overlap, as a fraction of the width.
  double get halfOverlap {
    if (!enabled) return 0;
    if (automix) return 0.27;
    const span = TransitionSettings.maxSeconds - TransitionSettings.minSeconds;
    return 0.07 + 0.25 * (seconds - TransitionSettings.minSeconds) / span;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final top = 8.0;
    final bottom = size.height - 8;
    final from = w * (0.5 - halfOverlap);
    final to = w * (0.5 + halfOverlap);

    double smooth(double p) => p * p * (3 - 2 * p);
    double leaving(double p) => automix ? 1 - smooth(p) : fallGain(p);
    double arriving(double p) => automix ? smooth(p) : riseGain(p);

    Path song({required bool first}) {
      final path = Path();
      if (!enabled) {
        final rect = first
            ? Rect.fromLTRB(0, top, w / 2 - 1.5, bottom)
            : Rect.fromLTRB(w / 2 + 1.5, top, w, bottom);
        return path
          ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8)));
      }
      const steps = 40;
      if (first) {
        path
          ..moveTo(0, bottom)
          ..lineTo(0, top + 8)
          ..quadraticBezierTo(0, top, 8, top)
          ..lineTo(from, top);
        for (var i = 1; i <= steps; i++) {
          final p = i / steps;
          path.lineTo(
              from + (to - from) * p, bottom - (bottom - top) * leaving(p));
        }
        path.lineTo(to, bottom);
      } else {
        path.moveTo(from, bottom);
        for (var i = 0; i <= steps; i++) {
          final p = i / steps;
          path.lineTo(
              from + (to - from) * p, bottom - (bottom - top) * arriving(p));
        }
        path
          ..lineTo(w - 8, top)
          ..quadraticBezierTo(w, top, w, top + 8)
          ..lineTo(w, bottom);
      }
      return path..close();
    }

    final a = song(first: true);
    final b = song(first: false);
    canvas.drawPath(a, Paint()..color = Colors.white.withValues(alpha: 0.2));
    canvas.drawPath(b, Paint()..color = accent.withValues(alpha: 0.72));
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;
    if (enabled) {
      canvas.drawPath(a, edge..color = Colors.white.withValues(alpha: 0.5));
      canvas.drawPath(b, edge..color = accent);
    }

    // AutoMix joins on the beat.
    if (enabled && automix) {
      final dot = Paint()..color = Colors.white.withValues(alpha: 0.85);
      for (var i = 0; i <= 4; i++) {
        canvas.drawCircle(
            Offset(from + (to - from) * i / 4, size.height - 2), 1.6, dot);
      }
    }
  }

  @override
  bool shouldRepaint(TransitionShapesPainter old) =>
      old.enabled != enabled ||
      old.automix != automix ||
      old.seconds != seconds ||
      old.accent != accent;
}
