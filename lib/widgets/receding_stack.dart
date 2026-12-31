/// Large cards that hold at the top of a scrolling page and recede while what
/// follows slides over them.
///
/// Both themes use it. Everything follows the scroll offset alone and is worked
/// out while painting: a scroll builds nothing and lays nothing out, the motion
/// stops when the finger stops and runs back exactly.
///
/// With reduced motion or a screen reader it is a plain column.
library;

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../services/screen_reader.dart';

/// A column in the page's vertical scroll. A child wrapped in [Recede] holds at
/// the line when it gets there, until the child after it has arrived. The last
/// child has nothing to come over it and scrolls like any other, as does one too
/// tall for the screen.
class RecedingStack extends StatelessWidget {
  const RecedingStack({
    super.key,
    this.gap = 0,
    this.inset = 0,
    this.enabled = true,
    required this.children,
  });

  /// Between one child and the next.
  final double gap;

  /// The line, below the top of the scroll view and whatever is pinned there as
  /// a sliver.
  final double inset;

  /// False where the theme asks for still pages.
  final bool enabled;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ScreenReader.instance.changes,
        builder: (context, _) => _Stack(
          gap: gap,
          inset: inset,
          position: enabled &&
                  !MediaQuery.disableAnimationsOf(context) &&
                  !ScreenReader.instance.isOn(context)
              ? Scrollable.maybeOf(context, axis: Axis.vertical)?.position
              : null,
          children: children,
        ),
      );
}

/// A child of [RecedingStack] that holds and goes back.
class Recede extends ParentDataWidget<_StackData> {
  Recede({
    super.key,
    this.scale = .92,
    this.opacity = 0,
    this.lag = 0,
    this.reach = 0,
    required Widget child,
  }) : super(child: RepaintBoundary(child: child));

  /// Its size about the middle of its top edge, and how much of it shows, once
  /// the next child has reached the line.
  final double scale;
  final double opacity;

  /// The share of the scroll it still moves by while it holds.
  final double lag;

  /// How much further the next child must come before it has covered this one
  /// for good, such as the radius of its corners.
  final double reach;

  @override
  void applyParentData(RenderObject renderObject) {
    final data = renderObject.parentData! as _StackData;
    final next = (scale: scale, opacity: opacity, lag: lag, reach: reach);
    if (data.recede == next) return;
    data.recede = next;
    renderObject.parent?.markNeedsPaint();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => RecedingStack;
}

/// Inside a child that holds: keeps the page's speed, leaving what holds, and is
/// gone a third of the way. For the words on a picture.
class ScrollsAway extends StatelessWidget {
  const ScrollsAway({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Away(
      position: Scrollable.maybeOf(context, axis: Axis.vertical)?.position,
      child: child);
}

typedef _Recede = ({double scale, double opacity, double lag, double reach});

/// Where a child is drawn: [dy] below its place, at [scale], [opacity] of it
/// showing. [past] is how far the page has gone beyond the line.
typedef _Look = ({
  double past,
  double dy,
  double scale,
  double opacity,
  bool covered,
  bool gone,
});

const _Look _rest =
    (past: 0, dy: 0, scale: 1, opacity: 1, covered: false, gone: false);

class _StackData extends ContainerBoxParentData<RenderBox> {
  _Recede? recede;
  final move = LayerHandle<TransformLayer>();
  final fade = LayerHandle<OpacityLayer>();

  void drop() {
    move.layer = null;
    fade.layer = null;
  }

  @override
  void detach() {
    drop();
    super.detach();
  }
}

class _Stack extends MultiChildRenderObjectWidget {
  const _Stack({
    required this.gap,
    required this.inset,
    required this.position,
    required super.children,
  });

  final double gap;
  final double inset;

  /// Null where nothing is to hold.
  final ScrollPosition? position;

  @override
  _RenderStack createRenderObject(BuildContext context) =>
      _RenderStack(gap, inset, position);

  @override
  void updateRenderObject(BuildContext context, _RenderStack renderObject) =>
      renderObject
        ..gap = gap
        ..inset = inset
        ..position = position;
}

class _RenderStack extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _StackData> {
  /// The most of the scroll view's height a child may take and still hold.
  static const double _fits = .6;

  _RenderStack(this._gap, this._inset, this._position);

  double _gap;
  double _inset;
  ScrollPosition? _position;

  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  set inset(double value) {
    if (value == _inset) return;
    _inset = value;
    _scrolled();
  }

  set position(ScrollPosition? value) {
    if (identical(value, _position)) return;
    if (attached) _position?.removeListener(_scrolled);
    _position = value;
    if (attached) _position?.addListener(_scrolled);
    markNeedsCompositingBitsUpdate();
    _scrolled();
  }

  void _scrolled() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position?.addListener(_scrolled);
  }

  @override
  void detach() {
    _position?.removeListener(_scrolled);
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _StackData) child.parentData = _StackData();
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    var y = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      child.layout(BoxConstraints.tightFor(width: width), parentUsesSize: true);
      (child.parentData! as _StackData).offset = Offset(0, y);
      y += child.size.height + (childAfter(child) == null ? 0 : _gap);
    }
    size = constraints.constrain(Size(width, y));
  }

