import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import 'group_layout.dart';
import 'm3_play_pause.dart';
import 'm3_press.dart';
import 'm3_spring_value.dart';
import 'm3_tone.dart';

/// One button of an [M3ButtonGroup].
class M3GroupButton {
  const M3GroupButton({
    this.icon,
    this.label,
    this.semanticLabel,
    required this.onPressed,
    this.tone = M3Tone.secondaryContainer,
    this.width,
    this.selected,
    this.inset = 0,
    this.shift,
  })  : assert(icon != null || label != null),
        assert(label != null || semanticLabel != null),
        _face = null,
        _square = null,
        _child = null,
        _squareRadius = null,
        _haptic = M3Haptic.tap;

  /// An empty place of [width]: nothing to see or touch. It keeps the buttons
  /// around it where they are while one is away.
  const M3GroupButton.space(double this.width)
      : icon = null,
        label = null,
        semanticLabel = null,
        onPressed = null,
        tone = M3Tone.surface,
        selected = null,
        inset = 0,
        shift = null,
        _face = null,
        _child = null,
        _square = null,
        _squareRadius = null,
        _haptic = M3Haptic.tap;

  bool get _isSpace =>
      icon == null && label == null && _face == null && _child == null;

  /// A face of its own that also squares up, for the transport row.
  const M3GroupButton._morphing({
    required Widget face,
    required String this.semanticLabel,
    required this.onPressed,
    required this.tone,
    required this.width,
    required ValueListenable<double> square,
    required double squareRadius,
    required M3Haptic haptic,
  })  : icon = null,
        label = null,
        selected = null,
        inset = 0,
        shift = null,
        _child = null,
        _face = face,
        _square = square,
        _squareRadius = squareRadius,
        _haptic = haptic;

  /// A button that presses and announces itself. The group paints its
  /// container and hands it what it needs to move with.
  const M3GroupButton.custom({
    required Widget Function(M3PressController, M3GroupOutline) builder,
    required this.onPressed,
    required this.tone,
    required this.width,
    required ValueListenable<double> square,
    required double squareRadius,
    this.shift,
  })  : icon = null,
        label = null,
        semanticLabel = null,
        selected = null,
        inset = 0,
        _face = null,
        _child = builder,
        _square = square,
        _squareRadius = squareRadius,
        _haptic = M3Haptic.tap;

  final IconData? icon;
  final String? label;

  /// Required without a [label].
  final String? semanticLabel;

  /// Null to disable.
  final VoidCallback? onPressed;

  final M3Tone tone;

  /// Of its slot. By default as wide as it is tall, or as its label needs.
  final double? width;

  /// Set to make it a switch: filled with the primary pair and squared up
  /// while true. [tone] is its look while false.
  final bool? selected;

  /// Painted this much inside each side of its slot.
  final double inset;

  /// A painted sideways offset.
  final ValueListenable<double>? shift;

  final Widget? _face;
  final Widget Function(M3PressController, M3GroupOutline)? _child;
  final ValueListenable<double>? _square;
  final double? _squareRadius;
  final M3Haptic _haptic;
}

/// The standard button group: the button under the finger grows by 15 percent
/// and its neighbours give up the room, then everything springs back.
class M3ButtonGroup extends StatefulWidget {
  const M3ButtonGroup({
    super.key,
    required this.buttons,
    this.height = 56,
    this.gap = M3Corners.small,
    this.spread,
    this.iconSize,
  });

  final List<M3GroupButton> buttons;
  final double height;
  final double gap;

  /// The width to spread evenly over, in place of [gap].
  final double? spread;

  /// By default it follows the [height].
  final double? iconSize;

  @override
  State<M3ButtonGroup> createState() => _M3ButtonGroupState();
}

/// The play button is twice as wide as its neighbours: the same share of its
/// width would take twice as much from them.
const double _bigButtonRatio = 0.10;

