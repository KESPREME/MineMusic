import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart';

import '../tokens/m3_corners.dart';

part 'm3_shape_data.dart';
part 'm3_morph.dart';
part 'm3_shape_border.dart';

/// A clockwise outline in the unit square. Its seam is at three o'clock.
final class M3Polygon {
  M3Polygon._(this.name, this.cubics, {double poleX = .5}) : _poleX = poleX;

  final String name;

  /// Each six values give control 1, control 2 and the end point (x, y).
  /// The final end point is also the start of the first cubic.
  final List<double> cubics;

  // Pixel Triangle needs a pole to the left of its first stair.
  final double _poleX;
  late final List<double> _angles = [
    for (var i = 4; i < cubics.length - 2; i += 6)
      math.atan2(cubics[i + 1] - .5, cubics[i] - _poleX) % _turn,
    _turn,
  ];
}