  /// How far the page has scrolled since the top of this column met the line.
  /// From the scroll offset, not from where things were painted last.
  double get _scrolledPast {
    final position = _position;
    if (position == null || !position.hasPixels || !hasSize) return 0;
    final viewport = RenderAbstractViewport.maybeOf(this);
    if (viewport == null) return 0;
    return position.pixels + _inset - viewport.getOffsetToReveal(this, 0).offset;
  }

  _Look _look(RenderBox child, double scrolled) {
    final data = child.parentData! as _StackData;
    final recede = data.recede;
    final next = data.nextSibling;
    final position = _position;
    if (recede == null || next == null || position == null) return _rest;
    // One that does not fit would hold with its foot never seen.
    if (child.size.height > position.viewportDimension * _fits) return _rest;
    final past = scrolled - data.offset.dy;
    if (past <= 0) return _rest;
    // Until the next one is at the line.
    final extent = (next.parentData! as _StackData).offset.dy - data.offset.dy;
    final t = extent <= 0 ? 1.0 : math.min(1.0, past / extent);
    final opacity = 1 - (1 - recede.opacity) * t;
    // Gone: not drawn, and where it was laid out is where it is said to be.
    if (opacity <= 0 || past >= extent + recede.reach) {
      return (
        past: past,
        dy: 0,
        scale: 1,
        opacity: 0,
        covered: true,
        gone: true,
      );
    }
    return (
      past: past,
      dy: past * (1 - recede.lag),
      scale: 1 - (1 - recede.scale) * t,
      opacity: opacity,
      covered: t >= .5,
      gone: false,
    );
  }

  /// The child's own transform, without its place in the column.
  Matrix4 _held(_Look look) => Matrix4.identity()
    ..translateByDouble(size.width / 2, look.dy, 0, 1)
    ..scaleByDouble(look.scale, look.scale, 1, 1)
    ..translateByDouble(-size.width / 2, 0, 0, 1);

  @override
  bool get alwaysNeedsCompositing => _position != null && childCount > 1;

  @override
  void paint(PaintingContext context, Offset offset) {
    final scrolled = _scrolledPast;
    // In order, so that each child lies over the one before it.
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as _StackData;
      final look = _look(child, scrolled);
      final box = child;
      if (look.gone) {
        data.drop();
      } else if (look.past == 0) {
        data.drop();
        context.paintChild(box, offset + data.offset);
      } else {
        void moved(PaintingContext context, Offset offset) {
          data.move.layer = context.pushTransform(
            needsCompositing,
            offset + data.offset,
            _held(look),
            (context, offset) => context.paintChild(box, offset),
            oldLayer: data.move.layer,
          );
        }

        final alpha = (look.opacity * 255).round();
        if (alpha >= 255) {
          data.fade.layer = null;
          moved(context, offset);
        } else {
          data.fade.layer = context.pushOpacity(offset, alpha, moved,
              oldLayer: data.fade.layer);
        }
      }
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final data = child.parentData! as _StackData;
    final look = _look(child, _scrolledPast);
    transform.translateByDouble(data.offset.dx, data.offset.dy, 0, 1);
    if (look.past > 0) transform.multiply(_held(look));
  }

