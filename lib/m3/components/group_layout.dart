import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'group_geometry.dart';

/// Where one button of a group is being painted, about its own middle, so that
/// its state layer can follow it. Written at paint time.
class M3GroupOutline {
  RRect rrect = RRect.zero;

  /// Set at layout in a connected group too narrow for its labels.
  bool compact = false;

  /// The outline for M3Press's state layer.
  ShapeBorder get border => _OutlineBorder(this);
}

/// One button of an [M3GroupLayout]: how wide its slot is and how it is painted.
@immutable
class M3GroupSlot {
  const M3GroupSlot({
    required this.width,
    required this.minContent,
    required this.color,
    required this.press,
    required this.outline,
    this.floor = kMinInteractiveDimension,
    this.compactWidth,
    this.selectedColor,
    this.fill,
    this.shape,
    this.squareRadius,
    this.inset = 0,
    this.shift,
    this.expandedRatio,
  });

  final double width;

  /// How far a standard group may shrink the slot when the row is too narrow.
  final double floor;

  /// Its width with the icon alone, for a connected group to fall back to.
  final double? compactWidth;

  /// The narrowest a neighbour may squeeze it.
  final double minContent;

  final Color color;

  /// Mixed in by [fill].
  final Color? selectedColor;

  /// Effects spring from [color] to [selectedColor].
  final ValueListenable<double>? fill;

  /// Spatial spring of the shape: to a full pill in a connected group, or to
  /// [squareRadius] where one is given.
  final ValueListenable<double>? shape;

  /// For a standard group's button that rests round and squares up, like the
  /// play button of a transport row.
  final double? squareRadius;

  /// 0 at rest, 1 held down.
  final ValueListenable<double> press;

  /// Painted this much inside each side of the slot, for a button smaller than
  /// its touch target.
  final double inset;

  /// A painted sideways offset. Touches stay with the slot.
  final ValueListenable<double>? shift;

  /// How much of its width a press adds, where that is not the group's.
  final double? expandedRatio;

  final M3GroupOutline outline;
}

/// A row of buttons in fixed slots. A press widens one and narrows its
/// neighbours by painting only: nothing is laid out again, and a finger still
/// finds each button in its slot.
///
/// Too narrow a standard group shrinks its slots. A connected group instead
/// fills the width with equal slots, falls back to icons rather than cut a
/// label, and reports the width it cannot go under, so that it can scroll.
class M3GroupLayout extends MultiChildRenderObjectWidget {
  const M3GroupLayout({
    super.key,
    required this.slots,
    required this.height,
    required this.gap,
    required this.pressedRadius,
    this.expandedRatio = 0.15,
    this.connected = false,
    required super.children,
  });

  final List<M3GroupSlot> slots;
  final double height;
  final double gap;
  final double pressedRadius;
  final double expandedRatio;
  final bool connected;

  @override
  RenderM3Group createRenderObject(BuildContext context) =>
      RenderM3Group(this, Directionality.of(context));

  @override
  void updateRenderObject(BuildContext context, RenderM3Group renderObject) =>
      renderObject.update(this, Directionality.of(context));
}

class _SlotData extends ContainerBoxParentData<RenderBox> {
  /// How far the last paint moved this child from its slot.
  double shift = 0;
}

class RenderM3Group extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SlotData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SlotData> {
  RenderM3Group(this._config, this._direction);

  M3GroupLayout _config;
  TextDirection _direction;
  M3GroupGeometry? _geometry;
  List<double> _pressed = const [];
  List<double> _selected = const [];
  List<Listenable> _listening = const [];

  void update(M3GroupLayout config, TextDirection direction) {
    final old = _config;
    _config = config;
    final moved = direction != _direction ||
        config.height != old.height ||
        config.gap != old.gap ||
        config.pressedRadius != old.pressedRadius ||
        config.expandedRatio != old.expandedRatio ||
        config.connected != old.connected ||
        config.slots.length != old.slots.length ||
        _differ(config.slots, old.slots);
    _direction = direction;
    if (attached) _listen();
    moved ? markNeedsLayout() : markNeedsPaint();
  }

