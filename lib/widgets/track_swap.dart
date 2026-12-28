// lib/widgets/track_swap.dart
//
// The title and artist changing hands, and the other things that change with
// them (the scrubber's times, the favourite star).
//
// A line of text cannot be half of one song and half of the next, and two lines
// drawn over each other cannot be read, so the exchange is in order: the old one
// lifts a few pixels and is gone, THEN the new one settles in from a few pixels
// below. Only one of the two is ever in the tree, so nothing is laid out for
// both and a longer or shorter line changes its width while nothing shows.
// Leaving is quicker than arriving and the arrival is a deceleration, with no
// overshoot - this is information, not a flourish. The artist line trails the
// title by a fraction of the entrance, so the eye reads them in order.
//
// With reduced motion the words simply change.

import 'package:flutter/material.dart';

import '../design/tokens/motion.dart';

/// Shows [child]; when [identity] changes, the child shown leaves upward and
/// only then does the new one arrive from below. With the same identity a new
/// child simply replaces the old (a time ticking, a button toggled).
class ExchangeSwap extends StatefulWidget {
  const ExchangeSwap({
    super.key,
    required this.identity,
    required this.child,
    this.lag = 0.0,
    this.animate = true,
    this.when,
  });

  /// What the child belongs to (the track id). A change is the exchange.
  final Object? identity;
  final Widget child;

  /// How far into the entrance this one waits before it starts, 0..0.6.
  final double lag;

  /// False makes a change immediate, and ends an exchange under way.
  final bool animate;

  /// Says whether a change from [identity] `old` to `now` is worth an exchange.
  final bool Function(Object? old, Object? now)? when;

  static const Duration leave = Motion.fast;
  static const Duration enter = Motion.emphasized;

  /// How far the old one lifts and the new one rises, px.
  static const double leaveRise = 6.0;
  static const double enterRise = 8.0;

  @override
  State<ExchangeSwap> createState() => _ExchangeSwapState();
}

