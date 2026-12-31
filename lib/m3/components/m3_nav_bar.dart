import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/navigation/root_navigator.dart';
import '../../services/screen_reader.dart';
import '../motion/m3_spring.dart';
import '../motion/m3_spring_builder.dart';
import '../player/m3_flight.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_badge.dart';
import 'm3_fold.dart';
import 'm3_mini_player.dart';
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

/// What is left of the bar's height once the labels are gone.
const double _compactHeight = 56;

/// Search and the space round it.
const double _searchWidth = 64;

/// Between the badge, or the Now playing button, and search.
const double _badgeGap = 4;

/// How far what is on the bar moves up (or down) to the middle of the compact
/// bar, from where it sits under the labels.
const double _iconsDown = 6;
const double _buttonsUp = 4;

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
    final scope = context.dependOnInheritedWidgetOfExactType<M3FoldScope>();
    // Painted by the bar, so that it goes wherever the bar is taken.
    return CustomPaint(
      painter: (scope?.hasMini ?? false)
          ? _Ground(scope!.fold, colors.surfaceContainer)
          : null,
      child: Material(
        color: colors.surfaceContainer,
        child: FadeTransition(
          opacity: _sinking,
          child: _content(context, colors),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, ColorScheme colors) {
    final scope = context.dependOnInheritedWidgetOfExactType<M3FoldScope>();
    final fold = scope?.fold;
    final searched = widget.onSearch != null;
    final end = searched ? _searchWidth + _badgeGap : 12.0;
    fold?.badgeFromEnd = end + M3Badge.size / 2;
    // What the tabs give up to the badge as they close up. A button that is
    // there has its room already.
    final gives = (scope?.hasMini ?? false) && widget.nowPlaying == null
        ? M3Badge.size + (searched ? _badgeGap : 12)
        : 0.0;
    final count = widget.destinations.length;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    double closed(M3Fold fold) => gives * fold.room / count;

    Widget item(int i, M3NavDestination destination) {
      final child = _item(context, i, destination, fold);
      if (fold == null) return child;
      return _moved(
        fold,
        () => Offset((rtl ? 1 : -1) * (i + 0.5) * closed(fold), 0),
        _Narrowed(by: () => closed(fold) / 2, child: child),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _moved(
              fold,
              () => Offset(0, _iconsDown * fold!.room),
              M3SpringBuilder(
                target: widget.searching ? 0 : 1,
                spring: (m) => m.effectsDefault,
                builder: (context, t, child) => CustomPaint(
                  key: M3NavBar.indicatorKey,
                  painter: _Pill(
                    head: _head,
                    tail: _tail,
                    count: count,
                    color: colors.secondaryContainer
                        .withValues(alpha: t.clamp(0.0, 1.0)),
                    textDirection: Directionality.of(context),
                    fold: fold,
                    gives: gives,
                  ),
                  child: child,
                ),
                child: Row(
                  children: [
                    for (final (i, destination) in widget.destinations.indexed)
                      Expanded(child: item(i, destination)),
                  ],
                ),
              ),
            ),
          ),
          if (widget.nowPlaying != null)
            _moved(
              fold,
              () => Offset(0, -_buttonsUp * fold!.room),
              Padding(
                padding: EdgeInsetsDirectional.only(
                    end: searched ? _badgeGap : 12),
                child: widget.nowPlaying,
              ),
            ),
          if (searched)
            _moved(
              fold,
              () => Offset(0, -_buttonsUp * fold!.room),
              _search(context),
            ),
        ],
      ),
    );
  }

  /// Moves [child] as the bar folds; paint alone.
  static Widget _moved(M3Fold? fold, ValueGetter<Offset> by, Widget child) =>
      fold == null
          ? child
          : AnimatedBuilder(
              animation: fold.t,
              child: child,
              builder: (context, child) =>
                  Transform.translate(offset: by(), child: child),
            );

  Widget _item(BuildContext context, int index, M3NavDestination destination,
      M3Fold? fold) {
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
                _fading(
                  fold,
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
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  static Widget _fading(M3Fold? fold, Widget label) => fold == null
      ? label
      : FadeTransition(
          opacity: Animation.fromValueListenable(fold.t,
              transformer: (_) => fold.labels),
          child: label,
        );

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

/// The bar's ground carried up behind the mini player, so that no strip of the
/// page shows between the two. It stands above the bar's own box.
class _Ground extends CustomPainter {
  _Ground(this.fold, this.color)
      : super(repaint: Listenable.merge([fold.t, fold.sunk]));

  final M3Fold fold;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final height = M3MiniPlayer.groundUnder(fold);
    if (height <= 0) return;
    canvas.drawRect(
      // Into the bar by a little, so that no seam shows where they meet.
      Rect.fromLTRB(0, -height, size.width, 1),
      Paint()
        ..color = color.withValues(alpha: color.a * fold.miniOpacity),
    );
  }

  @override
  bool shouldRepaint(_Ground old) => fold != old.fold || color != old.color;
}

class _Pill extends CustomPainter {
  _Pill({
    required this.head,
    required this.tail,
    required this.count,
    required this.color,
    required this.textDirection,
    this.fold,
    this.gives = 0,
  }) : super(repaint: Listenable.merge([head, tail, fold?.t]));

  final M3Fold? fold;
  final double gives;

  final ValueListenable<double> head;
  final ValueListenable<double> tail;
  final int count;
  final Color color;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final slot = (size.width - gives * (fold?.room ?? 0)) / count;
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
      gives != old.gives ||
      fold != old.fold ||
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

/// Answers touches only between [by] in from either side: the tabs overlap
/// once they have closed up.
class _Narrowed extends SingleChildRenderObjectWidget {
  const _Narrowed({required this.by, super.child});

  final ValueGetter<double> by;

  @override
  _RenderNarrowed createRenderObject(BuildContext context) =>
      _RenderNarrowed(by);

  @override
  void updateRenderObject(BuildContext context, _RenderNarrowed renderObject) {
    renderObject.by = by;
  }
}

class _RenderNarrowed extends RenderProxyBox {
  _RenderNarrowed(this.by);

  ValueGetter<double> by;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final side = by();
    if (position.dx < side || position.dx >= size.width - side) return false;
    return super.hitTest(result, position: position);
  }
}

/// The page with the mini player and the nav bar over its foot, the mini player
/// above the bar.
///
/// The one source of bottom padding: [body] reads what is covered from
/// `MediaQuery.paddingOf(context).bottom` (a `ListView` with no padding of its
/// own does so by itself), and a snack bar lands above both.
///
/// Scrolling down folds the mini player into a badge beside the tabs and makes
/// the bar compact (see [M3Fold]). Only paint moves, so the page is never laid
/// out again for it.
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

  /// A new value brings the full bar back, such as the tab index.
  final Object? resetOn;

  /// How far the bar holds up what sits on it. A page over the shell brings the
  /// full bar back, so it is told of that one.
  static double get lift =>
      AppRouteObserver.instance.isAtRoot.value ? _lift : _barHeight;
  static double _lift = _barHeight;

  @override
  State<M3BottomStack> createState() => _M3BottomStackState();
}

