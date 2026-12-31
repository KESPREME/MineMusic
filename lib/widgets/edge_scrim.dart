// lib/widgets/edge_scrim.dart
//
// SCROLL EDGES, PAINTED.
//
// Content runs under the system bars and under the floating chrome. Where it
// does, it melts into black instead of being cut by a line, so the clock, the
// tab labels and the mini player stay readable over a bright cover.
//
// Each fade is one gradient rectangle: no blur, no save layer, no shader mask.
// It sits above the page and below the glass, which therefore still has the
// (dimmed) picture to refract.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Alpha along a fade, from its clear edge (0) to the screen edge (1): a slow
/// start so no line shows where it begins.
const List<double> _stops = [0.0, 0.08, 0.18, 0.30, 0.45, 0.62, 0.80, 1.0];

/// Bottom: most of the darkening in the first half, then nearly level behind the
/// chrome.
const List<double> _ramp = [0.0, 0.08, 0.32, 0.61, 0.81, 0.90, 0.95, 1.0];

/// Top: a longer, even S-curve. The fade is short there, and the bottom's steep
/// start reads as an edge across a cover.
const List<double> _topRamp = [0.0, 0.03, 0.12, 0.27, 0.48, 0.70, 0.88, 1.0];

/// How dark the fade is at the very edge of the screen.
const double kEdgeScrimBottom = 0.92;
const double kEdgeScrimTop = 0.86;

/// How far above the floating chrome the bottom fade begins.
const double kEdgeScrimLead = 36;

/// How far below the status bar the top fade ends.
const double kEdgeScrimTail = 36;

/// The fade behind the bottom chrome: [MediaQueryData.padding] of the page (the
/// nav bar and mini player, or just the system navigation) plus [lead].
class BottomEdgeScrim extends StatelessWidget {
  const BottomEdgeScrim({super.key, this.lead = kEdgeScrimLead});

  final double lead;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).bottom;
    return IgnorePointer(
      child: SizedBox(
        width: double.infinity,
        height: inset + lead,
        child: const CustomPaint(
          painter: EdgeScrimPainter(atBottom: true, peak: kEdgeScrimBottom),
        ),
      ),
    );
  }
}

/// The fade under the status bar. [strength] 0 paints nothing.
class TopEdgeScrim extends StatelessWidget {
  const TopEdgeScrim({super.key, this.strength, this.tail = kEdgeScrimTail});

  /// 0..1, repainted as it changes; null is always 1.
  final ValueListenable<double>? strength;
  final double tail;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).top;
    return IgnorePointer(
      child: SizedBox(
        width: double.infinity,
        height: inset + tail,
        child: CustomPaint(
          painter: EdgeScrimPainter(atBottom: false, peak: kEdgeScrimTop, strength: strength),
        ),
      ),
    );
  }
}

/// Wraps a page whose list runs under the status bar: the fade appears as the
/// page scrolls (tied to the offset, [kScrollEdgeRamp] dp to full) and is not
/// there at all at the top.
///
/// Only the page's own vertical scrolling counts, never a rail inside it.
class ScrollEdgeFade extends StatefulWidget {
  const ScrollEdgeFade({super.key, required this.child, this.tail = kEdgeScrimTail});

  final Widget child;
  final double tail;

  @override
  State<ScrollEdgeFade> createState() => _ScrollEdgeFadeState();
}

/// Scroll distance over which the top fade reaches full strength.
const double kScrollEdgeRamp = 24;

class _ScrollEdgeFadeState extends State<ScrollEdgeFade> {
  final ValueNotifier<double> _strength = ValueNotifier(0);

  void _read(ScrollMetrics m, int depth) {
    if (depth != 0 || m.axis != Axis.vertical || !m.hasPixels) return;
    _strength.value = ((m.pixels - m.minScrollExtent) / kScrollEdgeRamp).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _strength.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.passthrough,
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) {
            _read(n.metrics, n.depth);
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              _read(n.metrics, n.depth);
              return false;
            },
            child: widget.child,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: TopEdgeScrim(strength: _strength, tail: widget.tail),
        ),
      ],
    );
  }
}

/// One black gradient, eased, clear at its inner edge.
class EdgeScrimPainter extends CustomPainter {
  const EdgeScrimPainter({required this.atBottom, required this.peak, this.strength})
      : super(repaint: strength);

  final bool atBottom;
  final double peak;
  final ValueListenable<double>? strength;

  /// The colours from the fade's clear edge to the screen edge.
  @visibleForTesting
  List<Color> colors(double amount) =>
      [for (final a in atBottom ? _ramp : _topRamp) Color.fromRGBO(0, 0, 0, a * peak * amount)];

  @override
  void paint(Canvas canvas, Size size) {
    final amount = (strength?.value ?? 1).clamp(0.0, 1.0);
    if (amount <= 0 || size.isEmpty) return;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: atBottom ? Alignment.topCenter : Alignment.bottomCenter,
          end: atBottom ? Alignment.bottomCenter : Alignment.topCenter,
          colors: colors(amount),
          stops: _stops,
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(EdgeScrimPainter old) =>
      old.atBottom != atBottom || old.peak != peak || old.strength != strength;
}
