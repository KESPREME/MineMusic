import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';

/// [pressed] goes from 0 at rest to 1 held down, and runs a little past both
/// ends on the way. Use it to paint and transform (scale, shape), never to lay
/// out: it changes every frame.
typedef M3PressBuilder = Widget Function(
    BuildContext context, double pressed, Set<WidgetState> states);

/// How far down one [M3Press] is, for a parent that moves with it, such as a
/// button group giving the pressed child more room. The parent creates and
/// disposes it.
class M3PressController extends ChangeNotifier
    implements ValueListenable<double> {
  /// Set by a group that squeezes its neighbours: the press then moves on the
  /// squeeze springs, and a quick tap still goes all the way in.
  bool squeeze = false;

  M3Spring? _source;

  @override
  double get value => _source?.value ?? 0;

  void _attach(M3Spring source) =>
      _source = source..addListener(notifyListeners);

  void _detach(M3Spring source) {
    source.removeListener(notifyListeners);
    if (identical(_source, source)) _source = null;
  }
}

/// The press every control of this theme shares: a spring that dips on touch,
/// a state layer for press, hover and focus, haptics, keys and semantics.
///
/// Disabled when both [onTap] and [onLongPress] are null. It is at least
/// 48 by 48; a smaller child sits in the middle.
class M3Press extends StatefulWidget {
  const M3Press({
    super.key,
    this.onTap,
    this.onLongPress,
    required this.builder,
    this.controller,
    this.semanticLabel,
    this.toggled,
    this.selected,
    this.haptic = M3Haptic.tap,
    this.stateLayerColor,
    this.stateLayerShape,
    this.focusNode,
    this.autofocus = false,
  });

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final M3PressBuilder builder;
  final M3PressController? controller;

  /// Replaces whatever the child says of itself. Required for a child with no
  /// text, such as an icon.
  final String? semanticLabel;

  /// For an on/off control.
  final bool? toggled;

  /// For one choice of several.
  final bool? selected;

  /// What a tap feels like; null for silence, long press included.
  final M3Haptic? haptic;

  /// The colour that sits on the child's surface. Defaults to `onSurface`.
  final Color? stateLayerColor;

  /// The outline of the state layer, so that it can follow a shape that morphs
  /// with the press. A pill by default.
  final ShapeBorder Function(double pressed)? stateLayerShape;

  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<M3Press> createState() => _M3PressState();
}

class _M3PressState extends State<M3Press> with TickerProviderStateMixin {
  /// A tap shorter than the spring stays down until it has dipped this far, or
  /// it would be invisible.
  static const double _minTravel = 0.75;
  static const double _squeezeTravel = 0.98;

  bool get _squeezes =>
      (widget.controller?.squeeze ?? false) && !_motion.reduced;
  double get _enough => _squeezes ? _squeezeTravel : _minTravel;
  M3SpatialSpring get _in =>
      _squeezes ? M3Motion.squeezeIn : _motion.spatialFast;
  M3SpatialSpring get _out =>
      _squeezes ? M3Motion.squeezeOut : _motion.spatialFast;

  static const double _hoverOpacity = 0.08;
  static const double _focusOpacity = 0.10;
  static const double _pressOpacity = 0.10;

  /// The pointer a press already has, so that a press around it stays still.
  /// Events reach the innermost first.
  static int? _claimed;

  late final M3Spring _press;
  late final M3Spring _layer;
  late M3Motion _motion;

  int? _pointer;
  Offset _downAt = Offset.zero;
  bool _held = false;
  bool _liftWhenDeep = false;
  bool _hovered = false;
  bool _focused = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  Set<WidgetState> get _states => {
        if (!_enabled) WidgetState.disabled,
        if (_held) WidgetState.pressed,
        if (_hovered && _enabled) WidgetState.hovered,
        if (_focused && _enabled) WidgetState.focused,
        if ((widget.selected ?? false) || (widget.toggled ?? false))
          WidgetState.selected,
      };

  @override
  void initState() {
    super.initState();
    _press = M3Spring(vsync: this)..addListener(_onPress);
    _layer = M3Spring(vsync: this);
    widget.controller?._attach(_press);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
  }