class _M3BottomStackState extends State<M3BottomStack>
    with SingleTickerProviderStateMixin {
  /// 0 full, 1 folded. Rest is called a little early: the last thousandths
  /// cannot be seen, and the fold has to be over within 460 ms.
  late final M3Spring _away = M3Spring(
      vsync: this,
      tolerance: const Tolerance(distance: 0.002, velocity: 0.05));
  late final M3Fold _fold = M3Fold(_away);
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    M3BottomStack._lift = _barHeight;
    _away.addListener(_onFold);
    ScreenReader.instance.changes.addListener(_onReader);
    AppRouteObserver.instance.isAtRoot.addListener(_onRoute);
  }

  void _onFold() => _fold.folded.value = _away.value >= 0.5;

  void _onReader() {
    if (ScreenReader.instance.isOn(context)) _hide(false);
  }

  void _onRoute() {
    if (!AppRouteObserver.instance.isAtRoot.value) _hide(false);
  }

  void _hide(bool hidden) {
    if (hidden == _hidden) return;
    _hidden = hidden;
    M3BottomStack._lift = hidden ? _compactHeight : _barHeight;
    final motion = M3Motion.of(context);
    _fold.reduced = motion.reduced;
    _away.animateTo(hidden ? 1 : 0,
        motion.reduced ? motion.effectsDefault : motion.spatialDefault);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _fold.reduced = M3Motion.of(context).reduced;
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
    AppRouteObserver.instance.isAtRoot.removeListener(_onRoute);
    ScreenReader.instance.changes.removeListener(_onReader);
    _away.dispose();
    _fold.dispose();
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
        builder: (context) => M3FoldScope(
          fold: _fold,
          hasMini: widget.mini != null,
          child: RepaintBoundary(
            child: _Stack(
              fold: _fold,
              inset: MediaQuery.paddingOf(context).bottom,
              textDirection: Directionality.of(context),
              mini: widget.mini,
              nav: widget.nav,
            ),
          ),
        ),
      ),
    );
  }
}

