// lib/widgets/settings/transition_shapes.dart
//
// The transition you have set, as two short waveforms: the song leaving on top,
// the song arriving below. Off, there is a gap between them; a crossfade runs
// one into the other for as long as its seconds, on the player's own gain
// curves; AutoMix interlocks them on a beat.

import 'dart:math' as math;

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
    if (automix) return 0.25;
    const span = TransitionSettings.maxSeconds - TransitionSettings.minSeconds;
    return 0.08 + 0.22 * (seconds - TransitionSettings.minSeconds) / span;
  }

  /// Off, the silence between the two songs, as a fraction of the width.
  static const double _silence = 0.14;

  static const double _barWidth = 3;
  static const double _barStep = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final lane = (size.height - 4) / 2;
    final topMid = lane / 2;
    final bottomMid = size.height - lane / 2;

    final from = enabled ? w * (0.5 - halfOverlap) : w * (0.5 - _silence / 2);
    final to = enabled ? w * (0.5 + halfOverlap) : w * (0.5 + _silence / 2);

    double smooth(double p) => p * p * (3 - 2 * p);
    double leaving(double p) => automix ? 1 - smooth(p) : fallGain(p);
    double arriving(double p) => automix ? smooth(p) : riseGain(p);

    // What both songs share.
    if (enabled) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(from, 0, to, size.height),
            const Radius.circular(8)),
        Paint()..color = accent.withValues(alpha: 0.14),
      );
    }

    final bar = Paint()
      ..strokeWidth = _barWidth
      ..strokeCap = StrokeCap.round;
    final count = ((w - _barWidth) / _barStep).floor() + 1;
    // Centred, so both ends sit the same distance from the edge.
    final start = (w - (count - 1) * _barStep) / 2;
    void draw(double x, double mid, double share, int i, Color colour) {
      final wave = 0.5 +
          0.28 * math.sin(i * 0.9) +
          0.22 * math.sin(i * 0.37 + 1.7);
      final h = math.max(1.0, lane * (0.3 + 0.7 * wave) * share - _barWidth);
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2),
          bar..color = colour);
    }

    for (var i = 0; i < count; i++) {
      final x = start + i * _barStep;
      final p = to > from ? ((x - from) / (to - from)).clamp(0.0, 1.0) : 0.0;
      final a = x < from
          ? 1.0
          : (x >= to || !enabled ? 0.0 : leaving(p));
      final b = x > to
          ? 1.0
          : (x <= from || !enabled ? 0.0 : arriving(p));
      if (a > 0.04) {
        draw(x, topMid, a, i, Colors.white.withValues(alpha: 0.62));
      }
      if (b > 0.04) draw(x, bottomMid, b, i + 7, accent);
    }

    // AutoMix joins on the beat: the grid both songs are locked to.
    if (enabled && automix) {
      final tick = Paint()
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.5);
      for (var i = 0; i <= 4; i++) {
        final x = from + (to - from) * i / 4;
        canvas.drawLine(Offset(x, size.height / 2 - 5),
            Offset(x, size.height / 2 + 5), tick);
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
