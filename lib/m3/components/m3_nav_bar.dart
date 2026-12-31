import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../services/screen_reader.dart';
import '../motion/m3_spring.dart';
import '../motion/m3_spring_builder.dart';
import '../player/m3_flight.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_press.dart';

/// One place the nav bar leads to.
@immutable
class M3NavDestination {
  const M3NavDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  /// Outlined.
  final IconData icon;

  /// Filled.
  final IconData selectedIcon;
  final String label;
}

/// The bar at the normal text size, without the system's own inset.
const double _barHeight = 64;
const double _padding = 6;
const double _pillWidth = 56;
const double _pillHeight = 32;

/// The tonal bar at the bottom: destinations under a pill that travels between
/// them, and search beside them, square against the pill.
///
/// Includes the system's bottom inset.
class M3NavBar extends StatefulWidget {
  const M3NavBar({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onSelected,
    this.onSearch,
    this.searching = false,
    this.searchLabel = 'Search',
    this.nowPlaying,
  });

  static const Key indicatorKey = ValueKey('m3-nav-indicator');

  final List<M3NavDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// No search action without it.
  final VoidCallback? onSearch;

  /// Search is what is shown, over the destination.
  final bool searching;
  final String searchLabel;

  /// Just before search: the way back to a mini player that is put away.
  final Widget? nowPlaying;

  @override
  State<M3NavBar> createState() => _M3NavBarState();
}

class _M3NavBarState extends State<M3NavBar> with TickerProviderStateMixin {
  /// The two ends of the pill, counted in destinations. One leads on a faster
  /// spring, so the pill stretches on the way.
  late final M3Spring _head =
      M3Spring(vsync: this, value: widget.selectedIndex.toDouble());
  late final M3Spring _tail =
      M3Spring(vsync: this, value: widget.selectedIndex.toDouble());

