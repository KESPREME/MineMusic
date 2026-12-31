import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../widgets/picture_flight.dart';

/// [child] with its foot melting into the page's colour under the system's
/// buttons, so that what scrolls there does not run through them.
class M3FootFade extends StatelessWidget {
  const M3FootFade({super.key, required this.child, this.underMini = false});

  final Widget child;

  /// Takes in what floats over the page too: its bottom padding, which counts
  /// the mini player on a page above the shell. The last row, clear of that by
  /// the page's end, is left alone.
  final bool underMini;

  static const double _ramp = 24;

  @override
  Widget build(BuildContext context) {
    final system = _inset(context);
    final covered = underMini
        ? math.max(system, MediaQuery.paddingOf(context).bottom - 8)
        : system;
    if (covered <= 0) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        M3FootShade(
            color: Theme.of(context).colorScheme.surface, cover: covered),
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
  const M3FootShade(
      {super.key,
      required this.color,
      this.strength = 1,
      this.foot,
      this.cover});

  final Color color;
  final double strength;

  /// How high the solid part stands; the system's part when null.
  final double? cover;

  /// The lower edge of a sheet that is on its way, from the bottom of the
  /// screen: the shade is at that edge, or at the system's part if that is
  /// higher. Null is the bottom of the screen.
  final double? foot;

  static const double _ramp = M3FootFade._ramp;

  @override
  Widget build(BuildContext context) {
    final inset = cover ?? M3FootFade._inset(context);
    final full = color.withValues(alpha: strength);
    final foot = this.foot;
    final solid = foot == null ? inset : math.max(0.0, inset - foot);
    return Positioned(
      left: 0,
      right: 0,
      bottom: foot ?? 0,
      height: foot == null && inset == 0 ? 0 : solid + _ramp,
      child: IgnorePointer(
        // On a page a tile is opening, it comes with the page's ground.
        child: PictureStage(
          index: kStageGround,
          child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color.withValues(alpha: 0), full, full],
              stops: [0, _ramp / (solid + _ramp), 1],
            ),
          ),
          ),
        ),
      ),
    );
  }
}
