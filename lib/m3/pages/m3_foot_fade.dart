import 'package:flutter/material.dart';

/// [child] with its foot melting into the page's colour under the system's
/// buttons, so that what scrolls there does not run through them.
class M3FootFade extends StatelessWidget {
  const M3FootFade({super.key, required this.child});

  final Widget child;

  static const double _ramp = 24;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surface;
    // The system's own part: the padding here counts the player and the bar.
    final view = View.of(context);
    final inset = view.viewPadding.bottom / view.devicePixelRatio;
    if (inset == 0) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: inset + _ramp,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    color.withValues(alpha: 0),
                    color.withValues(alpha: .9),
                    color.withValues(alpha: .9),
                  ],
                  stops: [0, _ramp / (inset + _ramp), 1],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
