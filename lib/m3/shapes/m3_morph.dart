part of 'm3_shapes.dart';

const _turn = 2 * math.pi;

double _progress(double t) => t.isNaN ? 0 : t.clamp(-.2, 1.2);

/// Match once per shape pair. Only the path commands run during painting.
final class M3Morph {
  M3Morph(this.a, this.b) {
    if (identical(a, b)) {
      _from = _to = a.cubics;
      return;
    }
    // Merge the two sets of corner angles. A ray through a corner cuts
    // the opposite curve, preserving both silhouettes and winding order.
    final left = _Contour(a);
    final right = _Contour(b);
    while (!left.done && !right.done) {
      final angle = math.min(left.angle, right.angle);
      left.takeThrough(angle);
      right.takeThrough(angle);
    }
    assert(left.done && right.done);
    _from = Float64List.fromList(left.output);
    _to = Float64List.fromList(right.output);
  }

  final M3Polygon a;
  final M3Polygon b;
  late final List<double> _from;
  late final List<double> _to;

  /// Overwrites [reuse]. Rotation is clockwise in radians about [dst]'s
  /// center. Spatial springs may travel 20 percent beyond either end.
  void writePath(double t, Path reuse, Rect dst, {double rotation = 0}) {
    _write(_from, _to, _progress(t), reuse, dst, rotation);
  }

  /// The shape as it stands at [t], for a morph interrupted on its way.
  M3Polygon at(double t) => _at(t);

  // Used only when a border tween is interrupted by an unrelated pair.
  M3Polygon _at(double t) {
    t = _progress(t);
    if (t == 0) return a;
    if (t == 1) return b;
    return M3Polygon._(
        'morph',
        [
          for (var i = 0; i < _from.length; i++)
            _from[i] + (_to[i] - _from[i]) * t,
        ],
        poleX: a._poleX + (b._poleX - a._poleX) * t);
  }
}

/// Walks an outline once, retaining the unused tail of a split cubic.
class _Contour {
  _Contour(this.shape) {
    start = point(shape.cubics.length - 2);
    load();
  }

  final M3Polygon shape;
  final output = <double>[];
  int index = 0;
  late Offset start, c1, c2, end;

  bool get done => index == shape._angles.length;
  double get angle => shape._angles[index];

  Offset point(int i) => Offset(shape.cubics[i], shape.cubics[i + 1]);

  void load() {
    c1 = point(index * 6);
    c2 = point(index * 6 + 2);
    end = point(index * 6 + 4);
  }

  void append(Offset a, Offset b, Offset c) {
    output
      ..add(a.dx)
      ..add(a.dy)
      ..add(b.dx)
      ..add(b.dy)
      ..add(c.dx)
      ..add(c.dy);
  }

  void takeThrough(double target) {
    if (target == angle) {
      append(c1, c2, end);
      start = end;
      index++;
      if (!done) load();
      return;
    }

    // Project onto the ray normal. Bisection is stable even on corners
    // where a derivative vanishes. No inverse trig in the search.
    final x = -math.sin(target);
    final y = math.cos(target);
    double project(Offset p) => x * (p.dx - shape._poleX) + y * (p.dy - .5);
    final a = project(start),
        b = project(c1),
        c = project(c2),
        d = project(end);
    var lo = 0.0, hi = 1.0;
    for (var i = 0; i < 20; i++) {
      final t = (lo + hi) * .5, u = 1 - t;
      if (u * u * (u * a + 3 * t * b) + t * t * (3 * u * c + t * d) < 0) {
        lo = t;
      } else {
        hi = t;
      }
    }

    // De Casteljau split, retaining the original tangents.
    final t = (lo + hi) * .5;
    final l = Offset.lerp(start, c1, t)!;
    final m = Offset.lerp(c1, c2, t)!;
    final r = Offset.lerp(c2, end, t)!;
    final ll = Offset.lerp(l, m, t)!;
    final rr = Offset.lerp(m, r, t)!;
    start = Offset.lerp(ll, rr, t)!;
    append(l, ll, start);
    c1 = rr;
    c2 = r;
  }
}

// Fold scaling and rotation into the cubic commands to avoid allocating a
// transformed path or any temporary points per frame.
void _write(List<double> a, List<double> b, double t, Path path, Rect dst,
    double rotation) {
  path.reset();
  if (dst.isEmpty || !dst.isFinite) return;
  final radians = rotation.isFinite ? rotation : 0.0;
  final c = math.cos(radians), s = math.sin(radians);
  final xx = dst.width * c, xy = -dst.height * s;
  final yx = dst.width * s, yy = dst.height * c;
  final ox = dst.left + (dst.width - xx - xy) * .5;
  final oy = dst.top + (dst.height - yx - yy) * .5;
  double at(int i) => a[i] + t * (b[i] - a[i]);
  final sx = at(a.length - 2), sy = at(a.length - 1);
  path.moveTo(ox + xx * sx + xy * sy, oy + yx * sx + yy * sy);
  for (var i = 0; i < a.length; i += 6) {
    final x1 = at(i), y1 = at(i + 1), x2 = at(i + 2), y2 = at(i + 3);
    final x3 = at(i + 4), y3 = at(i + 5);
    path.cubicTo(
      ox + xx * x1 + xy * y1,
      oy + yx * x1 + yy * y1,
      ox + xx * x2 + xy * y2,
      oy + yx * x2 + yy * y2,
      ox + xx * x3 + xy * y3,
      oy + yx * x3 + yy * y3,
    );
  }
  path.close();
}

/// Fast play-button morph. Radii are dp, with null meaning fully round.
final class M3RoundRectMorph {
  const M3RoundRectMorph(
      {this.fromRadius, this.toRadius = M3Corners.extraLarge});

  final double? fromRadius;
  final double? toRadius;

  RRect rrect(double t, Rect dst) {
    final full = dst.shortestSide / 2;
    final a = fromRadius ?? full, b = toRadius ?? full;
    final radius = (a + (b - a) * _progress(t)).clamp(0.0, full);
    return RRect.fromRectAndRadius(dst, Radius.circular(radius));
  }

  void writePath(double t, Path reuse, Rect dst) {
    reuse.reset();
    if (!dst.isEmpty) reuse.addRRect(rrect(t, dst));
  }
}
