import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import 'm3_press.dart';

/// A switch with an icon in its thumb. Tap or drag; disabled when [onChanged]
/// is null. The thumb travels on a spatial spring and the colours on an effects
/// one.
class M3Switch extends StatefulWidget {
  const M3Switch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.semanticLabel,
    this.onIcon = Icons.check_rounded,
    this.offIcon = Icons.close_rounded,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String semanticLabel;
  final IconData onIcon;
  final IconData offIcon;

  static const double width = 52;
  static const double height = 32;

  @override
  State<M3Switch> createState() => _M3SwitchState();
}

class _M3SwitchState extends State<M3Switch> with TickerProviderStateMixin {
  /// How far the thumb's centre goes.
  static const double _travel = M3Switch.width - M3Switch.height;
  static const double _fling = 300;

  late final M3Spring _place =
      M3Spring(vsync: this, value: widget.value ? 1 : 0);
  late final M3Spring _tint =
      M3Spring(vsync: this, value: widget.value ? 1 : 0);
  late M3Motion _motion;
  bool _dragging = false;

  double get _target => widget.value ? 1 : 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
  }

  @override
  void didUpdateWidget(M3Switch old) {
    super.didUpdateWidget(old);
    if (widget.value == old.value) return;
    _tint.animateTo(_target, _motion.effectsDefault);
    if (!_dragging) _go();
  }

  void _go([double? velocity]) {
    if (_motion.reduced) {
      _place.jumpTo(_target);
    } else {
      _place.animateTo(_target, _motion.spatialDefault, velocity: velocity);
    }
  }

  @override
  void dispose() {
    _place.dispose();
    _tint.dispose();
    super.dispose();
  }

  int get _sign => Directionality.of(context) == TextDirection.rtl ? -1 : 1;

  void _dragUpdate(DragUpdateDetails details) {
    _dragging = true;
    _place.jumpTo(
        (_place.value + details.delta.dx * _sign / _travel).clamp(0.0, 1.0));
  }

  void _dragEnd(DragEndDetails details) {
    _dragging = false;
    final velocity = details.velocity.pixelsPerSecond.dx * _sign;
    final on = velocity.abs() > _fling ? velocity > 0 : _place.value > .5;
    if (on != widget.value) {
      M3Haptics.toggle(on);
      widget.onChanged!(on);
    }
    // To whatever the caller now says; [didUpdateWidget] retargets if it
    // agrees.
    _go(velocity / _travel);
  }

  void _dragCancel() {
    _dragging = false;
    _go();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = widget.onChanged != null;
    final switched = M3Press(
      onTap: enabled ? () => widget.onChanged!(!widget.value) : null,
      semanticLabel: widget.semanticLabel,
      toggled: widget.value,
      haptic: widget.value ? M3Haptic.toggleOff : M3Haptic.toggleOn,
      stateLayerColor: scheme.primary,
      builder: (context, pressed, states) => AnimatedBuilder(
        animation: Listenable.merge([_place, _tint]),
        builder: (context, _) => _draw(scheme, enabled, pressed),
      ),
    );
    return GestureDetector(
      excludeFromSemantics: true,
      onHorizontalDragUpdate: enabled ? _dragUpdate : null,
      onHorizontalDragEnd: enabled ? _dragEnd : null,
      onHorizontalDragCancel: enabled ? _dragCancel : null,
      child: switched,
    );
  }

  Widget _draw(ColorScheme scheme, bool enabled, double pressed) {
    final t = _tint.value.clamp(0.0, 1.0);
    final place = _place.value;
    Color faded(Color c, double alpha) =>
        enabled ? c : c.withValues(alpha: alpha);

    final off = enabled ? scheme.surfaceContainerHighest : scheme.surface;
    final track = Color.lerp(
        off, faded(enabled ? scheme.primary : scheme.onSurface, .12), t)!;
    final edge = Color.lerp(
        faded(enabled ? scheme.outline : scheme.onSurface, .12),
        // Goes with the outline; a clear track must not show it twice.
        enabled ? track : track.withValues(alpha: 0),
        t)!;
    final thumb = Color.lerp(
        faded(enabled ? scheme.outline : scheme.onSurface, .38),
        enabled ? scheme.onPrimary : scheme.surface,
        t)!;
    final onInk = enabled
        ? scheme.onPrimaryContainer
        : scheme.onSurface.withValues(alpha: .38);
    final offInk = scheme.surfaceContainerHighest;

    // 24 across at rest, 28 under the finger.
    final size = 24 + 4 * pressed;
    final centre = M3Switch.height / 2 + _travel * place;
    return SizedBox(
      width: M3Switch.width,
      height: M3Switch.height,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: track,
          shape: StadiumBorder(side: BorderSide(color: edge, width: 2)),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          textDirection: Directionality.of(context),
          children: [
            PositionedDirectional(
              start: 0,
              top: 0,
              width: M3Switch.height,
              height: M3Switch.height,
              child: Transform.translate(
                offset: Offset((centre - M3Switch.height / 2) * _sign, 0),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Transform.scale(
                      scale: size / M3Switch.height,
                      child: DecoratedBox(
                        key: const ValueKey('thumb'),
                        decoration:
                            BoxDecoration(color: thumb, shape: BoxShape.circle),
                        child: const SizedBox.expand(),
                      ),
                    ),
                    Icon(widget.offIcon,
                        size: 16,
                        color: offInk.withValues(alpha: offInk.a * (1 - t))),
                    Icon(widget.onIcon,
                        size: 16, color: onInk.withValues(alpha: onInk.a * t)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
