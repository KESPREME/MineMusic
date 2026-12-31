import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../design/tokens/motion.dart';

/// Has a long page build its shelves before they are scrolled to, about one in
/// each quiet moment, so that neither its first frame nor its first scroll pays
/// for all of them.
///
/// [builder] gives its scroll view the reach it is handed. The reach grows
/// while nothing moves and goes back to the usual once the page is built to its
/// end; what was built stays, because the page wraps each shelf in a
/// [KeptShelf] and the whole in [ShelfCount].
class BuildAhead extends StatefulWidget {
  const BuildAhead({super.key, required this.builder});

  final Widget Function(BuildContext context, ScrollCacheExtent reach) builder;

  /// The framework's own reach.
  static const usual = 250.0;

  /// About one shelf.
  static const step = 320.0;

  /// The page's entrance comes first; then a pause between two steps, for the
  /// covers of the last one to arrive in frames of their own.
  static const settle = Motion.quietStart;
  static const pause = Motion.quietStep;

  @override
  State<BuildAhead> createState() => _BuildAheadState();
}

class _BuildAheadState extends State<BuildAhead> {
  double _reach = BuildAhead.usual;

  /// How far down the page has been built, and for how many shelves. The length
  /// of a page is a guess while shelves are missing, so being done is kept by
  /// the count and not read back from it.
  double _built = 0;
  int _count = 0;
  bool _done = true;

  ScrollMetrics? _metrics;
  bool _moving = false;
  bool _visible = true;
  Timer? _next;

  /// The [ShelfCount] on the page now. Another one, even with as many shelves,
  /// is another page: none of its shelves are built.
  Object? _page;

  void _shelves(Object page, int count) {
    if (page == _page && count == _count) return;
    _page = page;
    _count = count;
    _built = 0;
    _done = count == 0;
    _next?.cancel();
    _plan(BuildAhead.settle);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A page behind another tab or route has no business working.
    _visible = TickerMode.valuesOf(context).enabled;
    _plan(BuildAhead.settle);
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  bool _onNotification(Notification n) {
    if (n is ScrollNotification && n.depth == 0) {
      _metrics = n.metrics.copyWith();
      if (n is ScrollStartNotification) {
        _moving = true;
        _next?.cancel();
      } else if (n is ScrollEndNotification) {
        _moving = false;
        _plan(BuildAhead.pause);
      }
    } else if (n is ScrollMetricsNotification && n.depth == 0) {
      _metrics = n.metrics.copyWith();
      _plan(BuildAhead.settle);
    }
    return false;
  }

  void _plan(Duration wait) {
    if (_done || !_visible || _moving || _metrics == null) return;
    if (_next?.isActive ?? false) return;
    _next = Timer(wait, _grow);
  }

  void _grow() {
    final m = _metrics;
    if (!mounted || _done || !_visible || _moving || m == null) return;
    final edge = m.pixels + m.viewportDimension;
    if (edge + _reach > _built) _built = edge + _reach;
    _done = _built >= m.maxScrollExtent + m.viewportDimension;
    setState(() => _reach = _done
        ? BuildAhead.usual
        // From what is built already, wherever the page has been scrolled to.
        : _built - edge + BuildAhead.step);
    _plan(BuildAhead.pause);
  }

  @override
  Widget build(BuildContext context) => NotificationListener<Notification>(
        onNotification: _onNotification,
        child: widget.builder(context, ScrollCacheExtent.pixels(_reach)),
      );
}

/// Tells the [BuildAhead] around it how many shelves the page now has.
class ShelfCount extends StatefulWidget {
  const ShelfCount({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  State<ShelfCount> createState() => _ShelfCountState();
}

class _ShelfCountState extends State<ShelfCount> {
  void _tell() =>
      context.findAncestorStateOfType<_BuildAheadState>()?._shelves(this, widget.count);

  @override
  void initState() {
    super.initState();
    _tell();
  }

  @override
  void didUpdateWidget(ShelfCount old) {
    super.didUpdateWidget(old);
    _tell();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A shelf that stays once built, with its rail where it was scrolled to.
class KeptShelf extends StatefulWidget {
  const KeptShelf({super.key, required this.child});

  final Widget child;

  @override
  State<KeptShelf> createState() => _KeptShelfState();
}

class _KeptShelfState extends State<KeptShelf>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