  @override
  void didUpdateWidget(M3NavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex == oldWidget.selectedIndex) return;
    final to = widget.selectedIndex.toDouble();
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _head.jumpTo(to);
      _tail.jumpTo(to);
    } else {
      _head.animateTo(to, motion.spatialFast);
      _tail.animateTo(to, motion.spatialDefault);
    }
  }

  @override
  void dispose() {
    _head.dispose();
    _tail.dispose();
    super.dispose();
  }

  /// What is on the bar is gone before the opening player has pushed it to the
  /// system's buttons. The bar itself stays: the page runs on under it.
  static final Animation<double> _sinking = Animation.fromValueListenable(
      M3Flight.instance.sink,
      transformer: (sink) => (1 - sink / 24).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainer,
      child: FadeTransition(
        opacity: _sinking,
        child: _content(context, colors),
      ),
    );
  }

  Widget _content(BuildContext context, ColorScheme colors) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: M3SpringBuilder(
                target: widget.searching ? 0 : 1,
                spring: (m) => m.effectsDefault,
                builder: (context, t, child) => CustomPaint(
                  key: M3NavBar.indicatorKey,
                  painter: _Pill(
                    head: _head,
                    tail: _tail,
                    count: widget.destinations.length,
                    color: colors.secondaryContainer
                        .withValues(alpha: t.clamp(0.0, 1.0)),
                    textDirection: Directionality.of(context),
                  ),
                  child: child,
                ),
                child: Row(
                  children: [
                    for (final (i, destination) in widget.destinations.indexed)
                      Expanded(child: _item(context, i, destination)),
                  ],
                ),
              ),
            ),
            if (widget.nowPlaying != null) widget.nowPlaying!,
            if (widget.onSearch != null) _search(context),
          ],
        ),
      );

  Widget _item(BuildContext context, int index, M3NavDestination destination) {
    final colors = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final selected = index == widget.selectedIndex && !widget.searching;
    return M3Press(
      onTap: () => widget.onSelected(index),
      semanticLabel: destination.label,
      selected: selected,
      stateLayerShape: (_) => const _PillOutline(),
      builder: (context, pressed, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: _padding),
        child: M3SpringBuilder(
          target: selected ? 1 : 0,
          spring: (m) => m.effectsDefault,
          builder: (context, t, _) {
            // Turns once the pill is on its way over, not before it has left.
            final on = t >= 0.5;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: _pillWidth,
                  height: _pillHeight,
                  child: Transform.scale(
                    scale: 1 - 0.1 * pressed,
                    child: Icon(
                      on ? destination.selectedIcon : destination.icon,
                      color: Color.lerp(colors.onSurfaceVariant,
                          colors.onSecondaryContainer, t),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  destination.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (on ? type.emphasized : type.baseline)
                      .labelMedium!
                      .copyWith(
                          color: Color.lerp(
                              colors.onSurfaceVariant, colors.secondary, t)),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _search(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4, end: 12, top: 8),
      child: M3Press(
        onTap: widget.onSearch,
        semanticLabel: widget.searchLabel,
        selected: widget.searching,
        stateLayerColor: colors.onTertiaryContainer,
        stateLayerShape: _searchShape,
        builder: (context, pressed, _) => M3SpringBuilder(
          target: widget.searching ? 1 : 0,
          spring: (m) => m.effectsDefault,
          builder: (context, t, _) => DecoratedBox(
            decoration: ShapeDecoration(
              color:
                  Color.lerp(colors.tertiaryContainer, colors.tertiary, t),
              shape: _searchShape(math.max(pressed, t.clamp(0.0, 1.0))),
            ),
            child: SizedBox.square(
              dimension: 48,
              child: Icon(Icons.search_rounded,
                  color: Color.lerp(
                      colors.onTertiaryContainer, colors.onTertiary, t)),
            ),
          ),
        ),
      ),
    );
  }

  /// Square at rest, round under the finger and while searching.
  static ShapeBorder _searchShape(double pressed) => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
            (M3Corners.large + 8 * pressed).clamp(0.0, 24.0)),
      );
}

class _Pill extends CustomPainter {
  _Pill({
    required this.head,
    required this.tail,
    required this.count,
    required this.color,
    required this.textDirection,
  }) : super(repaint: Listenable.merge([head, tail]));

  final ValueListenable<double> head;
  final ValueListenable<double> tail;
  final int count;
  final Color color;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = size.width / count;
    double centre(double at) {
      final x = (at + 0.5) * slot;
      return textDirection == TextDirection.ltr ? x : size.width - x;
    }

    final a = centre(head.value), b = centre(tail.value);
    canvas.drawRRect(
      RRect.fromLTRBR(
        math.min(a, b) - _pillWidth / 2,
        _padding,
        math.max(a, b) + _pillWidth / 2,
        _padding + _pillHeight,
        const Radius.circular(_pillHeight / 2),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Pill old) =>
      count != old.count ||
      color != old.color ||
      textDirection != old.textDirection;
}

/// The state layer of a destination: on its pill, not on the whole slot.
class _PillOutline extends ShapeBorder {
  const _PillOutline();

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()
    ..addRRect(RRect.fromRectAndRadius(
      Rect.fromLTWH(rect.center.dx - _pillWidth / 2, rect.top + _padding,
          _pillWidth, _pillHeight),
      const Radius.circular(_pillHeight / 2),
    ));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}

/// The page with the mini player and the nav bar over its foot, the mini player
/// always above the bar.
///
/// The one source of bottom padding: [body] reads what is covered from
/// `MediaQuery.paddingOf(context).bottom` (a `ListView` with no padding of its
/// own does so by itself), and a snack bar lands above both.
///
/// Scrolling down slides the bar out and the mini player down with it. Only
/// paint moves, so the page is never laid out again for it.
class M3BottomStack extends StatefulWidget {
  const M3BottomStack({
    super.key,
    required this.body,
    required this.nav,
    this.mini,
    this.hideOnScroll = true,
    this.resetOn,
  });

  final Widget body;
  final Widget nav;

  /// Nothing while nothing plays.
  final Widget? mini;
  final bool hideOnScroll;

  /// A new value brings the bar back, such as the tab index.
  final Object? resetOn;

  /// How far the bar holds up what sits on it; nothing while it is away.
  static double get lift => _lift;
  static double _lift = _barHeight;

  @override
  State<M3BottomStack> createState() => _M3BottomStackState();
}

class _M3BottomStackState extends State<M3BottomStack>
    with SingleTickerProviderStateMixin {
  /// 0 shown, 1 slid away.
  late final M3Spring _away = M3Spring(vsync: this);
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    ScreenReader.instance.changes.addListener(_onReader);
  }

  void _onReader() {
    if (ScreenReader.instance.isOn(context)) _hide(false);
  }

  void _hide(bool hidden) {
    if (hidden == _hidden) return;
    _hidden = hidden;
    M3BottomStack._lift = hidden ? 0 : _barHeight;
    final motion = M3Motion.of(context);
    final target = hidden ? 1.0 : 0.0;
    if (motion.reduced) {
      _away.jumpTo(target);
    } else {
      _away.animateTo(target, motion.spatialDefault);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onReader();
  }

  @override
  void didUpdateWidget(M3BottomStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetOn != oldWidget.resetOn || !widget.hideOnScroll) {
      _hide(false);
    }
  }

  @override
  void dispose() {
    ScreenReader.instance.changes.removeListener(_onReader);
    _away.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (!widget.hideOnScroll ||
        metrics.axis != Axis.vertical ||
        ScreenReader.instance.isOn(context)) {
      return false;
    }
    if (notification is UserScrollNotification) {
      if (notification.direction == ScrollDirection.reverse &&
          metrics.maxScrollExtent > metrics.minScrollExtent) {
        _hide(true);
      } else if (notification.direction == ScrollDirection.forward) {
        _hide(false);
      }
    } else if (notification is ScrollUpdateNotification &&
        metrics.pixels <= metrics.minScrollExtent) {
      _hide(false);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: Builder(builder: (context) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          // So that a floating button of the page's own clears the stack too.
          data: media.viewInsets.bottom > 0
              ? media
              : media.copyWith(
                  viewPadding:
                      media.viewPadding.copyWith(bottom: media.padding.bottom)),
          child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll, child: widget.body),
        );
      }),
      bottomNavigationBar: Builder(
        builder: (context) => _Stack(
          away: _away,
          inset: MediaQuery.paddingOf(context).bottom,
          mini: widget.mini,
          nav: widget.nav,
        ),
      ),
    );
  }
}

