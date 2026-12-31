import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../motion/m3_spring.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import 'm3_loading_indicator.dart';

/// How far the loader moves for each pixel of finger.
const double _resistance = 0.5;

/// Loader travel that lets go into a refresh.
const double _trigger = 80;
const double _furthest = 128;

/// Where it waits while refreshing.
const double _waiting = 64;
const double _loader = 48;

/// Pull to refresh with the loader: the pull draws it out from the top edge,
/// its shape follows the distance and it springs back when the work is done.
///
/// [child] is a vertical scrollable. Give it
/// [AlwaysScrollableScrollPhysics] if its content can be shorter than the
/// screen.
class M3PullRefresh extends StatefulWidget {
  const M3PullRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.semanticLabel = 'Refresh',
  });

  final Future<void> Function() onRefresh;
  final Widget child;

  /// The name of the screen reader action that stands in for the pull.
  final String semanticLabel;

  @override
  State<M3PullRefresh> createState() => M3PullRefreshState();
}

class M3PullRefreshState extends State<M3PullRefresh>
    with SingleTickerProviderStateMixin {
  late final M3Spring _travel =
      M3Spring(vsync: this, tolerance: M3Spring.pixels);
  late M3Motion _motion;

  /// Finger distance of the pull in progress.
  double _pulled = 0;
  bool _armed = false;

  /// The loader turns by itself, from the start of a refresh until the next
  /// pull, so it keeps turning on its way out.
  bool _turning = false;
  Future<void>? _running;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
  }

  @override
  void dispose() {
    _travel.dispose();
    super.dispose();
  }

  /// Refreshes as a full pull would. While one runs, returns that one.
  Future<void> refresh() => _running ??= _refresh();

  Future<void> _refresh() async {
    setState(() => _turning = true);
    _moveTo(_waiting);
    try {
      // Never finishes at once, even if the callback throws at once: refresh()
      // must have stored this future before it is cleared below.
      await Future.sync(widget.onRefresh);
    } finally {
      _running = null;
      if (mounted) _moveTo(0);
    }
  }

  void _moveTo(double target) {
    if (_motion.reduced) {
      _travel.jumpTo(target);
    } else {
      _travel.animateTo(target, _motion.spatialDefault);
    }
  }

  void _pull(double by) {
    final pulled = math.max(0.0, _pulled + by);
    if (pulled == _pulled) return;
    _pulled = pulled;
    final travel = math.min(_furthest, pulled * _resistance);
    if (_turning) setState(() => _turning = false);
    _travel.jumpTo(travel);
    final armed = travel >= _trigger;
    if (armed && !_armed) M3Haptics.commit();
    _armed = armed;
  }

  void _letGo() {
    if (_pulled == 0) return;
    final armed = _armed;
    _pulled = 0;
    _armed = false;
    if (armed) {
      refresh();
    } else {
      _moveTo(0);
    }
  }

  bool _onScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (notification.depth != 0 ||
        metrics.axisDirection != AxisDirection.down ||
        _running != null) {
      return false;
    }
    switch (notification) {
      // Clamping physics: the finger goes past the top and the list does not.
      case OverscrollNotification(:final overscroll, :final dragDetails?)
          when overscroll < 0 && dragDetails.delta.dy > 0:
        _pull(-overscroll);
      // Bouncing physics goes past the top itself, but slower than the finger,
      // so the finger is what counts. Either way, moving back gives the pull up.
      case ScrollUpdateNotification(:final dragDetails?)
          when _pulled > 0 || metrics.pixels < metrics.minScrollExtent:
        _pull(dragDetails.delta.dy);
      // The finger has gone: what follows is momentum.
      case ScrollUpdateNotification(dragDetails: null):
      case ScrollEndNotification():
        _letGo();
      default:
    }
    return false;
  }

  Widget _indicator(BuildContext context, Widget? _) {
    final travel = _travel.value;
    if (travel <= 0) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.topCenter,
      child: Transform.translate(
        offset: Offset(0, travel - _loader),
        child: M3LoadingIndicator(
          contained: true,
          size: _loader,
          progress: _turning ? null : (travel / _trigger).clamp(0.0, 1.0),
          semanticLabel: _turning ? 'Refreshing' : widget.semanticLabel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      customSemanticsActions: {
        CustomSemanticsAction(label: widget.semanticLabel): refresh,
      },
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          NotificationListener<OverscrollIndicatorNotification>(
            onNotification: (notification) {
              // The loader replaces the glow and stretch at the top.
              if (notification.depth == 0 && notification.leading) {
                notification.disallowIndicator();
              }
              return false;
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: widget.child,
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: _furthest + _loader,
            child: IgnorePointer(
              child: ClipRect(
                child: AnimatedBuilder(animation: _travel, builder: _indicator),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