class _M3ButtonGroupState extends State<M3ButtonGroup>
    with TickerProviderStateMixin {
  final List<M3PressController> _presses = [];
  final List<M3GroupOutline> _outlines = [];

  /// Shape and colour of the switches, by place.
  final Map<int, (M3Spring, M3Spring)> _switches = {};

  (M3Spring, M3Spring) _switch(int i, bool on) {
    final motion = M3Motion.of(context);
    final to = on ? 1.0 : 0.0;
    final springs = _switches[i] ??= (
      M3Spring(vsync: this, value: to),
      M3Spring(vsync: this, value: to),
    );
    springs.$1.drive(to, motion.spatialFast, motion);
    springs.$2.drive(to, motion.effectsDefault, motion);
    return springs;
  }

  @override
  void dispose() {
    for (final press in _presses) {
      press.dispose();
    }
    for (final (shape, fill) in _switches.values) {
      shape.dispose();
      fill.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    while (_presses.length < widget.buttons.length) {
      _presses.add(M3PressController());
      _outlines.add(M3GroupOutline());
    }
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final height = widget.height;
    final iconSize = widget.iconSize ??
        (height >= 96 ? 32.0 : (height >= 56 ? 24.0 : 20.0));
    final style = height >= 56 ? text.titleMedium : text.labelLarge;
    // Widths hold still for someone who asked for no movement.
    final squeeze = !M3Motion.of(context).reduced;

    final slots = <M3GroupSlot>[];
    final children = <Widget>[];
    for (final (i, button) in widget.buttons.indexed) {
      final enabled = button.onPressed != null;
      final content =
          enabled ? button.tone.content(scheme) : m3DisabledContent(scheme);
      final label = button.label;
      var natural = button.icon == null ? 0.0 : iconSize;
      if (label != null) {
        natural += m3MeasureText(context, label, style).width +
            (button.icon == null ? 0 : M3Corners.small);
      }
      // A label needs room from the round ends.
      final side = label == null ? M3Corners.small : M3Corners.large;
      final width =
          button.width ?? (natural + 48).clamp(height, double.infinity);
      final toggle = button.selected == null
          ? null
          : _switch(i, button.selected!);
      final selectedContent = enabled ? scheme.onPrimary : content;
      _presses[i].squeeze = true;
      // What a neighbour's press may leave of it: no less than a touch target,
      // unless it is smaller already or painted inside one.
      final least = natural + 2 * side;
      slots.add(
        M3GroupSlot(
          width: width,
          minContent: button.inset > 0
              ? least
              : math.max(least, math.min(width, kMinInteractiveDimension)),
          inset: button.inset,
          shift: button.shift,
          expandedRatio: squeeze && button._child != null
              ? _bigButtonRatio
              : null,
          floor: label == null
              ? kMinInteractiveDimension
              : iconSize + M3Corners.small + 2 * side,
          color: button._isSpace
              ? Colors.transparent
              : enabled
                  ? button.tone.container(scheme)
                  : m3DisabledContainer(scheme),
          press: _presses[i],
          outline: _outlines[i],
          shape: toggle?.$1 ?? button._square,
          squareRadius:
              toggle != null ? M3Corners.medium : button._squareRadius,
          fill: toggle?.$2,
          selectedColor:
              enabled ? scheme.primary : m3DisabledContainer(scheme),
        ),
      );

      final outline = _outlines[i];
      if (button._isSpace) {
        children.add(const SizedBox.shrink());
        continue;
      }
      if (button._child case final child?) {
        children.add(child(_presses[i], outline));
        continue;
      }

      final iconWidget = button.icon == null
          ? null
          : toggle == null
              ? Icon(button.icon, size: iconSize, color: content)
              : AnimatedBuilder(
                  animation: toggle.$2,
                  builder: (context, _) => Icon(
                    button.icon,
                    size: iconSize,
                    color: Color.lerp(content, selectedContent,
                        toggle.$2.value.clamp(0.0, 1.0)),
                  ),
                );

      final face = Center(
        child: button._face ??
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: label == null ? M3Corners.extraSmall : side,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (iconWidget != null) iconWidget,
                  if (button.icon != null && label != null)
                    const SizedBox(width: M3Corners.small),
                  if (label != null)
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style?.copyWith(color: content),
                      ),
                    ),
                ],
              ),
            ),
      );
      children.add(
        M3Press(
          controller: _presses[i],
          onTap: button.onPressed,
          semanticLabel: button.semanticLabel,
          toggled: button.selected,
          haptic: button.selected == null
              ? button._haptic
              : (button.selected! ? M3Haptic.toggleOff : M3Haptic.toggleOn),
          stateLayerColor:
              (button.selected ?? false) ? selectedContent : content,
          stateLayerShape: (_) => outline.border,
          builder: (context, pressed, states) => face,
        ),
      );
    }

    var gap = widget.gap;
    if (widget.spread case final width?) {
      final used = slots.fold(0.0, (sum, slot) => sum + slot.width);
      gap = math.max(0, (width - used) / (slots.length + 1));
    }

    return RepaintBoundary(
      child: M3GroupLayout(
        slots: slots,
        height: height,
        gap: gap,
        pressedRadius: height >= 96
            ? M3Corners.large
            : (height >= 56 ? M3Corners.medium : M3Corners.small),
        expandedRatio: squeeze ? 0.15 : 0,
        children: children,
      ),
    );
  }
}

