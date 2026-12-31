import 'package:flutter/material.dart';

/// [child] with its foot melting into the page's colour under the system's
/// buttons, so that what scrolls there does not run through them.
class M3FootFade extends StatelessWidget {
  const M3FootFade({super.key, required this.child});

  final Widget child;

  static const double _ramp = 24;

  @override
  Widget build(BuildContext context) {
    if (_inset(context) == 0) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        M3FootShade(color: Theme.of(context).colorScheme.surface),
      ],
    );
  }

  /// The system's own part: the padding here counts the player and the bar.
  static double _inset(BuildContext context) {
    final view = View.of(context);
    return view.viewPadding.bottom / view.devicePixelRatio;
  }
}

/// The shade alone, for a [Stack] that fills the screen.
class M3FootShade extends StatelessWidget {
  const M3FootShade({super.key, required this.color, this.strength = 1});

  final Color color;
  final double strength;

  static const double _ramp = M3FootFade._ramp;

  @override
  Widget build(BuildContext context) {
    final inset = M3FootFade._inset(context);
    final full = color.withValues(alpha: .9 * strength);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: inset == 0 ? 0 : inset + _ramp,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color.withValues(alpha: 0), full, full],
              stops: [0, _ramp / (inset + _ramp), 1],
            ),
          ),
        ),
      ),
    );
  }
}