class _ExchangeSwapState extends State<ExchangeSwap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, value: 1.0)..addStatusListener(_onStatus);
  late final Animation<double> _opacity =
      _controller.drive(Animatable<double>.fromCallback(_opacityAt));

  /// The one on its way out, held as it was.
  Widget? _leaving;
  Object? _leavingIdentity;

  int get _leaveUs => ExchangeSwap.leave.inMicroseconds;
  int get _lagUs =>
      (ExchangeSwap.enter.inMicroseconds * widget.lag.clamp(0.0, 0.6)).round();
  int get _totalUs => _leaveUs + _lagUs + ExchangeSwap.enter.inMicroseconds;

  /// The share of the clock the leaving takes, and where the arriving starts.
  double get _left => _leaveUs / _totalUs;
  double get _arrives => (_leaveUs + _lagUs) / _totalUs;

  bool get _showLeaving => _leaving != null && _controller.value < _left;

  double _opacityAt(double v) {
    if (v >= 1.0) return 1.0;
    if (_leaving != null && v < _left) return 1.0 - Motion.exit.transform(v / _left);
    if (v < _arrives) return 0.0;
    return Motion.enter.transform((v - _arrives) / (1.0 - _arrives));
  }

  double _riseAt(double v) {
    if (v >= 1.0) return 0.0;
    if (_leaving != null && v < _left) {
      return -ExchangeSwap.leaveRise * Motion.exit.transform(v / _left);
    }
    if (v < _arrives) return ExchangeSwap.enterRise;
    return ExchangeSwap.enterRise *
        (1.0 - Motion.enter.transform((v - _arrives) / (1.0 - _arrives)));
  }

  @override
  void didUpdateWidget(ExchangeSwap old) {
    super.didUpdateWidget(old);
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final changed = old.identity != widget.identity;
    if (reduce ||
        !widget.animate ||
        (changed && !(widget.when?.call(old.identity, widget.identity) ?? true))) {
      _settle();
      return;
    }
    if (!changed) return;
    // Another change while the old one is still leaving: it finishes leaving,
    // and the newest is what arrives.
    if (_showLeaving && _controller.isAnimating) return;
    // A change while one is still arriving: that one leaves from as much of
    // itself as had shown.
    final shown = _opacity.value;
    _leaving = old.child;
    _leavingIdentity = old.identity;
    _controller.duration = Duration(microseconds: _totalUs);
    // Motion.exit is t^3, so its own inverse finds the point of the same alpha.
    _controller.forward(from: shown >= 1.0 ? 0.0 : _left * _cubeRoot(1.0 - shown));
  }

  static double _cubeRoot(double v) {
    var lo = 0.0, hi = 1.0;
    for (var i = 0; i < 20; i++) {
      final mid = (lo + hi) / 2;
      if (Motion.exit.transform(mid) < v) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  void _settle() {
    _leaving = null;
    if (_controller.value != 1.0) _controller.value = 1.0;
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _leaving = null;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: FadeTransition(
        opacity: _opacity,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final leaving = _showLeaving;
            return Transform.translate(
              offset: Offset(0, _riseAt(_controller.value)),
              child: KeyedSubtree(
                key: ValueKey<Object?>(leaving ? _leavingIdentity : widget.identity),
                child: leaving ? _leaving! : widget.child,
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A cover changing hands with the title: at a change of [identity] the new one
/// dissolves in ON TOP of the old over the title's window. The old stays
/// underneath afterwards too, so a cover still loading never leaves a hole (a
/// cover fills its square). With [animate] false, or reduced motion, the child
/// is simply replaced, as it always was. The caller clips.
class CoverDissolve extends StatefulWidget {
  const CoverDissolve({
    super.key,
    required this.identity,
    required this.child,
    this.animate = true,
  });

  final Object? identity;
  final Widget child;
  final bool animate;

  static final Duration window = ExchangeSwap.leave + ExchangeSwap.enter;

  @override
  State<CoverDissolve> createState() => _CoverDissolveState();
}

class _CoverDissolveState extends State<CoverDissolve>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
      vsync: this, duration: CoverDissolve.window, value: 1.0);
  late final CurvedAnimation _eased =
      CurvedAnimation(parent: _controller, curve: Motion.drain);

  Widget? _below;

  /// Keys the layers, so the one that was on top keeps its loaded picture when
  /// it becomes the one underneath.
  int _layer = 0;

  @override
  void didUpdateWidget(CoverDissolve old) {
    super.didUpdateWidget(old);
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduce || !widget.animate) {
      _below = null;
      _controller.value = 1.0;
    } else if (old.identity != widget.identity) {
      _below = old.child;
      _layer++;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _eased.dispose();
    _controller.dispose();
    super.dispose();
  }

  Widget _at(int layer, Animation<double> opacity, Widget child) => KeyedSubtree(
        key: ValueKey<int>(layer),
        child: FadeTransition(opacity: opacity, child: child),
      );

  @override
  Widget build(BuildContext context) {
    final below = _below;
    return RepaintBoundary(
      child: Stack(
        children: <Widget>[
          if (below != null) _at(_layer - 1, kAlwaysCompleteAnimation, below),
          _at(_layer, below == null ? kAlwaysCompleteAnimation : _eased, widget.child),
        ],
      ),
    );
  }
}

/// The exchange for a line of the song's title or artist.
class TrackTextSwap extends StatelessWidget {
  const TrackTextSwap({
    super.key,
    required this.identity,
    required this.child,
    this.lag = 0.0,
  });

  /// What the text belongs to (the track id). A change is the swap.
  final Object identity;
  final Widget child;

  /// How far into the entrance this line waits before it starts, 0..0.6.
  final double lag;

  static const Duration enter = ExchangeSwap.enter;
  static const Duration leave = ExchangeSwap.leave;

  @override
  Widget build(BuildContext context) =>
      ExchangeSwap(identity: identity, lag: lag, child: child);
}
