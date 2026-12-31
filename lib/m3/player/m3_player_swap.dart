import 'package:flutter/widgets.dart';

import '../components/m3_spring_value.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_motion.dart';

/// Exchanges [child] when [identity] changes: the new one comes in from [from]
/// while the old one leaves the other way. Moves on a spatial spring, fades on
/// an effects spring, and at rest holds the one child and ticks nothing.
class M3Swap extends StatefulWidget {
  const M3Swap({
    super.key,
    required this.identity,
    this.from = Offset.zero,
    this.animate = true,
    this.inTurn = false,
    required this.child,
  });

  final Object identity;

  /// Where the new child starts, away from its place.
  final Offset from;

  /// False changes at once, for a change that has its own picture.
  final bool animate;

  /// The old child has left before the new one shows, for words that lie on
  /// each other.
  final bool inTurn;

  final Widget child;

  @override
  State<M3Swap> createState() => _M3SwapState();
}

class _M3SwapState extends State<M3Swap> with TickerProviderStateMixin {
  late final M3Spring _move = M3Spring(vsync: this, value: 1)
    ..addListener(_settle);
  late final M3Spring _fade = M3Spring(vsync: this, value: 1)
    ..addListener(_settle);

  Widget? _old;
  Object? _oldIdentity;

  /// Where the old child stood when it was told to leave, and where to.
  Offset _oldAt = Offset.zero;
  Offset _oldTo = Offset.zero;
  Offset _from = Offset.zero;

  @override
  void didUpdateWidget(M3Swap old) {
    super.didUpdateWidget(old);
    if (widget.identity == old.identity) return;
    if (!widget.animate) {
      _old = null;
      _move.jumpTo(1);
      _fade.jumpTo(1);
      return;
    }
    final motion = M3Motion.of(context);
    var seen = 0.0;
    if (widget.inTurn && _old != null) {
      final back = widget.identity == _oldIdentity;
      // What was on its way in has not shown yet: the old one goes on leaving.
      if (!back && _fade.value < .5) {
        _from = widget.from;
        return;
      }
      // Where the one that stays in sight keeps its strength.
      seen = (1 - _fade.value).clamp(0.0, 1.0);
      if (back) {
        _old = null;
        _move.jumpTo(seen);
        _fade.jumpTo(seen);
        _move.drive(1, motion.spatialDefault, motion);
        _fade.drive(1, motion.effectsDefault, motion);
        return;
      }
    }
    // A second change midway: the one on its way in leaves from where it is.
    _oldAt = _from * (1 - _move.value);
    _old = old.child;
    _oldIdentity = old.identity;
    _from = widget.from;
    _oldTo = -widget.from;
    _move.jumpTo(0);
    _move.drive(1, motion.spatialDefault, motion);
    _fade.jumpTo(seen);
    _fade.drive(1, motion.effectsDefault, motion);
  }

  /// How much of the old and of the new child shows.
  double get _leaving =>
      widget.inTurn ? 1 - 2 * _fade.value : 1 - _fade.value;
  double get _coming =>
      widget.inTurn ? 2 * _fade.value - 1 : _fade.value;

  void _settle() {
    // Jumps made while building need no rebuild of their own.
    if (_old == null || _move.isAnimating || _fade.isAnimating) return;
    if (_move.value != 1 || _fade.value != 1) return;
    setState(() => _old = null);
  }

  @override
  void dispose() {
    _move.dispose();
    _fade.dispose();
    super.dispose();
  }

  Widget _place(Object identity, Offset Function() offset,
          double Function() opacity, Widget child) =>
      KeyedSubtree(
        key: ValueKey(identity),
        child: AnimatedBuilder(
          animation: Listenable.merge([_move, _fade]),
          child: child,
          builder: (context, child) => Transform.translate(
            offset: offset(),
            child:
                Opacity(opacity: opacity().clamp(0.0, 1.0), child: child),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final old = _old;
    return Stack(
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        if (old != null && _oldIdentity != widget.identity)
          IgnorePointer(
            key: ValueKey(_oldIdentity),
            child: ExcludeSemantics(
              child: _place(
                _oldIdentity!,
                () => Offset.lerp(_oldAt, _oldTo, _move.value)!,
                () => _leaving,
                old,
              ),
            ),
          ),
        IgnorePointer(
          key: ValueKey(widget.identity),
          ignoring: false,
          child: ExcludeSemantics(
            excluding: false,
            child: _place(
              widget.identity,
              () => _from * (1 - _move.value),
              () => _coming,
              widget.child,
            ),
          ),
        ),
      ],
    );
  }
}
