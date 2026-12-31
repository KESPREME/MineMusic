// Swiping the mini player down puts it away; pulling it up still opens the
// player, and swiping sideways is left to the bar itself. Shared by both
// themes, which bring their own spring and their own snack bar.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../providers/mini_player_visibility.dart';

class MiniPlayerSwipe extends StatefulWidget {
  const MiniPlayerSwipe({
    super.key,
    required this.spring,
    required this.reduced,
    required this.onPull,
    required this.onPullEnd,
    this.onPullCancel,
    required this.onDismissed,
    this.off,
    this.sunk,
    required this.child,
  });

  /// Told how far down the bar is, for what stands behind it.
  final ValueNotifier<double>? sunk;

  /// True while the bar is something a swipe should not move.
  final ValueListenable<bool>? off;

  /// The share of its height past which a release puts it away.
  static const double commitShare = 0.4;

  /// Or a flick at least this fast, in logical pixels a second.
  static const double flick = 700;

  /// Brings it back to its place when the finger lets go too soon.
  final SpringDescription spring;

  /// No travel back to watch.
  final bool reduced;

  /// A drag that began upward: it is the player's, start to end.
  final ValueChanged<double> onPull;
  final ValueChanged<double> onPullEnd;

  /// The system took that finger away: nothing was released. Without it the
  /// drag ends as one released at rest.
  final VoidCallback? onPullCancel;

  /// Said just before the bar is put away, while its context is still good.
  final VoidCallback onDismissed;

  final Widget child;

  @override
  State<MiniPlayerSwipe> createState() => _MiniPlayerSwipeState();
}

class _MiniPlayerSwipeState extends State<MiniPlayerSwipe>
    with SingleTickerProviderStateMixin {
  /// How far down the finger has taken it. Only paint moves.
  late final AnimationController _y = AnimationController.unbounded(
    vsync: this,
  );

  /// Which way the drag set out; null until it has moved.
  bool? _down;

  @override
  void initState() {
    super.initState();
    MiniPlayerVisibility.instance.addListener(_onBar);
    widget.off?.addListener(_onOff);
    widget.sunk?.value = 0;
    _y.addListener(_onSink);
  }

  void _onSink() => widget.sunk?.value = math.max(0, _y.value);

  @override
  void didUpdateWidget(MiniPlayerSwipe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.off == oldWidget.off) return;
    oldWidget.off?.removeListener(_onOff);
    widget.off?.addListener(_onOff);
  }

  static final ValueNotifier<bool> _on = ValueNotifier(false);

  /// The system took the finger away, which the drag reports as its end.
  bool _lost = false;

  /// A finger on it then is not heard from again.
  void _onOff() {
    if (!(widget.off?.value ?? false)) return;
    final pulling = _down == false;
    _down = null;
    _y.value = 0;
    if (pulling) widget.onPullEnd(0);
  }

  /// Brought back while this one is still here: back in its place.
  void _onBar() {
    if (!MiniPlayerVisibility.instance.dismissed &&
        _down == null &&
        !_y.isAnimating) {
      _y.value = 0;
    }
  }

  @override
  void dispose() {
    MiniPlayerVisibility.instance.removeListener(_onBar);
    widget.off?.removeListener(_onOff);
    _y.dispose();
    if (_down == false) {
      // Taken away under the finger: the player still has to be let go of.
      final end = widget.onPullEnd;
      WidgetsBinding.instance.addPostFrameCallback((_) => end(0));
    }
    super.dispose();
  }

  void _start(DragStartDetails _) {
    _lost = false;
    _y.stop();
    // Caught on its way back: still the same downward business.
    _down = _y.value > 0 ? true : null;
  }

  void _update(DragUpdateDetails details) {
    final dy = details.primaryDelta ?? 0;
    if (_down == null) {
      if (dy == 0) return;
      _down = dy > 0;
      if (!_down!) widget.onPull(0);
    }
    if (_down!) {
      _y.value = math.max(0, _y.value + dy);
    } else {
      widget.onPull(dy);
    }
  }

  void _end(DragEndDetails details) {
    if (_lost) return _cancel();
    final velocity = details.primaryVelocity ?? 0;
    final down = _down;
    _down = null;
    if (down == null) return;
    if (!down) {
      widget.onPullEnd(velocity);
      return;
    }
    final height = context.size?.height ?? 0;
    if (_y.value >= height * MiniPlayerSwipe.commitShare ||
        (velocity >= MiniPlayerSwipe.flick && _y.value > 8)) {
      widget.onDismissed();
      MiniPlayerVisibility.instance.dismiss();
    } else {
      _back(velocity);
    }
  }

  void _cancel() {
    final down = _down;
    _down = null;
    if (down == null) return;
    if (down) {
      _back(0);
    } else if (widget.onPullCancel != null) {
      widget.onPullCancel!();
    } else {
      widget.onPullEnd(0);
    }
  }

  void _back(double velocity) {
    if (widget.reduced) {
      _y.value = 0;
    } else {
      _y.animateWith(
        SpringSimulation(widget.spring, _y.value, 0, velocity, snapToEnd: true),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: widget.off ?? _on,
    child: AnimatedBuilder(
      animation: _y,
      child: widget.child,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, math.max(0, _y.value)),
        child: child,
      ),
    ),
    builder: (context, off, child) => GestureDetector(
      excludeFromSemantics: true,
      onVerticalDragStart: off ? null : _start,
      onVerticalDragUpdate: off ? null : _update,
      onVerticalDragEnd: off ? null : _end,
      onVerticalDragCancel: off ? null : _cancel,
      child: Listener(onPointerCancel: (_) => _lost = true, child: child),
    ),
  );
}
