import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import 'm3_value_bubble.dart';

/// The Material 3 Expressive slider: a thick track that parts around a tall
/// thin handle, which narrows under a finger while its value floats above.
///
/// [centred] fills from zero (or the middle of the range) instead of from
/// [min], and catches there, for an equalizer band.
class M3Slider extends StatefulWidget {
  const M3Slider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.min = 0,
    this.max = 1,
    this.centred = false,
    this.axis = Axis.horizontal,
    this.step,
    this.format,
    this.semanticLabel,
    this.icon,
    this.trackThickness = 16,
    this.held = false,
    this.quiet = false,
  }) : assert(max > min);

  final double value;

  /// Null disables the slider.
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  final double min;
  final double max;
  final bool centred;

  /// Vertical runs from [min] at the bottom and needs a bounded height, else
  /// it is 200.
  final Axis axis;

  /// One step of a key or a screen reader; a twentieth of the range if null.
  final double? step;

  /// The value in words, for the bubble and the screen reader. A percentage of
  /// the range if null.
  final String Function(double value)? format;

  final String? semanticLabel;

  /// Sits inside the low end of the track, which then has to be at least 24.
  final IconData? icon;

  final double trackThickness;

  /// Shows the pressed look with no finger, for the gallery.
  final bool held;

  /// Filled with the secondary colour, to leave the primary to something else.
  final bool quiet;

  @override
  State<M3Slider> createState() => _M3SliderState();
}

class _M3SliderState extends State<M3Slider> with TickerProviderStateMixin {
  /// Across the track: the handle and the touch target fit in it.
  static const double _across = 48;
  static const double _length = 200;

  /// The handle's middle stays this far inside the ends.
  static const double _inset = 2;

  /// A finger this close to the origin of a centred slider means the origin.
  static const double _detent = 6;

  late final M3Spring _press;
  late M3Motion _motion;
  final M3ValueBubble _bubble = M3ValueBubble();

  bool _touched = false;
  bool _focused = false;

  /// What the drag began at, for a cancel; null outside a drag.
  double? _before;

  /// The last value asked for, which the owner may not have taken yet.
  double _asked = 0;

  bool get _enabled => widget.onChanged != null;

  double get _value => widget.value.clamp(widget.min, widget.max);

  double get _origin => !widget.centred
      ? widget.min
      : widget.min < 0 && widget.max > 0
          ? 0
          : (widget.min + widget.max) / 2;

  double _fractionOf(double value) =>
      (value - widget.min) / (widget.max - widget.min);

  String _say(double value) =>
      widget.format?.call(value.clamp(widget.min, widget.max)) ??
      '${(_fractionOf(value).clamp(0.0, 1.0) * 100).round()}%';

  double get _step => widget.step ?? (widget.max - widget.min) / 20;

  @override
  void initState() {
    super.initState();
    _press = M3Spring(vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    _sync();
  }

  @override
  void didUpdateWidget(M3Slider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) {
      _before = null;
      _touched = false;
    }
    _sync();
  }

  @override
  void dispose() {
    _press.dispose();
    _bubble.dispose();
    super.dispose();
  }

  void _sync() {
    final down = _touched || _before != null || widget.held ? 1.0 : 0.0;
    if (_motion.reduced) {
      _press.jumpTo(down);
    } else if (down != _press.target) {
      _press.animateTo(down, _motion.spatialFast);
    }
  }

  void _changed(VoidCallback change) {
    setState(change);
    _sync();
  }

  double _valueAt(Offset local) {
    final size = (context.findRenderObject()! as RenderBox).size;
    final vertical = widget.axis == Axis.vertical;
    final length = vertical ? size.height : size.width;
    var u = vertical ? length - local.dy : local.dx;
    if (!vertical && Directionality.of(context) == TextDirection.rtl) {
      u = length - u;
    }
    final travel = length - _inset * 2;
    if (widget.centred &&
        (u - _inset - travel * _fractionOf(_origin)).abs() <= _detent) {
      return _origin;
    }
    final f = (u - _inset) / travel;
    if (f <= 0) return widget.min;
    if (f >= 1) return widget.max;
    return widget.min + (widget.max - widget.min) * f;
  }

  /// Asks for [to], ticking when it reaches zero or passes it.
  void _ask(double to) {
    final from = _asked;
    if (to == from) return;
    _asked = to;
    final mark = widget.centred ? _origin : 0.0;
    if (to == mark || (from - mark) * (to - mark) < 0) M3Haptics.step();
    widget.onChanged?.call(to);
  }

  /// One whole change, for a tap, a key or a screen reader.
  void _set(double to) {
    _asked = _value;
    widget.onChangeStart?.call(_value);
    _ask(to);
    widget.onChangeEnd?.call(_asked);
  }

