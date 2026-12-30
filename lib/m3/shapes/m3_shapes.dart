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

  /// A square with its corners cut on a circle of [radius], as a share of the
  /// side. For an outline that has to turn into one of [M3Shapes].
  factory M3Polygon.roundedSquare(double radius) {
    final r = radius.clamp(.001, .499), s = 1 - r;
    final k = r * (1 - .5522847498); // From the corner to a control point.
    final cubics = <double>[];
    var x = 1.0, y = .5;
    void line(double toX, double toY) {
      cubics.addAll([
        x + (toX - x) / 3, y + (toY - y) / 3, //
        x + (toX - x) * 2 / 3, y + (toY - y) * 2 / 3, toX, toY,
      ]);
      x = toX;
      y = toY;
    }

    void turn(
        double ax, double ay, double bx, double by, double toX, double toY) {
      cubics.addAll([ax, ay, bx, by, toX, toY]);
      x = toX;
      y = toY;
    }

    line(1, s);
    turn(1, 1 - k, 1 - k, 1, s, 1);
    line(r, 1);
    turn(k, 1, 0, 1 - k, 0, s);
    line(0, r);
    turn(0, k, k, 0, r, 0);
    line(s, 0);
    turn(1 - k, 0, 1, k, 1, r);
    line(1, .5);
    return M3Polygon._('roundedSquare', cubics);
  }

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
