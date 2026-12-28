// lib/widgets/settings/artwork_sample.dart
//
// A small player screen showing what the two artwork switches do: the cover
// framed or run to the edges, still or moving.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../design/tokens/motion.dart';
import '../../providers/accent_controller.dart';
import '../../providers/music_provider.dart';
import 'settings_style.dart';

class ArtworkSample extends StatelessWidget {
  const ArtworkSample({super.key});

  static String caption({required bool moving, required bool bleed}) =>
      '${moving ? 'Moving' : 'Still'} cover, '
      '${bleed ? 'edge to edge' : 'framed'}';

  @override
  Widget build(BuildContext context) {
    final (moving, bleed) = context.select<MusicProvider, (bool, bool)>(
        (p) => (p.animatedCanvasEnabled, p.fullBleedArtwork));
    final dominant = context.select<MusicProvider, Color?>(
        (p) => p.paletteGenerator?.dominantColor?.color);
    final accent = context.select<AccentController, Color>((a) => a.accent);
    final label = caption(moving: moving, bleed: bleed);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
      child: Column(
        children: [
          Semantics(
            label: 'Sample: $label',
            excludeSemantics: true,
            child: RepaintBoundary(
              child: TweenAnimationBuilder<double>(
                duration: Motion.resolve(context, Motion.emphasized),
                curve: Motion.standard,
                tween: Tween<double>(end: bleed ? 1 : 0),
                builder: (context, t, _) => CustomPaint(
                  size: const Size(128, 208),
                  painter: _ScreenPainter(
                    bleed: t,
                    moving: moving,
                    art: dominant ?? accent,
                    accent: accent,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          ExcludeSemantics(
            child: Text(label, style: SettingsStyle.detail()),
          ),
        ],
      ),
    );
  }
}

class _ScreenPainter extends CustomPainter {
  _ScreenPainter({
    required this.bleed,
    required this.moving,
    required this.art,
    required this.accent,
  });

  /// 0 framed, 1 edge to edge.
  final double bleed;
  final bool moving;
  final Color art;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = RRect.fromRectAndRadius(
        Offset.zero & size, const Radius.circular(22));
    canvas.save();
    canvas.clipRRect(screen);
    canvas.drawRRect(screen,
        Paint()..color = Color.lerp(art, const Color(0xFF0B0A0E), 0.84)!);

    final framed = Rect.fromLTWH(14, 24, size.width - 28, size.width - 28);
    final full = Rect.fromLTWH(0, 0, size.width, size.width * 1.18);
    final cover = Rect.lerp(framed, full, bleed)!;
    final shape = RRect.fromRectAndRadius(
        cover, Radius.circular(12 * (1 - bleed)));
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(
      cover,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [art, Color.lerp(accent, const Color(0xFF2E2052), 0.72)!],
        ).createShader(cover),
    );
    // The picture itself: a sun over two hills.
    final white = Paint()..color = Colors.white.withValues(alpha: 0.55);
    final c = Offset(cover.left + cover.width * 0.68,
        cover.top + cover.height * 0.34);
    canvas.drawCircle(c, cover.width * 0.11, white);
    canvas.drawPath(
      Path()
        ..moveTo(cover.left, cover.bottom)
        ..lineTo(cover.left, cover.top + cover.height * 0.7)
        ..quadraticBezierTo(cover.left + cover.width * 0.3,
            cover.top + cover.height * 0.45, cover.center.dx, cover.bottom)
        ..quadraticBezierTo(cover.left + cover.width * 0.75,
            cover.top + cover.height * 0.55, cover.right, cover.bottom)
        ..close(),
      Paint()..color = Colors.black.withValues(alpha: 0.28),
    );
    if (moving) {
      // Rings spreading from the sun: it moves.
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      for (var i = 1; i <= 3; i++) {
        canvas.drawCircle(c, cover.width * (0.11 + 0.085 * i),
            ring..color = Colors.white.withValues(alpha: 0.42 - 0.11 * i));
      }
    }
    canvas.restore();
    if (bleed > 0) {
      // Edge to edge, the cover dissolves into the page.
      final fade = Rect.fromLTWH(0, cover.bottom - 56, size.width, 57);
      final ground = Color.lerp(art, const Color(0xFF0B0A0E), 0.84)!;
      canvas.drawRect(
        fade,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              ground.withValues(alpha: 0),
              ground.withValues(alpha: bleed),
            ],
          ).createShader(fade),
      );
    }

    void bar(double x, double y, double w, double h, Color color) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, w, h), Radius.circular(h / 2)),
          Paint()..color = color,
        );
    bar(14, size.height - 56, 64, 7, Colors.white.withValues(alpha: 0.85));
    bar(14, size.height - 43, 42, 5, Colors.white.withValues(alpha: 0.35));
    bar(14, size.height - 28, size.width - 28, 3,
        Colors.white.withValues(alpha: 0.18));
    bar(14, size.height - 28, (size.width - 28) * 0.4, 3, accent);
    canvas.drawCircle(Offset(size.width / 2, size.height - 12), 5,
        Paint()..color = Colors.white.withValues(alpha: 0.85));
    canvas.restore();
    canvas.drawRRect(
      screen.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.white.withValues(alpha: 0.12),
    );
  }

  @override
  bool shouldRepaint(_ScreenPainter old) =>
      old.bleed != bleed ||
      old.moving != moving ||
      old.art != art ||
      old.accent != accent;
}