  void _nudge(int steps) =>
      _set((_value + _step * steps).clamp(widget.min, widget.max));

  void _start(DragStartDetails details) {
    _asked = _value;
    widget.onChangeStart?.call(_value);
    _changed(() => _before = _value);
    _ask(_valueAt(details.localPosition));
  }

  void _update(DragUpdateDetails details) {
    if (_before != null) _ask(_valueAt(details.localPosition));
  }

  void _end() {
    if (_before == null) return;
    _changed(() {
      _before = null;
      _touched = false;
    });
    widget.onChangeEnd?.call(_asked);
  }

  void _cancel() {
    final before = _before;
    if (before == null) return;
    _asked = before;
    widget.onChanged?.call(before);
    _end();
  }

  void _touch(bool down) {
    if (_touched != down) _changed(() => _touched = down);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_enabled) return KeyEventResult.ignored;
    final forward = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    final key = event.logicalKey;
    final steps = widget.axis == Axis.vertical
        ? key == LogicalKeyboardKey.arrowUp
            ? 1
            : key == LogicalKeyboardKey.arrowDown
                ? -1
                : 0
        : key == LogicalKeyboardKey.arrowRight
            ? forward
            : key == LogicalKeyboardKey.arrowLeft
                ? -forward
                : 0;
    if (steps == 0) return KeyEventResult.ignored;
    _nudge(steps);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final vertical = widget.axis == Axis.vertical;
    final on = _enabled;
    final drag = on ? (DragDownDetails _) => _touch(true) : null;
    final dragCancel = on ? () => _touch(false) : null;
    final start = on ? _start : null;
    final update = on ? _update : null;
    final end = on ? (DragEndDetails _) => _end() : null;

