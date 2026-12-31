import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../shapes/m3_shapes.dart';
import 'm3_tone.dart';

/// The playing song as a small thing beside the tabs: its cover in a scallop,
/// a ring of progress round it, on the player's colour. The folded mini player
/// and the Now playing button both look like this.
class M3Badge extends StatelessWidget {
  const M3Badge({super.key, this.cover, this.progress});

  static const double size = 56;
  static const double coverSize = 48;

  static final ShapeBorder shape = M3ShapeBorder(M3Shapes.cookie9Sided);

  /// The image, to fill its space. Without it, the ground and ring alone.
  final Widget? cover;

  /// 0 to 1.
  final ValueListenable<double>? progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: colors.primaryContainer,
          shape: M3ShapeBorder(M3Shapes.cookie9Sided,
              side: m3FloatingEdge(colors)),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (cover != null)
              SizedBox.square(
                dimension: coverSize,
                child: ClipPath(
                  clipper: ShapeBorderClipper(shape: shape),
                  child: cover,
                ),
              ),
            Positioned.fill(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: M3BadgeRing(
                    progress: progress,
                    active: colors.primary,
                    track: colors.onPrimaryContainer.withValues(alpha: 0.2),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A thin line round the scallop, done clockwise from the top.
class M3BadgeRing extends CustomPainter {
  M3BadgeRing({
    required this.progress,
    required this.active,
    required this.track,
    this.shown,
    Listenable? moves,
  }) : super(repaint: Listenable.merge([progress, moves]));

  static const double width = 2.5;

  final ValueListenable<double>? progress;
  final Color active;
  final Color track;

  /// 0 to 1, for a ring that is still coming; always there without it.
  final ValueGetter<double>? shown;

  @override
  void paint(Canvas canvas, Size size) {
    final opacity = shown?.call() ?? 1;
    if (opacity <= 0) return;
    final path = M3Badge.shape
        .getOuterPath((Offset.zero & size).deflate(width / 2));
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = track.withValues(alpha: track.a * opacity);
    canvas.drawPath(path, pen);
    final done = (progress?.value ?? 0).clamp(0.0, 1.0);
    if (done <= 0) return;
    final metric = path.computeMetrics().first;
    // The outline begins at three o'clock.
    final from = metric.length * 0.75;
    final to = from + metric.length * done;
    final arc = metric.extractPath(from, to.clamp(from, metric.length));
    if (to > metric.length) {
      arc.extendWithPath(
          metric.extractPath(0, to - metric.length), Offset.zero);
    }
    canvas.drawPath(
        arc, pen..color = active.withValues(alpha: active.a * opacity));
  }

  @override
  bool shouldRepaint(M3BadgeRing old) =>
      progress != old.progress ||
      active != old.active ||
      track != old.track;
}