  @override
  void didUpdateWidget(M3Press oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      oldWidget.controller?._detach(_press);
      widget.controller?._attach(_press);
    }
    if (!_enabled && _held) {
      _pointer = null;
      _held = _liftWhenDeep = false;
      _press.animateTo(0, _out);
    }
    _fadeLayer();
  }

  @override
  void dispose() {
    widget.controller?._detach(_press);
    _press.dispose();
    _layer.dispose();
    super.dispose();
  }

  void _fadeLayer() {
    final opacity = !_enabled
        ? 0.0
        : _held
            ? _pressOpacity
            : _focused
                ? _focusOpacity
                : _hovered
                    ? _hoverOpacity
                    : 0.0;
    _layer.animateTo(opacity, _motion.effectsFast);
  }

  void _changed(VoidCallback change) {
    setState(change);
    _fadeLayer();
  }

  void _dip() {
    _liftWhenDeep = false;
    _changed(() => _held = true);
    _press.animateTo(1, _in);
  }

  /// Lets go once the dip has been seen.
  void _release() {
    if (!_held) return;
    if (_press.value < _enough) {
      _liftWhenDeep = true;
    } else {
      _lift();
    }
  }

  /// Lets go now.
  void _lift() {
    if (!_held) return;
    _liftWhenDeep = false;
    _changed(() => _held = false);
    _press.animateTo(0, _out);
  }

  void _onPress() {
    if (_liftWhenDeep && _press.value >= _enough) _lift();
  }

  // Raw pointers, not onTapDown: inside a scroll view that waits 100 ms before
  // it says anything.
  void _onPointerDown(PointerDownEvent event) {
    if (!_enabled || _pointer != null) return;
    if (event.buttons != kPrimaryButton || _claimed == event.pointer) return;
    _claimed = _pointer = event.pointer;
    _downAt = event.position;
    _dip();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final slop =
        MediaQuery.maybeGestureSettingsOf(context)?.touchSlop ?? kTouchSlop;
    if ((event.position - _downAt).distance > slop) {
      // It is a scroll or a drag now.
      _pointer = null;
      _lift();
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _release();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _lift();
  }

  void _tap() {
    if (widget.haptic case final haptic?) M3Haptics.feel(haptic);
    widget.onTap?.call();
  }

  void _longPress() {
    if (widget.haptic != null) M3Haptics.commit();
    widget.onLongPress?.call();
  }

  /// A tap with no finger: keyboard or screen reader.
  void _activate() {
    if (widget.onTap == null) return;
    _dip();
    _release();
    _tap();
  }

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    return Semantics(
      container: true,
      button: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      toggled: widget.toggled,
      selected: widget.selected,
      onTap: onTap == null ? null : _activate,
      onLongPress: widget.onLongPress == null ? null : _longPress,
      child: FocusableActionDetector(
        enabled: _enabled,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        mouseCursor:
            _enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (value) => _changed(() => _focused = value),
        actions: {
          ActivateIntent:
              CallbackAction<ActivateIntent>(onInvoke: (_) => _activate()),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
              onInvoke: (_) => _activate()),
        },
        // Not onShowHoverHighlight: that stays silent for a mouse on Android
        // until a key has been pressed.
        child: MouseRegion(
          onEnter: (_) => _changed(() => _hovered = true),
          onExit: (_) => _changed(() => _hovered = false),
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: _onPointerUp,
            onPointerCancel: _onPointerCancel,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: onTap == null ? null : _tap,
              onLongPress: widget.onLongPress == null ? null : _longPress,
              child: _MinTarget(
                child: CustomPaint(
                  foregroundPainter: _StateLayer(
                    opacity: _layer,
                    pressed: _press,
                    color: widget.stateLayerColor ??
                        Theme.of(context).colorScheme.onSurface,
                    shape: widget.stateLayerShape,
                    textDirection: Directionality.of(context),
                  ),
                  child: ExcludeSemantics(
                    excluding: widget.semanticLabel != null,
                    child: AnimatedBuilder(
                      animation: _press,
                      builder: (context, _) =>
                          widget.builder(context, _press.value, _states),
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

class _StateLayer extends CustomPainter {
  _StateLayer({
    required this.opacity,
    required this.pressed,
    required this.color,
    required this.shape,
    required this.textDirection,
  }) : super(repaint: Listenable.merge([opacity, pressed]));

  final ValueListenable<double> opacity;
  final ValueListenable<double> pressed;
  final Color color;
  final ShapeBorder Function(double)? shape;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity.value <= 0) return;
    final border = shape?.call(pressed.value) ?? const StadiumBorder();
    canvas.drawPath(
      border.getOuterPath(Offset.zero & size, textDirection: textDirection),
      Paint()..color = color.withValues(alpha: color.a * opacity.value),
    );
  }

  @override
  bool shouldRepaint(_StateLayer old) =>
      color != old.color ||
      shape != old.shape ||
      textDirection != old.textDirection;
}

/// Grows to 48 by 48 around a smaller child, passing constraints through so a
/// stretched child stays stretched.
class _MinTarget extends SingleChildRenderObjectWidget {
  const _MinTarget({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMinTarget();
}

class _RenderMinTarget extends RenderShiftedBox {
  _RenderMinTarget() : super(null);

  static const double _min = kMinInteractiveDimension;

  Size _sizeFor(Size child, BoxConstraints constraints) =>
      constraints.constrain(
          Size(math.max(child.width, _min), math.max(child.height, _min)));

  @override
  double computeMinIntrinsicWidth(double height) =>
      math.max(super.computeMinIntrinsicWidth(height), _min);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      math.max(super.computeMaxIntrinsicWidth(height), _min);

  @override
  double computeMinIntrinsicHeight(double width) =>
      math.max(super.computeMinIntrinsicHeight(width), _min);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      math.max(super.computeMaxIntrinsicHeight(width), _min);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _sizeFor(child?.getDryLayout(constraints) ?? Size.zero, constraints);

  @override
  void performLayout() {
    final box = child;
    if (box == null) {
      size = _sizeFor(Size.zero, constraints);
      return;
    }
    box.layout(constraints, parentUsesSize: true);
    size = _sizeFor(box.size, constraints);
    (box.parentData! as BoxParentData).offset =
        Alignment.center.alongOffset(size - box.size as Offset);
  }
}
