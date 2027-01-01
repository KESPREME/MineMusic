import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';
import '../../services/moments/moment.dart';
import 'moment_art_painter.dart';

/// The card's drawing. It comes to life once, when it can first be seen, and
/// then holds still: no frames at rest. Still at once with reduced motion.
class MomentArt extends StatefulWidget {
  const MomentArt({
    super.key,
    required this.kind,
    this.size = 72,
    this.radius = 16,
  });

  final MomentKind kind;
  final double size;
  final double radius;

  @override
  State<MomentArt> createState() => _MomentArtState();
}

class _MomentArtState extends State<MomentArt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal =
      AnimationController(vsync: this, duration: Motion.momentArt);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _started = true;
      _reveal.value = 1;
    } else if (!_started && TickerMode.valuesOf(context).enabled) {
      _started = true;
      _reveal.forward();
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    return ExcludeSemantics(
      child: RepaintBoundary(
        // A hairline round the picture, so that a pale one keeps its edge on a
        // pale card.
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
                color: Theme.of(context)
                    .colorScheme
                    .onSurface
                    .withValues(alpha: .1)),
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: CustomPaint(
              size: Size.square(widget.size),
              painter: MomentArtPainter(widget.kind, _reveal),
            ),
          ),
        ),
      ),
    );
  }
}