/// Previous, play or pause, next. The wide middle one contrasts, and squares up
/// while playing. The order does not mirror in right to left: media controls
/// follow the timeline, not the text.
class M3TransportGroup extends StatefulWidget {
  const M3TransportGroup({
    super.key,
    required this.playing,
    this.loading = false,
    required this.onPrevious,
    required this.onPlayPause,
    required this.onNext,
    this.height = 96,
    this.sideTone = M3Tone.secondaryContainer,
    this.playTone = M3Tone.primary,
  });

  final bool playing;

  /// The raw state of the player; the button itself waits before showing it.
  final bool loading;

  final VoidCallback? onPrevious;
  final VoidCallback? onPlayPause;
  final VoidCallback? onNext;
  final double height;
  final M3Tone sideTone;
  final M3Tone playTone;

  @override
  State<M3TransportGroup> createState() => _M3TransportGroupState();
}

class _M3TransportGroupState extends State<M3TransportGroup>
    with SingleTickerProviderStateMixin {
  late final M3Spring _play = M3Spring(
    vsync: this,
    value: widget.playing ? 1 : 0,
  );

  void _drive() {
    final motion = M3Motion.of(context);
    _play.drive(widget.playing ? 1 : 0, motion.spatialFast, motion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _drive();
  }

  @override
  void didUpdateWidget(M3TransportGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    _drive();
  }

  @override
  void dispose() {
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = widget.height;
    final content = widget.onPlayPause == null
        ? m3DisabledContent(scheme)
        : widget.playTone.content(scheme);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: M3LoadingDelay(
        loading: widget.loading,
        builder: (context, waiting) => M3ButtonGroup(
          height: height,
          buttons: [
            M3GroupButton(
              icon: Icons.skip_previous_rounded,
              semanticLabel: 'Previous',
              onPressed: widget.onPrevious,
              tone: widget.sideTone,
              width: height * 5 / 6,
            ),
            M3GroupButton._morphing(
              face: M3PlayFace(
                playing: widget.playing,
                waiting: waiting,
                color: content,
                size: height,
              ),
              semanticLabel:
                  waiting ? 'Loading' : (widget.playing ? 'Pause' : 'Play'),
              onPressed: widget.onPlayPause,
              tone: widget.playTone,
              width: height * 17 / 12,
              square: _play,
              squareRadius: height * 28 / 96,
              haptic: widget.playing ? M3Haptic.toggleOff : M3Haptic.toggleOn,
            ),
            M3GroupButton(
              icon: Icons.skip_next_rounded,
              semanticLabel: 'Next',
              onPressed: widget.onNext,
              tone: widget.sideTone,
              width: height * 5 / 6,
            ),
          ],
        ),
      ),
    );
  }
}
