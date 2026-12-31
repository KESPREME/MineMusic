import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import 'group_layout.dart';
import 'm3_press.dart';
import 'm3_spring_value.dart';
import 'm3_tone.dart';

/// One choice of an [M3ConnectedGroup].
class M3Segment<T> {
  const M3Segment({
    required this.value,
    this.icon,
    this.label,
    this.semanticLabel,
  })  : assert(icon != null || label != null),
        assert(label != null || semanticLabel != null);

  final T value;
  final IconData? icon;
  final String? label;

  /// Replaces the label for a screen reader. Required without one.
  final String? semanticLabel;
}

/// The connected button group: segments 2 dp apart, the chosen ones grown into
/// full pills.
///
/// A label is never cut: a group too narrow for its labels shows icons only,
/// and one that cannot (some segment has no icon) scrolls. It takes the width
/// it is given, so it needs a bounded one.
class M3ConnectedGroup<T> extends StatefulWidget {
  const M3ConnectedGroup({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.multiSelect = false,
    this.height = 40,
    this.tone = M3Tone.secondaryContainer,
    this.selectedTone = M3Tone.primary,
    this.squeeze = false,
  });

  final List<M3Segment<T>> segments;
  final Set<T> selected;

  /// Given the new set. Null to disable. With one choice only, a tap on the
  /// chosen segment says nothing.
  final ValueChanged<Set<T>>? onChanged;

  final bool multiSelect;
  final double height;
  final M3Tone tone;
  final M3Tone selectedTone;

  /// The pressed segment widens and its neighbours give way.
  final bool squeeze;

  @override
  State<M3ConnectedGroup<T>> createState() => _M3ConnectedGroupState<T>();
}

/// What one segment keeps between builds.
class _Segment {
  _Segment(TickerProvider vsync, double selected)
      : shape = M3Spring(vsync: vsync, value: selected),
        fill = M3Spring(vsync: vsync, value: selected);

  final M3PressController press = M3PressController();
  final M3GroupOutline outline = M3GroupOutline();
  final M3Spring shape;
  final M3Spring fill;

  void dispose() {
    press.dispose();
    shape.dispose();
    fill.dispose();
  }
}

