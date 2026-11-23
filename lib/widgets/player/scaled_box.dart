import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Lays [child] out at its own size and paints it [scale] times as large, taking
/// up the room of what is PAINTED.
///
/// For text that changes size during a flight. Changing a `fontSize` per frame
/// builds and shapes a new paragraph per frame; keeping the font size fixed and
/// scaling the finished glyphs does not, and the line still ellipsises exactly
/// where the smaller type would: the child is given `maxWidth / scale`, so the
/// width it breaks at, once scaled, is the width the parent offered.
///
/// Unlike a bare `Transform.scale` it also scales the size it reports, so a
/// column of these keeps the spacing the smaller type would have had, and the
/// hit area is the painted one.
class ScaledBox extends SingleChildRenderObjectWidget {
  const ScaledBox({super.key, required this.scale, super.child})
      : assert(scale > 0);

  final double scale;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderScaledBox(scale);

  @override
  void updateRenderObject(BuildContext context, RenderScaledBox renderObject) {
    renderObject.scale = scale;
  }
}

class RenderScaledBox extends RenderBox
    with RenderObjectWithChildMixin<RenderBox> {
  RenderScaledBox(this._scale);

  double _scale;
  double get scale => _scale;
  set scale(double value) {
    if (_scale == value) return;
    _scale = value;
    markNeedsLayout();
  }

  BoxConstraints _inner(BoxConstraints c) => BoxConstraints(
        minWidth: c.minWidth / _scale,
        maxWidth: c.hasBoundedWidth ? c.maxWidth / _scale : double.infinity,
        minHeight: c.minHeight / _scale,
        maxHeight: c.hasBoundedHeight ? c.maxHeight / _scale : double.infinity,
      );

  @override
  double computeMinIntrinsicWidth(double height) =>
      (child?.getMinIntrinsicWidth(height / _scale) ?? 0.0) * _scale;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      (child?.getMaxIntrinsicWidth(height / _scale) ?? 0.0) * _scale;

  @override
  double computeMinIntrinsicHeight(double width) =>
      (child?.getMinIntrinsicHeight(width / _scale) ?? 0.0) * _scale;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      (child?.getMaxIntrinsicHeight(width / _scale) ?? 0.0) * _scale;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final c = child;
    if (c == null) return constraints.smallest;
    return constraints.constrain(c.getDryLayout(_inner(constraints)) * _scale);
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    c.layout(_inner(constraints), parentUsesSize: true);
    size = constraints.constrain(c.size * _scale);
  }

  Matrix4 get _matrix => Matrix4.diagonal3Values(_scale, _scale, 1.0);

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _matrix,
      (context, offset) => context.paintChild(c, offset),
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_matrix);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    return result.addWithPaintTransform(
      transform: _matrix,
      position: position,
      hitTest: (result, position) =>
          c.hitTest(result, position: position),
    );
  }
}
