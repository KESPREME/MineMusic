// lib/widgets/settings/glass_card.dart
//
// THE MATERIAL OF SETTINGS, painted: no BackdropFilter and no saveLayer.
//
// A card is a thin white tint that falls off downwards, with a specular rim
// that is brightest along its top edge, standing on a soft accent glow that
// comes from the top of the page. In pure black there is no glow and the card
// is a flat near-black with a thin rim.

import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';
import '../../theme/amoled_theme.dart';

class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.radius = 24,
    this.tint,
  });

  final Widget child;
  final double radius;

  /// A colour laid into the glass (the chosen card, the update notice).
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: GlassCardPainter(
        radius: radius,
        black: AmoledTheme.isOn(context),
        tint: tint,
      ),
      child: child,
    );
  }
}

class GlassCardPainter extends CustomPainter {
  GlassCardPainter({required this.radius, required this.black, this.tint});

  final double radius;
  final bool black;
  final Color? tint;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    if (black) {
      canvas.drawRRect(shape, Paint()..color = const Color(0xFF0D0D0F));
    } else {
      canvas.drawRRect(
        shape,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x17FFFFFF), Color(0x0CFFFFFF)],
          ).createShader(rect),
      );
    }
    final wash = tint;
    if (wash != null) canvas.drawRRect(shape, Paint()..color = wash);

    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (black) {
      rim.color = const Color(0x1AFFFFFF);
    } else {
      // The light catches the top edge and is gone a little way down.
      final reach = (56 / size.height).clamp(0.0, 1.0);
      rim.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: const [
          Color(0x3DFFFFFF),
          Color(0x12FFFFFF),
          Color(0x0AFFFFFF),
        ],
        stops: [0, reach, 1],
      ).createShader(rect);
    }
    canvas.drawRRect(shape.deflate(0.5), rim);
  }

  @override
  bool shouldRepaint(GlassCardPainter old) =>
      old.radius != radius || old.black != black || old.tint != tint;
}

/// The glow behind a page: the accent, from the top, gone by about 60 % of the
/// screen. [screen] is the whole screen, whatever part of it is being painted.
abstract final class SettingsWash {
  static const double _strength = 0.2;

  static void paint(Canvas canvas, Size screen, Color accent) {
    final reach = screen.height * 0.62;
    final rect = Rect.fromLTWH(0, 0, screen.width, reach);
    // An ellipse as wide as the screen and [reach] tall.
    canvas.save();
    canvas.translate(screen.width / 2, 0);
    canvas.scale(screen.width / reach, 1);
    canvas.drawRect(
      Rect.fromLTWH(-reach, 0, reach * 2, reach),
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: _strength),
            accent.withValues(alpha: _strength * 0.4),
            accent.withValues(alpha: 0),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: rect.height)),
    );
    canvas.restore();
  }

  /// What the glow adds in the middle of the screen at height [y].
  static double alphaAt(double y, Size screen) {
    final t = (y / (screen.height * 0.62)).clamp(0.0, 1.0);
    return t < 0.55
        ? _strength * (1 - t / 0.55 * 0.6)
        : _strength * 0.4 * (1 - (t - 0.55) / 0.45);
  }
}

/// A faint light over whatever is being pressed. It listens rather than
/// competes for the tap, and lets go as soon as the finger starts to scroll.
class PressHighlight extends StatefulWidget {
  const PressHighlight({super.key, required this.child, this.radius = 0});

  final Widget child;
  final double radius;

  @override
  State<PressHighlight> createState() => _PressHighlightState();
}

class _PressHighlightState extends State<PressHighlight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _light =
      AnimationController(vsync: this, duration: Motion.fast);
  Offset? _from;

  void _release() {
    if (_from == null) return;
    _from = null;
    // A quick tap still shows the whole light before it goes.
    _light.forward().whenComplete(() {
      if (mounted && _from == null) _light.reverse();
    });
  }

  @override
  void dispose() {
    _light.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (e) {
        _from = e.position;
        _light.forward();
      },
      onPointerMove: (e) {
        final from = _from;
        if (from != null && (e.position - from).distance > 14) {
          _from = null;
          _light.reverse();
        }
      },
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: CustomPaint(
        foregroundPainter: _HighlightPainter(_light, widget.radius),
        child: widget.child,
      ),
    );
  }
}

class _HighlightPainter extends CustomPainter {
  _HighlightPainter(this.light, this.radius) : super(repaint: light);

  final Animation<double> light;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (light.value == 0) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      Paint()..color = Colors.white.withValues(alpha: 0.07 * light.value),
    );
  }

  @override
  bool shouldRepaint(_HighlightPainter old) => old.radius != radius;
}