  /// What the next child has not come over, so that a picture flying from a
  /// held child leaves from the part that shows.
  @override
  Rect? describeApproximatePaintClip(RenderObject child) {
    final box = child as RenderBox;
    final look = _look(box, _scrolledPast);
    if (look.past == 0 || look.gone) return null;
    final next = (box.parentData! as _StackData).nextSibling!;
    return Rect.fromLTRB(
        0, 0, size.width, (next.parentData! as _StackData).offset.dy);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final scrolled = _scrolledPast;
    for (var child = lastChild; child != null; child = childBefore(child)) {
      final look = _look(child, scrolled);
      // Mostly covered: no taps.
      if (look.covered) continue;
      final data = child.parentData! as _StackData;
      final box = child;
      final transform = Matrix4.identity()
        ..translateByDouble(data.offset.dx, data.offset.dy, 0, 1);
      if (look.past > 0) transform.multiply(_held(look));
      if (result.addWithPaintTransform(
        transform: transform,
        position: position,
        hitTest: (result, position) =>
            box.hitTest(result, position: position),
      )) {
        return true;
      }
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    final scrolled = _scrolledPast;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      if (!_look(child, scrolled).covered) visitor(child);
    }
  }

  /// How the held child around [descendant] is drawn.
  (_Look, double)? _around(RenderObject descendant) {
    var child = descendant;
    while (child.parent != this) {
      final parent = child.parent;
      if (parent == null) return null;
      child = parent;
    }
    final box = child as RenderBox;
    final data = box.parentData! as _StackData;
    final next = data.nextSibling;
    if (next == null) return null;
    final extent = (next.parentData! as _StackData).offset.dy - data.offset.dy;
    return (_look(box, _scrolledPast), extent);
  }
}

class _Away extends SingleChildRenderObjectWidget {
  const _Away({required this.position, super.child});

  final ScrollPosition? position;

  @override
  _RenderAway createRenderObject(BuildContext context) => _RenderAway(position);

  @override
  void updateRenderObject(BuildContext context, _RenderAway renderObject) =>
      renderObject.position = position;
}

class _RenderAway extends RenderProxyBox {
  _RenderAway(this._position);

  ScrollPosition? _position;
  final _fade = LayerHandle<OpacityLayer>();

  set position(ScrollPosition? value) {
    if (identical(value, _position)) return;
    if (attached) _position?.removeListener(markNeedsPaint);
    _position = value;
    if (attached) _position?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  // It may lie in a layer the scroll does not otherwise repaint.
  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _position?.removeListener(markNeedsPaint);
    super.detach();
  }

  /// How far above its place it is drawn, and how much of it shows.
  (double, double) get _look {
    var above = parent;
    while (above != null && above is! _RenderStack) {
      above = above.parent;
    }
    final held = (above as _RenderStack?)?._around(this);
    if (held == null || held.$1.past == 0) return (0, 1);
    final (look, extent) = held;
    return (
      -look.dy / look.scale,
      (1 - look.past * 3 / extent).clamp(0.0, 1.0),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final (dy, opacity) = _look;
    final alpha = (opacity * 255).round();
    if (alpha >= 255) {
      _fade.layer = null;
      super.paint(context, offset + Offset(0, dy));
    } else if (alpha <= 0) {
      _fade.layer = null;
    } else {
      _fade.layer = context.pushOpacity(
          offset + Offset(0, dy), alpha, super.paint,
          oldLayer: _fade.layer);
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(0, _look.$1, 0, 1);

  @override
  void dispose() {
    _fade.layer = null;
    super.dispose();
  }
}
