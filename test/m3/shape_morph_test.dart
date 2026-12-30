import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/shapes/m3_shapes.dart';

const box = Rect.fromLTWH(8, 12, 192, 192);

double _side(Offset a, Offset b, Offset p) =>
    (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx);

double area(Path path, {String? pair}) {
  final metric = path.computeMetrics().single;
  expect(metric.isClosed, isTrue);
  expect(metric.length.isFinite, isTrue);
  expect(path.getBounds().isFinite, isTrue);
  const count = 256;
  final first = metric.getTangentForOffset(0)!.position;
  final points = [first];
  var last = first;
  var sum = 0.0;
  for (var i = 1; i <= count; i++) {
    final p = i == count
        ? first
        : metric.getTangentForOffset(metric.length * i / count)!.position;
    sum += last.dx * p.dy - p.dx * last.dy;
    if (pair != null) {
      // A loop can preserve signed area. Check nonadjacent chords too.
      final left = math.min(last.dx, p.dx), right = math.max(last.dx, p.dx);
      for (var j = 1; j < i - 1; j++) {
        final a = points[j - 1], b = points[j];
        if (a.dx < left && b.dx < left || a.dx > right && b.dx > right) {
          continue;
        }
        if (_side(a, b, last) * _side(a, b, p) < 0 &&
            _side(last, p, a) * _side(last, p, b) < 0) {
          fail('$pair crosses at segments $j and $i');
        }
      }
      points.add(p);
    }
    last = p;
  }
  return sum / 2;
}

void main() {
  test('35 named, cached, normalized cubic outlines', () {
    final shapes = M3Shapes.all;
    expect(shapes.map((s) => s.name).toSet(), hasLength(35));
    expect(shapes, hasLength(35));
    expect(M3Shapes.circle, same(shapes.first));
    expect(M3Shapes.heart, same(shapes.last));
    for (final s in shapes) {
      expect(s.cubics.length % 6, 0);
      expect(s.cubics, everyElement(inInclusiveRange(0, 1)));
      expect(() => s.cubics[0] = 0, throwsUnsupportedError);
    }
  });

  test('all ordered pairs stay closed, finite and clockwise with bounded area',
      () {
    final shapes = M3Shapes.all;
    final areas = {
      for (final s in shapes) s: area(M3ShapeBorder(s).getOuterPath(box))
    };
    final path = Path();
    for (final a in shapes) {
      expect(areas[a], greaterThan(0));
      for (final b in shapes) {
        final morph = M3Morph(a, b);
        for (final t in [0.25, 0.5, 0.75]) {
          morph.writePath(t, path, box);
          final pair = '${a.name} -> ${b.name} at $t';
          expect(
              area(path, pair: pair),
              inInclusiveRange(0.5 * math.min(areas[a]!, areas[b]!),
                  1.3 * math.max(areas[a]!, areas[b]!)),
              reason: pair);
        }
      }
    }
  });

  test('endpoints preserve outlines, including notches and square pixels', () {
    final path = Path();
    for (final shape in M3Shapes.all) {
      final original = M3ShapeBorder(shape).getOuterPath(box);
      M3Morph(shape, M3Shapes.softBoom).writePath(0, path, box);
      expect(area(path), closeTo(area(original), 100), reason: shape.name);
      M3Morph(M3Shapes.heart, shape).writePath(1, path, box);
      expect(area(path), closeTo(area(original), 100), reason: shape.name);
    }
  });

  test('path reuse, rotation in radians and bounded spatial overshoot', () {
    final path = Path();
    final morph = M3Morph(M3Shapes.semiCircle, M3Shapes.square);
    Rect bounds(double t, [double rotation = 0]) {
      morph.writePath(t, path, box, rotation: rotation);
      expect(area(path), greaterThan(0));
      return path.getBounds();
    }

    expect(bounds(-1), bounds(-0.2));
    expect(bounds(-0.1).height, lessThan(bounds(0).height));
    expect(bounds(1.1).height, greaterThan(bounds(1).height));
    expect(bounds(2), bounds(1.2));
    expect(bounds(0, math.pi / 2).width, closeTo(bounds(0).height, .01));
    expect(bounds(double.nan).isFinite, isTrue);
  });

  test('outlined borders cache by rect and interpolate shape and side', () {
    final a = M3ShapeBorder(M3Shapes.circle);
    final b = M3ShapeBorder(M3Shapes.square, side: const BorderSide(width: 4));
    expect(a.getOuterPath(box), same(a.getOuterPath(box)));
    final mid = OutlinedBorder.lerp(a, b, .5)!;
    expect(mid, isA<M3MorphBorder>());
    expect(mid.side.width, 2);
    final path = mid.getOuterPath(box);
    expect(path, same(mid.getOuterPath(box)));
    expect(area(path),
        inExclusiveRange(area(a.getOuterPath(box)), area(b.getOuterPath(box))));
    expect(area(mid.getInnerPath(box)), lessThan(area(path)));
    expect(area(OutlinedBorder.lerp(mid, b, .5)!.getOuterPath(box)),
        greaterThan(area(path)));
    expect(mid.getOuterPath(box.shift(const Offset(16, 0))).getBounds().left,
        closeTo(path.getBounds().left + 16, .001));
  });

  test('play button uses a capped circle radius and physical corner dp', () {
    const play = M3RoundRectMorph(toRadius: 28);
    const dst = Rect.fromLTWH(0, 0, 96, 96);
    expect(play.rrect(0, dst).tlRadiusX, 48);
    expect(play.rrect(.5, dst).tlRadiusX, 38);
    expect(play.rrect(1, dst).tlRadiusX, 28);
    expect(play.rrect(-.2, dst).tlRadiusX, 48);
    expect(play.rrect(2, dst).tlRadiusX, 24);
    final path = Path();
    play.writePath(1, path, dst);
    expect(path.getBounds(), dst);
    expect(path.computeMetrics().single.isClosed, isTrue);
  });
}
