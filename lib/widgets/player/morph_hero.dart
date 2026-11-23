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
/// (see [canReproduce], [canReproduceArt]).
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

  /// The narrowest picture (width over height) a transform can fly. In the square,
  /// BoxFit.cover crops a picture taller than wide to its width; in the window at
  /// rest it crops to the window's own, shorter, aspect. Below this the resting hero
  /// would show the picture zoomed by 1 / aspect (about 11% at 0.9), so it keeps
  /// the layout that crops in the window. A little under 1 because a decode rounds
  /// its height.
  static const double minArtAspect = 0.98;

  /// Whether a transform reproduces the flight of a picture of [aspect] (width over
  /// height): square or wider. An unknown size (null) is not: the layout that is
  /// right for any picture is the safe answer until it is known.
  static bool canReproduceArt(double? aspect) =>
      aspect != null && aspect >= minArtAspect;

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

/// Finds the shape (width over height) of the picture the hero shows, from the
/// decode that is already in the [ImageCache] for it.
///
/// [watch] is called from a build: it never calls [onChange] before it returns.
/// A picture that is already decoded (the usual case, the hero is warmed ahead of
/// the track) is known when [watch] returns, so the build that asks can use it. A
/// picture still decoding is unknown (`aspect == null`) and [onChange] fires when
/// it lands. One that fails stays unknown.
class ArtAspectProbe {
  ArtAspectProbe(this.onChange);

  final VoidCallback onChange;

  /// Width over height of the picture last watched; null while unknown.
  double? aspect;

  Object? _key;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  bool _inWatch = false;

  /// Starts reading [key]'s picture, unless it already is. [provider] returns
  /// the one the hero is drawn through (so the decode is shared), or null when
  /// there is no picture and the placeholder, which fits any box, is shown.
  void watch(Object key, ImageProvider? Function() provider) {
    if (key == _key) return;
    _detach();
    _key = key;
    aspect = null;
    final p = provider();
    if (p == null) {
      aspect = 1.0;
      return;
    }
    final stream = p.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        final w = info.image.width, h = info.image.height;
        info.dispose();
        if (h > 0 && identical(_stream, stream)) aspect = w / h;
        _detach();
        if (!_inWatch && aspect != null) onChange();
      },
      onError: (_, __) => _detach(),
    );
    _stream = stream;
    _listener = listener;
    _inWatch = true;
    try {
      stream.addListener(listener);
    } finally {
      _inWatch = false;
    }
  }

  void _detach() {
    final l = _listener;
    if (l != null) _stream?.removeListener(l);
    _stream = null;
    _listener = null;
  }

  void dispose() => _detach();
}