import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/widgets.dart';

/// The player's artwork in flight between the full-bleed cover (t = 0) and the
/// small lyric header (t = 1), laid out ONCE and flown by a transform.
///
/// The window it is seen through is sized by the caller (tight constraints, one
/// box that the host lerps, with the dock's rect and the tap area on it). What is
/// inside is not: [child] is laid out in a fixed square of
/// [sideOf]`(startSize)` whatever the window is, and only scaled and clipped, so
/// the picture, the mix art and the soft edge are never laid out again nor their
/// repaint boundary repainted while the window moves.
///
/// WHY A SQUARE. A picture that is square (or wider than tall) and cropped to
/// the window with `BoxFit.cover` shows, at every moment of the flight, the
/// largest centred square-ish part of itself that fits `max(w, h)` of the
/// window. That is the same picture scaled by `max(w, h) / side` about its
/// centre, seen through the window. The window at rest is narrower than tall on a
/// phone, so the square is as wide as the window is tall and the clip trims its
/// sides.
///
/// WHAT IT CANNOT DO. A picture taller than wide, or a canvas video (whose
/// `FittedBox` crop depends on the box it fills), crops differently in a square
/// than in the window, so the host keeps laying those out in the window itself
/// (see [canReproduce]).
class MorphFixedLayout extends StatelessWidget {
  const MorphFixedLayout({
    super.key,
    required this.t,
    required this.startSize,
    required this.endSide,
    required this.cornerRadius,
    required this.child,
  });

  /// Progress of the flight, 0 = resting hero, 1 = landed header.
  final double t;

  /// The window's size at t = 0.
  final Size startSize;

  /// The window's side at t = 1 (it is square there).
  final double endSide;

  /// The window's corner radius NOW, on screen.
  final double cornerRadius;

  final Widget child;

  /// The side of the square [child] is laid out in.
  static double sideOf(Size startSize) =>
      math.max(startSize.width, startSize.height);

  /// Whether a transform reproduces the flight of a window that starts at
  /// [startSize]: the window must not be wider than tall, or the square would be
  /// larger than the window the soft edge and the crop are measured in.
  static bool canReproduce(Size startSize) =>
      startSize.height >= startSize.width && startSize.width > 0;

  /// How much [child] is scaled at [t]: the window's longer side over the
  /// square's.
  static double scaleAt(Size startSize, double endSide, double t) {
    final w = lerpDouble(startSize.width, endSide, t)!;
    final h = lerpDouble(startSize.height, endSide, t)!;
    return math.max(w, h) / sideOf(startSize);
  }

  @override
  Widget build(BuildContext context) {
    final side = sideOf(startSize);
    return ClipRRect(
      borderRadius: BorderRadius.circular(cornerRadius),
      child: Transform.scale(
        scale: scaleAt(startSize, endSide, t),
        alignment: Alignment.center,
        child: OverflowBox(
          minWidth: side,
          maxWidth: side,
          minHeight: side,
          maxHeight: side,
          child: child,
        ),
      ),
    );
  }
}