class _M3ConnectedGroupState<T> extends State<M3ConnectedGroup<T>>
    with TickerProviderStateMixin {
  final List<_Segment> _parts = [];
  late M3Motion _motion;

  double _target(int i) =>
      widget.selected.contains(widget.segments[i].value) ? 1 : 0;

  void _sync() {
    while (_parts.length < widget.segments.length) {
      _parts.add(_Segment(this, _target(_parts.length)));
    }
    for (var i = 0; i < widget.segments.length; i++) {
      final part = _parts[i];
      part.shape.drive(_target(i), _motion.spatialFast, _motion);
      part.fill.drive(_target(i), _motion.effectsDefault, _motion);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    _sync();
  }

  @override
  void didUpdateWidget(M3ConnectedGroup<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    for (final part in _parts) {
      part.dispose();
    }
    super.dispose();
  }

  void _tap(T value) {
    final onChanged = widget.onChanged;
    if (onChanged == null) return;
    final chosen = widget.selected.contains(value);
    if (widget.multiSelect) {
      onChanged(
        chosen
            ? widget.selected.difference({value})
            : {...widget.selected, value},
      );
    } else if (!chosen) {
      onChanged({value});
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelLarge;
    final enabled = widget.onChanged != null;
    const iconSize = 20.0;
    const pad = M3Corners.medium;

    var height = widget.height;
    final squeeze = widget.squeeze && !M3Motion.of(context).reduced;
    final slots = <M3GroupSlot>[];
    final children = <Widget>[];
    for (final (i, segment) in widget.segments.indexed) {
      final part = _parts[i];
      final chosen = widget.selected.contains(segment.value);
      final icon = segment.icon;
      final label = segment.label;
      var natural = 2 * pad + (icon == null ? 0 : iconSize);
      if (label != null) {
        final measured = m3MeasureText(context, label, style);
        height = math.max(height, measured.height + pad);
        // A pixel of slack against rounding.
        natural += measured.width.ceilToDouble() +
            1 +
            (icon == null ? 0 : M3Corners.small);
      }
      natural = math.max(natural, kMinInteractiveDimension);
      final compact = icon == null
          ? null
          : math.max(2 * pad + iconSize, kMinInteractiveDimension);
      part.press.squeeze = widget.squeeze;
      slots.add(
        M3GroupSlot(
          width: natural,
          compactWidth: compact,
          // A squeeze may take some of the padding, never the label.
          minContent: squeeze
              ? math.max(kMinInteractiveDimension,
                  natural - 2 * (pad - M3Corners.small))
              : natural,
          color: enabled
              ? widget.tone.container(scheme)
              : m3DisabledContainer(scheme),
          selectedColor: enabled
              ? widget.selectedTone.container(scheme)
              : m3DisabledContainer(scheme),
          press: part.press,
          shape: part.shape,
          fill: part.fill,
          outline: part.outline,
        ),
      );

      final from = widget.tone.content(scheme);
      final to = widget.selectedTone.content(scheme);
      // Over at once in the middle: a blend would pass through the colour the
      // container has right then, and nobody could read it.
      Color content() => enabled
          ? (part.fill.value < .5 ? from : to)
          : m3DisabledContent(scheme);
      final face = AnimatedBuilder(
        animation: part.fill,
        builder: (context, _) {
          final color = content();
          return _Face(
            outline: part.outline,
            direction: Directionality.of(context),
            hasIcon: icon != null,
            children: [
              if (icon != null) Icon(icon, size: iconSize, color: color),
              if (label != null)
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: style?.copyWith(color: color),
                ),
            ],
          );
        },
      );
      children.add(
        M3Press(
          controller: part.press,
          onTap: enabled ? () => _tap(segment.value) : null,
          selected: chosen,
          semanticLabel: segment.semanticLabel ?? label,
          haptic: widget.multiSelect
              ? (chosen ? M3Haptic.toggleOff : M3Haptic.toggleOn)
              : M3Haptic.tap,
          stateLayerColor: chosen ? to : from,
          stateLayerShape: (_) => part.outline.border,
          builder: (context, pressed, states) => face,
        ),
      );
    }

    // Fills the width it has, or scrolls when even icons do not fit in it.
    return SizedBox(
      height: math.max(height, kMinInteractiveDimension),
      child: ClipRRect(
        // The group keeps its round ends where it scrolls off.
        clipper: _Ends(height),
        child: CustomScrollView(
          // Clipped above.
          clipBehavior: Clip.none,
          scrollDirection: Axis.horizontal,
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: RepaintBoundary(
                child: M3GroupLayout(
                  slots: slots,
                  height: height,
                  gap: 2,
                  pressedRadius: M3Corners.extraSmall,
                  expandedRatio: squeeze ? 0.15 : 0,
                  connected: true,
                  children: children,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The outline of a whole group [height] tall in a taller touch target.
class _Ends extends CustomClipper<RRect> {
  const _Ends(this.height);

  final double height;

  @override
  RRect getClip(Size size) => RRect.fromRectAndRadius(
        Rect.fromCenter(
            center: size.center(Offset.zero),
            width: size.width,
            height: height),
        Radius.circular(height / 2),
      );

  @override
  bool shouldReclip(_Ends old) => height != old.height;
}

/// Icon then label in the middle, or the icon alone when the group says there
/// is no room. Read at paint time, so the group decides while it lays out.
class _Face extends MultiChildRenderObjectWidget {
  const _Face({
    required this.outline,
    required this.direction,
    required this.hasIcon,
    required super.children,
  });

  final M3GroupOutline outline;
  final TextDirection direction;
  final bool hasIcon;

  @override
  _RenderFace createRenderObject(BuildContext context) =>
      _RenderFace(outline, direction, hasIcon);

  @override
  void updateRenderObject(BuildContext context, _RenderFace renderObject) {
    renderObject
      ..outline = outline
      ..hasIcon = hasIcon;
    if (renderObject.direction != direction) {
      renderObject
        ..direction = direction
        ..markNeedsLayout();
    }
  }
}

class _FaceData extends ContainerBoxParentData<RenderBox> {}

class _RenderFace extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FaceData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FaceData> {
  _RenderFace(this.outline, this.direction, this.hasIcon);

  M3GroupOutline outline;
  TextDirection direction;
  bool hasIcon;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FaceData) child.parentData = _FaceData();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final parts = getChildrenAsList();
    var width = M3Corners.small * (parts.length - 1);
    for (final part in parts) {
      part.layout(constraints.loosen(), parentUsesSize: true);
      width += part.size.width;
    }
    var x = (size.width - width) / 2;
    for (final part in parts) {
      final left =
          direction == TextDirection.ltr ? x : size.width - x - part.size.width;
      (part.parentData! as _FaceData).offset = Offset(
        left,
        (size.height - part.size.height) / 2,
      );
      x += part.size.width + M3Corners.small;
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (outline.compact && hasIcon) {
      final icon = firstChild!;
      context.paintChild(
        icon,
        offset + Alignment.center.alongOffset(size - icon.size as Offset),
      );
    } else {
      defaultPaint(context, offset);
    }
  }
}
