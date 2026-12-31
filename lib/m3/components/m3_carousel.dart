import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';
import 'm3_press.dart';

enum M3CarouselLayout {
  /// One large item and a peek of the next.
  hero,

  /// A large, a medium and a small item.
  multiBrowse,

  /// Items of one width that run off the edge.
  uncontained,
}

const double _gap = 8;
const double _small = 56;

/// From the edges of an item to its label.
const double kM3CarouselLabelInset = 12;

/// How much wider than its largest mask an image is: the room it moves in.
const double _overscan = 0.08;

/// A Material 3 carousel: items are masked to the keylines and the image moves
/// against the scroll inside its mask.
///
/// Images are laid out once, at the largest size; scrolling only moves and
/// clips them. So this is not Flutter's `CarouselView`, which lays every item
/// out again at a new width on every frame.
class M3Carousel extends StatefulWidget {
  const M3Carousel({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.semanticLabel,
    this.labelBuilder,
    this.onTap,
    this.onLongPress,
    this.layout = M3CarouselLayout.multiBrowse,
    this.height = 220,
    this.itemExtent = 186,
    this.controller,
  });

  final int itemCount;

  /// The image of an item. It is given a box wider than the item shows.
  final IndexedWidgetBuilder itemBuilder;

  final String Function(int index) semanticLabel;

  /// Drawn at the bottom start of the item and faded out as it narrows. Screen
  /// readers hear [semanticLabel] instead.
  final IndexedWidgetBuilder? labelBuilder;

  final ValueChanged<int>? onTap;
  final ValueChanged<int>? onLongPress;
  final M3CarouselLayout layout;
  final double height;

  /// Item width of [M3CarouselLayout.uncontained].
  final double itemExtent;

  final ScrollController? controller;

  @override
  State<M3Carousel> createState() => M3CarouselState();
}

class M3CarouselState extends State<M3Carousel> {
  ScrollController? _own;
  ScrollController get _controller =>
      widget.controller ?? (_own ??= ScrollController());

  _Keylines _keys(double viewport) => _Keylines(
      widget.layout, viewport, widget.itemCount, widget.itemExtent);

  SpringDescription _spring() => M3Motion.of(context).spatialDefault;