    return Semantics(
      container: true,
      slider: true,
      enabled: on,
      label: widget.semanticLabel,
      value: _say(_value),
      increasedValue: _say(_value + _step),
      decreasedValue: _say(_value - _step),
      onIncrease: on ? () => _nudge(1) : null,
      onDecrease: on ? () => _nudge(-1) : null,
      child: Focus(
        canRequestFocus: on,
        onKeyEvent: _onKey,
        onFocusChange: (focused) => _changed(() => _focused = focused),
        // A cancel reaches the drag recogniser as an ordinary end, so it is
        // caught here first.
        child: Listener(
          onPointerCancel: (_) => _cancel(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onHorizontalDragDown: vertical ? null : drag,
            onHorizontalDragCancel: vertical ? null : dragCancel,
            onHorizontalDragStart: vertical ? null : start,
            onHorizontalDragUpdate: vertical ? null : update,
            onHorizontalDragEnd: vertical ? null : end,
            onVerticalDragDown: vertical ? drag : null,
            onVerticalDragCancel: vertical ? dragCancel : null,
            onVerticalDragStart: vertical ? start : null,
            onVerticalDragUpdate: vertical ? update : null,
            onVerticalDragEnd: vertical ? end : null,
            onTapUp:
                on ? (details) => _set(_valueAt(details.localPosition)) : null,
            child: LimitedBox(
              maxWidth: _length,
              maxHeight: _length,
              child: SizedBox(
                width: vertical ? _across : double.infinity,
                height: vertical ? double.infinity : _across,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _SliderPainter(
                      this,
                      value: _value,
                      label: _say(_value),
                      focused: _focused,
                      colors: theme.colorScheme,
                      style: theme.textTheme.labelLarge!,
                      textScaler: MediaQuery.textScalerOf(context),
                      rtl: Directionality.of(context) == TextDirection.rtl,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws along the track as `u` (from the low end) and across it as `v`, then
/// turns that to fit the axis and the reading direction.
class _SliderPainter extends CustomPainter {
  _SliderPainter(
    this.slider, {
    required this.value,
    required this.label,
    required this.focused,
    required this.colors,
    required this.style,
    required this.textScaler,
    required this.rtl,
  })  : was = slider.widget,
        super(repaint: slider._press);

  final _M3SliderState slider;
  final double value;
  final String label;

  /// The widget this painter was made for: its range, axis, icon, thickness.
  final M3Slider was;
  final bool focused;
  final ColorScheme colors;
  final TextStyle style;
  final TextScaler textScaler;
  final bool rtl;

  static const double _gap = 6;
  static const double _inside = 2;
  static const double _outside = M3Corners.small;
  static const double _handleHeight = 44;
  static const double _handleRest = 4;
  static const double _handleDown = 2;
  static const double _iconSize = 18;
  static const double _iconPad = 6;

  /// A stop dot's middle, from the end of the track.
  static const double _stopAt = M3Corners.small;

  final Paint _fill = Paint();

  /// A piece of track from [from] to [to] with its own corner at each end.
  void _track(Canvas canvas, double from, double to, double start, double end,
      Color color) {
    // Shorter than this, its corners squash it into a hairline.
    if (to - from < _inside * 2) return;
    final half = slider.widget.trackThickness / 2;
    const across = _M3SliderState._across / 2;
    canvas.drawRRect(
        RRect.fromLTRBAndCorners(
          from,
          across - half,
          to,
          across + half,
          topLeft: Radius.circular(start),
          bottomLeft: Radius.circular(start),
          topRight: Radius.circular(end),
          bottomRight: Radius.circular(end),
        ),
        _fill..color = color);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final widget = slider.widget;
    final vertical = widget.axis == Axis.vertical;
    final length = vertical ? size.height : size.width;
    const v = _M3SliderState._across / 2;
    final enabled = slider._enabled;
    final quiet = widget.quiet;
    final active = enabled
        ? (quiet ? colors.secondary : colors.primary)
        : colors.onSurface.withValues(alpha: 0.38);
    final rest = enabled
        ? colors.secondaryContainer
        : colors.onSurface.withValues(alpha: 0.12);
    final onActive = enabled
        ? (quiet ? colors.onSecondary : colors.onPrimary)
        : colors.surface;
    final onRest = enabled ? colors.onSecondaryContainer : active;

    const inset = _M3SliderState._inset;
    final travel = length - inset * 2;
    final u = inset + travel * slider._fractionOf(value);
    final press = slider._press.value;
    final width = math.max(1.0, lerpDouble(_handleRest, _handleDown, press)!);
    final before = u - width / 2 - _gap;
    final after = u + width / 2 + _gap;

    canvas.save();
    if (vertical) {
      canvas
        ..translate(0, length)
        ..rotate(-math.pi / 2);
    } else if (rtl) {
      canvas
        ..translate(length, 0)
        ..scale(-1, 1);
    }

    void stop(double at) {
      if (at > before - 2 && at < after + 2) return;
      canvas.drawCircle(Offset(at, v), 2, _fill..color = onRest);
    }

    if (widget.centred) {
      final zero = inset + travel * slider._fractionOf(slider._origin);
      // Left of the handle: rest up to the origin, then what is set.
      final low = math.min(zero, before);
      _track(canvas, 0, low, _outside, low == zero ? 0 : _inside, rest);
      _track(canvas, zero, before, 0, _inside, active);
      final high = math.max(zero, after);
      _track(canvas, after, zero, _inside, 0, active);
      _track(canvas, high, length, high == zero ? 0 : _inside, _outside, rest);
      stop(_stopAt);
      stop(length - _stopAt);
    } else {
      _track(canvas, 0, before, _outside, _inside, active);
      _track(canvas, after, length, _inside, _outside, rest);
      stop(length - _stopAt);
    }

    final height = focused ? _M3SliderState._across : _handleHeight;
    canvas
      ..drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: Offset(u, v), width: width, height: height),
              Radius.circular(width / 2)),
          _fill..color = active)
      ..restore();

    Offset place(double along) => vertical
        ? Offset(v, length - along)
        : Offset(rtl ? length - along : along, v);

    if (widget.icon case final icon?) {
      // In the filled part while it has room, else just past the handle.
      final fits = before >= _iconSize + _iconPad * 2;
      final at =
          fits ? _iconPad + _iconSize / 2 : after + _iconPad + _iconSize / 2;
      _icon(canvas, icon, place(at), fits ? onActive : onRest);
    }

    // Grows and shrinks with the press; nothing at rest.
    slider._bubble.paint(
      canvas,
      anchor: place(u) - Offset(0, (vertical ? width / 2 : height / 2) + 4),
      scale: press,
      label: label,
      width: size.width,
      colors: colors,
      style: style,
      textScaler: textScaler,
    );
  }

  void _icon(Canvas canvas, IconData icon, Offset centre, Color color) {
    final glyph = TextPainter(
      text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
              fontSize: _iconSize,
              color: color)),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas
      ..save()
      ..translate(centre.dx, centre.dy);
    if (rtl) canvas.scale(-1, 1);
    glyph.paint(canvas, Offset(-glyph.width / 2, -glyph.height / 2));
    canvas.restore();
    glyph.dispose();
  }

  @override
  bool shouldRepaint(_SliderPainter old) =>
      value != old.value ||
      label != old.label ||
      focused != old.focused ||
      colors != old.colors ||
      style != old.style ||
      textScaler != old.textScaler ||
      rtl != old.rtl ||
      was != old.was;
}