  static bool _differ(List<M3GroupSlot> a, List<M3GroupSlot> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i].width != b[i].width ||
          a[i].minContent != b[i].minContent ||
          a[i].compactWidth != b[i].compactWidth ||
          a[i].floor != b[i].floor ||
          a[i].expandedRatio != b[i].expandedRatio) {
        return true;
      }
    }
    return false;
  }

  void _listen() {
    for (final source in _listening) {
      source.removeListener(markNeedsPaint);
    }
    _listening = [
      for (final slot in _config.slots) ...[
        slot.press,
        if (slot.shape != null) slot.shape!,
        if (slot.fill != null) slot.fill!,
        if (slot.shift != null) slot.shift!,
      ],
    ];
    for (final source in _listening) {
      source.addListener(markNeedsPaint);
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
  }

  @override
  void detach() {
    for (final source in _listening) {
      source.removeListener(markNeedsPaint);
    }
    _listening = const [];
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SlotData) child.parentData = _SlotData();
  }

  double get _gaps => _config.gap * math.max(0, _config.slots.length - 1);
  double get _target => math.max(_config.height, kMinInteractiveDimension);

  List<double> get _natural => [for (final slot in _config.slots) slot.width];

  /// Null unless every button has an icon to fall back to.
  List<double>? get _compact =>
      _config.slots.every((slot) => slot.compactWidth != null)
          ? [for (final slot in _config.slots) slot.compactWidth!]
          : null;

  static double _sum(List<double> widths) => widths.fold(0, (a, b) => a + b);

  /// The narrowest width that cuts nothing off.
  double get _least =>
      _sum(_config.connected ? _compact ?? _natural : _natural) + _gaps;

  /// The slots for a row [maxWidth] wide, and whether the labels have to go.
  (List<double>, bool) _fit(double maxWidth) {
    final natural = _natural;
    final n = natural.length;
    if (n == 0) return (natural, false);
    final room = math.max(0.0, maxWidth - _gaps);
    final sum = _sum(natural);
    if (!_config.connected) {
      if (sum <= room || sum <= 0) return (natural, false);
      // Wide slots give up room first, so that small buttons stay whole.
      final floors = [
        for (final slot in _config.slots) math.min(slot.width, slot.floor),
      ];
      final least = _sum(floors);
      if (room <= least) {
        return ([for (final w in floors) w * room / least], false);
      }
      // One cap for all: only the slots wider than it give anything up.
      List<double> capped(double cap) => [
            for (var i = 0; i < n; i++)
              math.max(floors[i], math.min(natural[i], cap)),
          ];
      var low = 0.0, high = natural.reduce(math.max);
      for (var i = 0; i < 40; i++) {
        final cap = (low + high) / 2;
        _sum(capped(cap)) > room ? high = cap : low = cap;
      }
      return (capped(low), false);
    }
    if (!room.isFinite) return (natural, false);
    List<double> spread(List<double> widths) {
      if (widths.reduce(math.max) * n <= room) return List.filled(n, room / n);
      final extra = math.max(0.0, room - _sum(widths)) / n;
      return [for (final w in widths) w + extra];
    }

    if (sum <= room) return (spread(natural), false);
    final compact = _compact;
    if (compact == null) return (natural, false);
    return (spread(compact), true);
  }

  @override
  double computeMinIntrinsicWidth(double height) => _least;

  @override
  double computeMaxIntrinsicWidth(double height) => _least;

  @override
  double computeMinIntrinsicHeight(double width) => _target;

  @override
  double computeMaxIntrinsicHeight(double width) => _target;

  Size _sizeFor(List<double> widths, BoxConstraints constraints) =>
      constraints.constrain(Size(_sum(widths) + _gaps, _target));

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _sizeFor(_fit(constraints.maxWidth).$1, constraints);

  @override
  void performLayout() {
    final slots = _config.slots;
    assert(slots.length == childCount);
    final (widths, compact) = _fit(constraints.maxWidth);
    final geometry = _geometry = M3GroupGeometry(
      slotWidths: widths,
      minContentWidths: [
        for (final (i, slot) in slots.indexed)
          // With icons alone there are no labels to keep clear of.
          math.min(
              widths[i],
              compact
                  ? math.min(slot.minContent, kMinInteractiveDimension)
                  : slot.minContent),
      ],
      gap: _config.gap,
      height: _config.height,
      restRadii: List.filled(slots.length, _config.height / 2),
      pressedRadius: _config.pressedRadius,
      expandedRatio: _config.expandedRatio,
      ratios: [for (final slot in slots) slot.expandedRatio],
      connected: _config.connected,
      rtl: _direction == TextDirection.rtl,
    );
    _pressed = List.filled(slots.length, 0);
    _selected = List.filled(slots.length, 0);
    size = _sizeFor(widths, constraints);
    final origin = (size.width - geometry.totalWidth) / 2;
    final rest = geometry.update(pressed: _pressed, selected: _selected);
    var child = firstChild;
    for (var i = 0; child != null; i++) {
      slots[i].outline.compact = compact;
      child.layout(BoxConstraints.tightFor(width: widths[i], height: _target));
      final data = child.parentData! as _SlotData;
      data.offset = Offset(origin + rest[i].left, (size.height - _target) / 2);
      child = data.nextSibling;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final geometry = _geometry!;
    final slots = _config.slots;
    for (var i = 0; i < slots.length; i++) {
      _pressed[i] = slots[i].press.value;
      // A squaring button is shaped here, not by the geometry's pill.
      _selected[i] =
          slots[i].squareRadius == null ? slots[i].shape?.value ?? 0 : 0;
    }
    final items = geometry.update(pressed: _pressed, selected: _selected);
    final origin = (size.width - geometry.totalWidth) / 2;
    final top = (size.height - _config.height) / 2;
    var child = firstChild;
    for (var i = 0; child != null; i++) {
      final slot = slots[i];
      final item = items[i];
      final data = child.parentData! as _SlotData;
      final width = item.width - 2 * slot.inset;
      final moved = slot.shift?.value ?? 0;
      var rrect = RRect.fromLTRBAndCorners(
        0,
        0,
        width,
        _config.height,
        topLeft: Radius.circular(item.topLeft),
        topRight: Radius.circular(item.topRight),
        bottomLeft: Radius.circular(item.bottomLeft),
        bottomRight: Radius.circular(item.bottomRight),
      );
      if (slot.squareRadius case final square?) {
        final full = math.min(width, _config.height) / 2;
        final rest = full + (math.min(square, full) - full) * slot.shape!.value;
        final radius = (rest + (_config.pressedRadius - rest) * _pressed[i])
            .clamp(0.0, full);
        rrect = RRect.fromRectAndRadius(
          rrect.outerRect,
          Radius.circular(radius),
        );
      }
      slot.outline.rrect = rrect.shift(
        Offset(-width / 2, -_config.height / 2),
      );
      final fill = slot.fill?.value.clamp(0.0, 1.0) ?? 0;
      final color = fill == 0
          ? slot.color
          : Color.lerp(slot.color, slot.selectedColor, fill)!;
      // An empty place has nothing to draw.
      if (color.a > 0) {
        context.canvas.drawRRect(
          rrect.shift(
              offset + Offset(origin + item.left + slot.inset + moved, top)),
          Paint()..color = color,
        );
      }
      data.shift =
          origin + item.centerX - (data.offset.dx + child.size.width / 2);
      context.paintChild(
          child, offset + data.offset.translate(data.shift + moved, 0));
      child = data.nextSibling;
    }
  }

  /// Where the child is seen, for semantics and finders. Touches go by slot.
  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final data = child.parentData! as _SlotData;
    // Read now, not at the last paint: a faded out group is not painted.
    var i = 0;
    for (var at = firstChild; at != child; at = childAfter(at!)) {
      i++;
    }
    transform.translateByDouble(
      data.offset.dx + data.shift + (_config.slots[i].shift?.value ?? 0),
      data.offset.dy,
      0,
      1,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

class _OutlineBorder extends ShapeBorder {
  const _OutlineBorder(this.outline);

  final M3GroupOutline outline;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(outline.rrect.shift(rect.center));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}