  /// Brings item [index] to the large slot on the theme's spring.
  void animateToItem(int index) {
    final position = _controller.position as ScrollPositionWithSingleContext;
    final target = (index * _keys(position.viewportDimension).step).clamp(0.0, position.maxScrollExtent);
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      position.jumpTo(target);
    } else if (target != position.pixels) {
      position.beginActivity(BallisticScrollActivity(
        position,
        ScrollSpringSimulation(
            motion.spatialDefault, position.pixels, target, 0,
            tolerance: position.physics.toleranceFor(position)),
        position.context.vsync,
        true,
      ));
    }
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  Widget _item(BuildContext context, int i) {
    final image = RepaintBoundary(child: widget.itemBuilder(context, i));
    final label = widget.semanticLabel(i);
    final onTap = widget.onTap;
    final body = onTap == null
        ? Semantics(
            container: true,
            image: true,
            label: label,
            child: ExcludeSemantics(child: image),
          )
        : M3Press(
            onTap: () => onTap(i),
            onLongPress: widget.onLongPress == null
                ? null
                : () => widget.onLongPress!(i),
            semanticLabel: label,
            stateLayerShape: (_) => const RoundedRectangleBorder(),
            builder: (context, pressed, states) => image,
          );
    return _Mask(children: [
      IndexedSemantics(index: i, child: body),
      if (widget.labelBuilder case final builder?)
        ExcludeSemantics(child: builder(context, i)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final motion = M3Motion.of(context);
    return SizedBox(
      height: widget.height,
      child: CustomScrollView(
        scrollDirection: Axis.horizontal,
        // Items that run off do so at the edge of the screen, not of the
        // page's margin.
        clipBehavior: widget.layout == M3CarouselLayout.uncontained
            ? Clip.none
            : Clip.hardEdge,
        controller: _controller,
        physics: _SnapPhysics(keys: _keys, snap: _spring),
        semanticChildCount: widget.itemCount,
        slivers: [
          _SliverCarousel(
            layout: widget.layout,
            itemExtent: widget.itemExtent,
            count: widget.itemCount,
            parallax: !motion.reduced,
            delegate: SliverChildBuilderDelegate(
              _item,
              childCount: widget.itemCount,
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: false,
              addSemanticIndexes: false,
            ),
          ),
        ],
      ),
    );
  }
}

/// Where each item is for a scroll offset, in one viewport width.
///
/// Positions are measured from the leading edge, so right to left needs no
/// case of its own.
class _Keylines {
  _Keylines(M3CarouselLayout layout, this.viewport, this.count, double extent)
      : hero = layout == M3CarouselLayout.hero,
        arrangements = _arrange(layout, viewport, count),
        _extent = math.max(1.0, math.min(extent, viewport));

  final double viewport;
  final int count;
  final bool hero;
  final double _extent;

  /// The widths on screen, in order, with the large slot first and then moved
  /// one place further along for each. Empty for uncontained.
  final List<List<double>> arrangements;

  static List<List<double>> _arrange(
      M3CarouselLayout layout, double viewport, int count) {
    if (layout == M3CarouselLayout.uncontained) return const [];
    double fit(double width) => math.max(1.0, width);
    if (count < 2) {
      return [
        [fit(viewport)]
      ];
    }
    if (layout == M3CarouselLayout.hero) {
      final large = fit(viewport - _small - _gap);
      return [
        [large, _small],
        [_small, large],
      ];
    }
    final three = count > 2;
    final rest = viewport - (three ? _small + 2 * _gap : _gap);
    final large = fit(rest * 0.65), medium = fit(rest * 0.35);
    return three
        ? [
            [large, medium, _small],
            [medium, large, _small],
            [_small, medium, large],
          ]
        : [
            [large, medium],
            [medium, large],
          ];
  }

  /// The widest an item gets.
  late final double large =
      arrangements.isEmpty ? _extent : arrangements.first.first;

  /// Scroll distance from one item to the next.
  late final double step = large + _gap;

  late final double maxScroll = math.max(
      0.0,
      arrangements.isEmpty
          ? count * step - _gap - viewport
          : (count - 1) * step);

  /// The items worth building: those on screen and one more each side.
  (int, int) range(double pixels) {
    final double first, last;
    if (arrangements.isEmpty) {
      first = pixels / step - 1;
      last = (pixels + viewport) / step;
    } else {
      final lead = _lead(pixels / step);
      first = lead - 1;
      last = lead + arrangements.first.length;
    }
    return (
      first.floor().clamp(0, count - 1),
      last.ceil().clamp(0, count - 1),
    );
  }

  /// How far into the list the first slot is. It stops short at the end, where
  /// the large slot moves along instead of leaving empty room.
  double _lead(double p) {
    final slots = arrangements.first.length;
    return p - (p - (count - slots)).clamp(0.0, slots - 1.0);
  }

  (double, double) slot(int index, double pixels) {
    if (arrangements.isEmpty) return (index * step - pixels, large);
    final p = pixels / step;
    final lead = _lead(p);
    final along = (p - lead).clamp(0.0, arrangements.length - 1.0);
    final from = along.floor();
    final to = math.min(from + 1, arrangements.length - 1);
    final place = index - lead;
    final before = place.floor();

    (double, double) within(List<double> widths) => _lerp(
        _at(widths, before), _at(widths, before + 1), place - before);
    return _lerp(within(arrangements[from]), within(arrangements[to]),
        along - from);
  }

  /// Left edge and width of slot [k]. Just outside the viewport on either side
  /// an item has no width.
  (double, double) _at(List<double> widths, int k) {
    if (k < 0) return (-_gap, 0);
    if (k >= widths.length) return (viewport + _gap, 0);
    var left = 0.0;
    for (var i = 0; i < k; i++) {
      left += widths[i] + _gap;
    }
    return (left, widths[k]);
  }

  static (double, double) _lerp((double, double) a, (double, double) b,
          double t) =>
      (a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t);
}

/// Lands a fling on an item, on the theme's spring and at the finger's speed.
///
/// Asks for everything when it needs it: a [Scrollable] keeps the first physics
/// of a type it is given.
class _SnapPhysics extends ScrollPhysics {
  const _SnapPhysics({required this.keys, required this.snap, super.parent});

  final _Keylines Function(double viewport) keys;
  final SpringDescription Function() snap;

  @override
  _SnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _SnapPhysics(keys: keys, snap: snap, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
      ScrollMetrics position, double velocity) {
    final pixels = position.pixels;
    if ((velocity <= 0 && pixels <= position.minScrollExtent) ||
        (velocity >= 0 && pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final lines = keys(position.viewportDimension);
    final tolerance = toleranceFor(position);
    final here = pixels / lines.step;
    final flung = velocity.abs() > tolerance.velocity;
    var item = flung
        ? (FrictionSimulation(0.135, pixels, velocity).finalX / lines.step)
            .round()
        : here.round();
    if (flung) {
      // At least the next one that way; the hero never more.
      final next = velocity > 0 ? here.floor() + 1 : here.ceil() - 1;
      item = lines.hero
          ? next
          : velocity > 0
              ? math.max(item, next)
              : math.min(item, next);
    }
    final target = (item * lines.step)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((target - pixels).abs() < tolerance.distance) return null;
    return ScrollSpringSimulation(snap(), pixels, target, velocity,
        tolerance: tolerance);
  }

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    final old = oldPosition.viewportDimension;
    final now = newPosition.viewportDimension;
    if (old == now || old <= 0) {
      return super.adjustPositionForNewDimensions(
        oldPosition: oldPosition,
        newPosition: newPosition,
        isScrolling: isScrolling,
        velocity: velocity,
      );
    }
    final item = oldPosition.pixels / keys(old).step;
    return (item * keys(now).step)
        .clamp(newPosition.minScrollExtent, newPosition.maxScrollExtent);
  }
}

class _SliverCarousel extends SliverMultiBoxAdaptorWidget {
  const _SliverCarousel({
    required super.delegate,
    required this.layout,
    required this.itemExtent,
    required this.count,
    required this.parallax,
  });

  final M3CarouselLayout layout;
  final double itemExtent;
  final int count;
  final bool parallax;

  @override
  _RenderSliverCarousel createRenderObject(BuildContext context) =>
      _RenderSliverCarousel(
        childManager: context as SliverMultiBoxAdaptorElement,
        layout: layout,
        itemExtent: itemExtent,
        count: count,
        parallax: parallax,
      );

  @override
  void updateRenderObject(
          BuildContext context, _RenderSliverCarousel renderObject) =>
      renderObject
        ..layout_ = layout
        ..itemExtent = itemExtent
        ..count = count
        ..parallax = parallax
        ..markNeedsLayout();
}

class _RenderSliverCarousel extends RenderSliverMultiBoxAdaptor {
  _RenderSliverCarousel({
    required super.childManager,
    required M3CarouselLayout layout,
    required this.itemExtent,
    required this.count,
    required this.parallax,
  }) : layout_ = layout;

  M3CarouselLayout layout_;
  double itemExtent;
  int count;
  bool parallax;

  bool get _rtl => constraints.axisDirection == AxisDirection.left;

  @override
  void performLayout() {
    childManager.didStartLayout();
    childManager.setDidUnderflow(false);
    final viewport = constraints.viewportMainAxisExtent;
    final keys = _Keylines(layout_, viewport, count, itemExtent);
    final pixels = constraints.scrollOffset;
    if (count == 0 || !_fill(keys, pixels)) {
      geometry = SliverGeometry.zero;
      childManager.didFinishLayout();
      return;
    }

    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as SliverMultiBoxAdaptorParentData;
      final (start, width) = keys.slot(data.index!, pixels);
      data.layoutOffset = pixels + start;
      final x = _rtl ? viewport - start - width : start;
      final off = ((x + width / 2) - viewport / 2) / viewport;
      (child as _RenderMask).place(
        start: start,
        width: width,
        shift: parallax ? -off * 2 * _overscan * keys.large : 0,
        labelOpacity: ((width / keys.large - 0.6) / 0.4).clamp(0.0, 1.0),
        rtl: _rtl,
      );
    }

    final extent = keys.maxScroll + viewport;
    final painted = calculatePaintOffset(constraints, from: 0, to: extent);
    geometry = SliverGeometry(
      scrollExtent: extent,
      paintExtent: painted,
      maxPaintExtent: extent,
      hasVisualOverflow: true,
    );
    childManager.didFinishLayout();
  }

  /// Builds and lays out the children of the current range. False if there are
  /// none.
  bool _fill(_Keylines keys, double pixels) {
    final (first, last) = keys.range(pixels);
    // Every child gets the same box whatever its mask, so scrolling lays
    // nothing out.
    final box = BoxConstraints.tightFor(
        width: keys.large, height: constraints.crossAxisExtent);

    if (firstChild != null) {
      final leading = calculateLeadingGarbage(firstIndex: first);
      final trailing = calculateTrailingGarbage(lastIndex: last);
      collectGarbage(leading, trailing);
    }
    if (firstChild == null && !addInitialChild(index: first)) return false;
    while (indexOf(firstChild!) > first) {
      if (insertAndLayoutLeadingChild(box, parentUsesSize: true) == null) {
        break;
      }
    }
    var child = firstChild!..layout(box, parentUsesSize: true);
    while (indexOf(child) < last) {
      var next = childAfter(child);
      if (next == null || indexOf(next) != indexOf(child) + 1) {
        next = insertAndLayoutChild(box, after: child, parentUsesSize: true);
        if (next == null) break;
      } else {
        next.layout(box, parentUsesSize: true);
      }
      child = next;
    }
    return true;
  }

  double _x(RenderBox child) {
    final mask = child as _RenderMask;
    return _rtl
        ? constraints.viewportMainAxisExtent - mask.start - mask.width
        : mask.start;
  }

  @override
  double childMainAxisPosition(RenderBox child) => (child as _RenderMask).start;

  /// Where scrolling brings it to the front, which is what focus and screen
  /// readers reveal. Not where it is drawn.
  @override
  double childScrollOffset(RenderObject child) =>
      indexOf(child as RenderBox) *
      _Keylines(layout_, constraints.viewportMainAxisExtent, count, itemExtent)
          .step;

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(_x(child), 0, 0, 1);

  @override
  void paint(PaintingContext context, Offset offset) {
    for (var child = firstChild; child != null; child = childAfter(child)) {
      context.paintChild(child, offset + Offset(_x(child), 0));
    }
  }

  @override
  bool hitTestChildren(SliverHitTestResult result,
      {required double mainAxisPosition, required double crossAxisPosition}) {
    final at = Offset(
        _rtl
            ? constraints.viewportMainAxisExtent - mainAxisPosition
            : mainAxisPosition,
        crossAxisPosition);
    final boxes = BoxHitTestResult.wrap(result);
    for (var child = lastChild; child != null; child = childBefore(child)) {
      final box = child;
      if (boxes.addWithPaintOffset(
        offset: Offset(_x(box), 0),
        position: at,
        hitTest: (result, position) =>
            box.hitTest(result, position: position),
      )) {
        return true;
      }
    }
    return false;
  }
}

/// One item: the image, and the label if there is one.
class _Mask extends MultiChildRenderObjectWidget {
  const _Mask({required super.children});

  @override
  _RenderMask createRenderObject(BuildContext context) => _RenderMask();
}

class _MaskData extends ContainerBoxParentData<RenderBox> {}

/// A box of the full size that shows only [width] of itself, with the corners
/// of the carousel. The sliver moves it and sets the width.
class _RenderMask extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _MaskData> {
  /// From the leading edge of the viewport.
  double start = 0;
  double width = 0;
  double labelOpacity = 0;
  double _shift = 0;
  bool _rtl = false;

  final _clip = LayerHandle<ClipRRectLayer>();
  final _fade = LayerHandle<OpacityLayer>();

  void place({
    required double start,
    required double width,
    required double shift,
    required double labelOpacity,
    required bool rtl,
  }) {
    if (start == this.start &&
        width == this.width &&
        shift == _shift &&
        labelOpacity == this.labelOpacity &&
        rtl == _rtl) {
      return;
    }
    this.start = start;
    this.width = width;
    _shift = shift;
    this.labelOpacity = labelOpacity;
    _rtl = rtl;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  RenderBox get _image => firstChild!;
  RenderBox? get _label => childCount > 1 ? lastChild : null;

  Rect get _window => Rect.fromLTWH(0, 0, width, size.height);

  RRect get _outline => RRect.fromRectAndRadius(
      _window,
      Radius.circular(math.min(M3Corners.extraLarge, width / 2)));

  Offset get _imageAt {
    final spare = (_image.size.width - width) / 2;
    return Offset(-spare + _shift.clamp(-spare, spare), 0);
  }

  Offset get _labelAt {
    final box = _label!.size;
    return Offset(_rtl ? width - kM3CarouselLabelInset - box.width : kM3CarouselLabelInset,
        size.height - kM3CarouselLabelInset - box.height);
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _MaskData) child.parentData = _MaskData();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    _image.layout(
        BoxConstraints.tightFor(
            width: size.width * (1 + 2 * _overscan), height: size.height),
        parentUsesSize: true);
    _label?.layout(
        BoxConstraints(
            maxWidth: math.max(0, size.width - 2 * kM3CarouselLabelInset),
            maxHeight: size.height),
        parentUsesSize: true);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (width <= 0.5) {
      _clip.layer = null;
      return;
    }
    _clip.layer = context.pushClipRRect(
      needsCompositing,
      offset,
      _window,
      _outline,
      (context, offset) {
        context.paintChild(_image, offset + _imageAt);
        final label = _label;
        if (label == null || labelOpacity <= 0) {
          _fade.layer = null;
        } else if (labelOpacity >= 1) {
          _fade.layer = null;
          context.paintChild(label, offset + _labelAt);
        } else {
          // Only the label is behind this layer, never the image.
          _fade.layer = context.pushOpacity(offset + _labelAt,
              (labelOpacity * 255).round(), (context, offset) {
            context.paintChild(label, offset);
          }, oldLayer: _fade.layer);
        }
      },
      clipBehavior: Clip.antiAlias,
      oldLayer: _clip.layer,
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_outline.contains(position)) return false;
    final hit = result.addWithPaintOffset(
      offset: _imageAt,
      position: position,
      hitTest: (result, position) =>
          _image.hitTest(result, position: position),
    );
    if (hit) result.add(BoxHitTestEntry(this, position));
    return hit;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final at = child == _image ? _imageAt : _labelAt;
    transform.translateByDouble(at.dx, at.dy, 0, 1);
  }

  @override
  Rect describeApproximatePaintClip(RenderObject child) => _window;

  @override
  Rect describeSemanticsClip(RenderObject? child) => _window;

  @override
  void dispose() {
    _clip.layer = null;
    _fade.layer = null;
    super.dispose();
  }
}