/// Moves [child] down with the top of the stack as it folds, for a button that
/// floats over the page.
class M3RidesBar extends StatelessWidget {
  const M3RidesBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fold = context.findAncestorStateOfType<_M3BottomStackState>()?._fold;
    if (fold == null) return child;
    return ValueListenableBuilder<double>(
      valueListenable: fold.t,
      child: child,
      builder: (context, _, child) => Transform.translate(
          offset: Offset(
              0,
              fold.miniHeight * fold.down +
                  fold.drop * fold.room),
          child: child),
    );
  }
}

enum _Slot { mini, nav }

class _Stack extends SlottedMultiChildRenderObjectWidget<_Slot, RenderBox> {
  const _Stack({
    required this.fold,
    required this.inset,
    required this.textDirection,
    required this.mini,
    required this.nav,
  });

  final M3Fold fold;
  final double inset;
  final TextDirection textDirection;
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
      _RenderStack(fold, inset, textDirection);

  @override
  void updateRenderObject(BuildContext context, _RenderStack renderObject) {
    renderObject
      ..inset = inset
      ..textDirection = textDirection;
  }
}

class _RenderStack extends RenderBox
    with SlottedContainerRenderObjectMixin<_Slot, RenderBox> {
  _RenderStack(this.fold, this._inset, this._textDirection);

  final M3Fold fold;
  final LayerHandle<OpacityLayer> _faded = LayerHandle<OpacityLayer>();

  double _inset;
  set inset(double value) {
    if (value == _inset) return;
    _inset = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsPaint();
  }

  RenderBox? get _mini => childForSlot(_Slot.mini);
  RenderBox get _nav => childForSlot(_Slot.nav)!;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    fold.t.addListener(_moved);
    M3Flight.instance.sink.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    fold.t.removeListener(_moved);
    M3Flight.instance.sink.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _faded.layer = null;
    super.dispose();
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
    fold.miniHeight = _mini?.size.height ?? 0;
    fold.miniWidth = _mini?.size.width ?? 0;
    // Down to the compact height over the system's inset; where there is next
    // to none, a little stays for the badge to hang into.
    fold.drop = math.max(
        0,
        _nav.size.height -
            _inset -
            _compactHeight -
            math.max(0, (M3Badge.size - _compactHeight) / 2 - _inset));
  }

  /// Where a child is painted. The bar goes down; the mini player goes to its
  /// badge's place in the compact bar.
  Offset _at(RenderBox child) {
    final base = (child.parentData! as BoxParentData).offset;
    if (child != _mini) {
      // The player that opens over it takes the bar along.
      return base +
          Offset(0, fold.drop * fold.room + M3Flight.instance.sink.value);
    }
    if (fold.miniHeight == 0) return base;
    final rest = M3MiniPlayer.badgeRect(child.size, _textDirection).center;
    final there = Offset(
      _textDirection == TextDirection.ltr
          ? size.width - fold.badgeFromEnd
          : fold.badgeFromEnd,
      fold.miniHeight + fold.drop + _compactHeight / 2,
    );
    // Across as it closes, then down into its place: it comes in over the
    // tabs, not through them.
    final way = there - rest;
    return base + Offset(way.dx * fold.narrow, way.dy * fold.down);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.paintChild(_nav, offset + _at(_nav));
    final mini = _mini;
    if (mini == null) return;
    final alpha = (fold.miniOpacity * 255).round();
    if (alpha == 255) {
      _faded.layer = null;
      context.paintChild(mini, offset + _at(mini));
    } else {
      _faded.layer = context.pushOpacity(
        offset,
        alpha,
        (context, offset) => context.paintChild(mini, offset + _at(mini)),
        oldLayer: _faded.layer,
      );
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final at = _at(child);
    transform.translateByDouble(at.dx, at.dy, 0, 1);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [_mini, _nav].nonNulls) {
      final hit = result.addWithPaintOffset(
        offset: _at(child),
        position: position,
        hitTest: (result, at) => child.hitTest(result, position: at),
      );
      if (hit) return true;
    }
    return _onGround(position);
  }

  /// The ground under the mini player is the bar's to the finger too: the page
  /// behind it cannot be seen, so it is not pressed. A sheet takes the bar and
  /// its ground away.
  bool _onGround(Offset position) {
    if (_mini == null || ModalRouteTracker.anyModalOpen.value) return false;
    final bar = _at(_nav).dy;
    return position.dy >= bar - M3MiniPlayer.groundUnder(fold) &&
        position.dy < bar;
  }
}
