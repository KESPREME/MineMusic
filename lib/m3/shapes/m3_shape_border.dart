part of 'm3_shapes.dart';

/// Use for a fixed outline, including artwork clips.
final class M3ShapeBorder extends _M3Border {
  M3ShapeBorder(this.shape, {super.side});

  final M3Polygon shape;

  @override
  M3Polygon get _polygon => shape;

  @override
  void _writePath(Path path, Rect rect) =>
      _write(shape.cubics, shape.cubics, 0, path, rect, 0);

  @override
  M3ShapeBorder copyWith({BorderSide? side}) =>
      M3ShapeBorder(shape, side: side ?? this.side);

  @override
  M3ShapeBorder scale(double t) => copyWith(side: side.scale(t));

  @override
  bool operator ==(Object other) =>
      other is M3ShapeBorder && other.shape == shape && other.side == side;

  @override
  int get hashCode => Object.hash(shape, side);
}

/// Reuse [morph] while the spatial spring changes [t].
final class M3MorphBorder extends _M3Border {
  M3MorphBorder(this.morph, this.t, {super.side});

  final M3Morph morph;
  final double t;

  @override
  late final M3Polygon _polygon = morph._at(t);

  @override
  void _writePath(Path path, Rect rect) => morph.writePath(t, path, rect);

  @override
  M3MorphBorder copyWith({BorderSide? side}) =>
      M3MorphBorder(morph, t, side: side ?? this.side);

  @override
  M3MorphBorder scale(double t) => copyWith(side: side.scale(t));

  @override
  bool operator ==(Object other) =>
      other is M3MorphBorder &&
      other.morph == morph &&
      other.t == t &&
      other.side == side;

  @override
  int get hashCode => Object.hash(morph, t, side);
}

class _BorderCache {
  Rect? rect;
  Path? path;
  M3Morph? tween;
}

sealed class _M3Border extends OutlinedBorder {
  _M3Border({super.side});

  final _cache = _BorderCache();
  M3Polygon get _polygon;
  void _writePath(Path path, Rect rect);

  /// The returned path is shared. Copy before modifying it.
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    if (_cache.rect != rect) {
      _cache.rect = rect;
      _cache.path = Path();
      _writePath(_cache.path!, rect);
    }
    return _cache.path!;
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) {
    if (side.strokeInset == 0) return getOuterPath(rect);
    final path = Path();
    _writePath(path, rect.deflate(side.strokeInset));
    return path;
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none) return;
    final path = side.strokeOffset == 0 ? getOuterPath(rect) : Path();
    if (side.strokeOffset != 0) {
      _writePath(path, rect.inflate(side.strokeOffset / 2));
    }
    canvas.drawPath(path, side.toPaint()..strokeJoin = StrokeJoin.round);
  }

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is _M3Border ? a._lerp(this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is _M3Border ? _lerp(b, t) : super.lerpTo(b, t);

  double? _position(M3Morph pair) {
    final self = this;
    if (self is M3MorphBorder && self.morph == pair) return self.t;
    if (self is M3ShapeBorder) {
      if (self.shape == pair.a) return 0;
      if (self.shape == pair.b) return 1;
    }
    return null;
  }

  _M3Border _lerp(_M3Border b, double t) {
    if (t == 0 || this == b) return this;
    if (t == 1) return b;
    final stroke = BorderSide.lerp(side, b.side, t.clamp(0.0, 1.0));
    final self = this;
    final pair = self is M3MorphBorder
        ? self.morph
        : b is M3MorphBorder
            ? b.morph
            : null;
    if (pair != null) {
      final x = _position(pair), y = b._position(pair);
      if (x != null && y != null) {
        return M3MorphBorder(pair, x + (y - x) * t, side: stroke);
      }
    }
    if (_cache.tween?.b != b._polygon) {
      _cache.tween = M3Morph(_polygon, b._polygon);
    }
    return M3MorphBorder(_cache.tween!, t, side: stroke);
  }
}