/// Slides [child] down with the bar when a scroll sends the bar away, for a
/// button that floats over the page.
class M3RidesBar extends StatelessWidget {
  const M3RidesBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final away =
        context.findAncestorStateOfType<_M3BottomStackState>()?._away;
    if (away == null) return child;
    return ValueListenableBuilder<double>(
      valueListenable: away,
      child: child,
      builder: (context, t, child) => Transform.translate(
          offset: Offset(0, math.max(0.0, t) * _barHeight), child: child),
    );
  }
}

enum _Slot { mini, nav }

class _Stack extends SlottedMultiChildRenderObjectWidget<_Slot, RenderBox> {
  const _Stack({
    required this.away,
    required this.inset,
    required this.mini,
    required this.nav,
  });

  final ValueListenable<double> away;
  final double inset;
  final Widget? mini;
  final Widget nav;

  @override
  Iterable<_Slot> get slots => _Slot.values;

  @override
  Widget? childForSlot(_Slot slot) => switch (slot) {
        _Slot.mini => mini,
        _Slot.nav => nav,
      };

  @override
  _RenderStack createRenderObject(BuildContext context) =>
      _RenderStack(away, inset);

  @override
  void updateRenderObject(BuildContext context, _RenderStack renderObject) {
    renderObject.inset = inset;
  }
}

class _RenderStack extends RenderBox
    with SlottedContainerRenderObjectMixin<_Slot, RenderBox> {
  _RenderStack(this.away, this._inset);

  final ValueListenable<double> away;

  double _inset;
  set inset(double value) {
    if (value == _inset) return;
    _inset = value;
    markNeedsPaint();
  }

  RenderBox? get _mini => childForSlot(_Slot.mini);
  RenderBox get _nav => childForSlot(_Slot.nav)!;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    away.addListener(_moved);
    M3Flight.instance.sink.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    away.removeListener(_moved);
    M3Flight.instance.sink.removeListener(markNeedsPaint);
    super.detach();
  }

  void _moved() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void performLayout() {
    final inner = BoxConstraints.tightFor(width: constraints.maxWidth);
    var height = 0.0;
    for (final child in [_mini, _nav].nonNulls) {
      child.layout(inner, parentUsesSize: true);
      (child.parentData! as BoxParentData).offset = Offset(0, height);
      height += child.size.height;
    }
    size = constraints.constrain(Size(constraints.maxWidth, height));
  }

  /// Where a child is painted. The bar leaves altogether; the mini player
  /// stops above the system's gesture area, so it never catches up with it.
  Offset _at(RenderBox child) {
    final travel = child == _mini
        ? math.max(0.0, _nav.size.height - _inset)
        : _nav.size.height;
    return (child.parentData! as BoxParentData).offset +
        Offset(
            0,
            math.max(0.0, away.value) * travel +
                // The player that opens over it takes it along.
                (child == _mini ? 0 : M3Flight.instance.sink.value));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in [_mini, _nav].nonNulls) {
      context.paintChild(child, offset + _at(child));
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final at = _at(child);
    transform.translateByDouble(at.dx, at.dy, 0, 1);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [_nav, _mini].nonNulls) {
      final hit = result.addWithPaintOffset(
        offset: _at(child),
        position: position,
        hitTest: (result, at) => child.hitTest(result, position: at),
      );
      if (hit) return true;
    }
    return false;
  }
}
