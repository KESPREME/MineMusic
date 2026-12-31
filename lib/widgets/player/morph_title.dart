import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../theme/app_font.dart';
import '../track_swap.dart';
import 'scaled_box.dart';

/// The title and artist of the player while the lyrics morph moves them between
/// the artwork page (24 / 17sp) and the header (15 / 13sp).
///
/// Between the two ends the type is NOT resized: it is set once at its large size
/// and the finished line is scaled ([ScaledBox]), so a frame of the flight does
/// not build and shape a new paragraph. The line is still given the width the
/// smaller type would have had, so it ellipsises where it always did.
///
/// At the two ends (t = 0 and t = 1, where the player rests) the type is set at
/// its real size, unscaled, so a resting frame is what it always was.
class MorphTitleBlock extends StatelessWidget {
  const MorphTitleBlock({
    super.key,
    required this.t,
    required this.identity,
    required this.title,
    required this.artist,
  });

  /// Progress of the flight, 0 = artwork page, 1 = landed header.
  final double t;

  /// What the words belong to (the track id), for [TrackTextSwap].
  final Object identity;
  final String title;
  final String artist;

  static const double titleStart = 24.0, titleEnd = 15.0;
  static const double artistStart = 17.0, artistEnd = 13.0;

  /// Whether the player is between its two resting places.
  static bool inFlight(double t) => t > 0.0 && t < 1.0;

  /// How much the large type is scaled at [t] to be the size it would have been.
  static double titleScale(double t) =>
      inFlight(t) ? lerpDouble(titleStart, titleEnd, t)! / titleStart : 1.0;

  static double artistScale(double t) =>
      inFlight(t) ? lerpDouble(artistStart, artistEnd, t)! / artistStart : 1.0;

  // The one thing the scaled type cannot follow is the title's tracking, which
  // eases from -0.3 to 0 as it shrinks: a tracking value scales with the type,
  // so it is held at the middle of its range for the flight. The line is a hair
  // wider or narrower than it was at the two ends of the flight, by well under
  // a pixel per letter.
  static const double _flightTracking = -0.15;
  static const double _flightArtistAlpha = 0.665;

  // Not cached across builds: the family and weight are the listener's setting
  // (AppFont), and a style held in a static would outlive a change to them. Two
  // equal styles in a row are free to the paragraph either way.
  TextStyle get _titleStyle => inFlight(t)
      ? AppFont.style(
          color: Colors.white,
          fontSize: titleStart,
          fontWeight: FontWeight.w700,
          letterSpacing: _flightTracking,
          height: 1.15,
        )
      : AppFont.style(
          color: Colors.white,
          fontSize: lerpDouble(titleStart, titleEnd, t)!,
          fontWeight: FontWeight.w700,
          letterSpacing: lerpDouble(-0.3, 0.0, t)!,
          height: 1.15,
        );

  TextStyle get _artistStyle => inFlight(t)
      ? AppFont.style(
          color: Colors.white.withValues(alpha: _flightArtistAlpha),
          fontSize: artistStart,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.1,
          height: 1.15,
        )
      : AppFont.style(
          color: Colors.white.withValues(alpha: lerpDouble(0.68, 0.65, t)!),
          fontSize: lerpDouble(artistStart, artistEnd, t)!,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.1,
          height: 1.15,
        );
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The words change hands once, at the handoff of a mix (or on a skip):
        // see track_swap.dart.
        TrackTextSwap(
          identity: identity,
          child: ScaledBox(
            scale: titleScale(t),
            child: Text(
              title,
              style: _titleStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        SizedBox(height: lerpDouble(3.0, 2.0, t)!),
        TrackTextSwap(
          identity: identity,
          lag: 0.18,
          child: ScaledBox(
            scale: artistScale(t),
            child: Text(
              artist,
              style: _artistStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
    );
  }
}

/// The two round buttons (favourite, options) while the lyrics morph shrinks them
/// from 42dp to 36dp: built at 42 and scaled about their top right corner (the
/// corner they are anchored by) while the player is between its two resting
/// places, and built at their real size at the two ends.
abstract final class MorphButton {
  static const double sizeStart = 42.0, sizeEnd = 36.0;
  static const double iconStart = 22.0, iconEnd = 19.0;

  static bool _flying(double t) => MorphTitleBlock.inFlight(t);

  /// The scale to apply to a button built at [size].
  static double scale(double t) =>
      _flying(t) ? lerpDouble(sizeStart, sizeEnd, t)! / sizeStart : 1.0;

  static double size(double t) =>
      _flying(t) ? sizeStart : lerpDouble(sizeStart, sizeEnd, t)!;

  static double iconSize(double t) =>
      _flying(t) ? iconStart : lerpDouble(iconStart, iconEnd, t)!;
}