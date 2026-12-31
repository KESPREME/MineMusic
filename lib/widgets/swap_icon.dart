import 'package:flutter/material.dart';

import '../design/tokens/motion.dart';

/// An icon that changes state (favourite on and off) by growing into the new
/// one instead of switching between two frames.
class SwapIcon extends StatelessWidget {
  const SwapIcon(this.icon, {super.key, this.color, this.size});

  final IconData icon;
  final Color? color;
  final double? size;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.resolve(context, Motion.fast),
        switchInCurve: Motion.enter,
        switchOutCurve: Motion.exit,
        transitionBuilder: (child, animation) => ScaleTransition(
          scale: Tween<double>(begin: 0.6, end: 1).animate(animation),
          child: FadeTransition(opacity: animation, child: child),
        ),
        child: Icon(icon, key: ValueKey(icon), color: color, size: size),
      );
}
