// Sheets that stand on one another, in both looks.
//
// A sheet that opens another stays where it is, steps back and dims; it comes
// forward again as the upper one leaves. It has no animation of its own: where
// it is, is worked out at paint time from how much of the upper one is on the
// screen, so a drag, the back gesture and the spring hold it anywhere.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// One step back: how much smaller, how far up (in screen widths) and how much
/// darker.
const double _shrink = 0.064, _rise = 0.033, _darken = 0.31;

/// The head of a sheet: its handle, picture and title. Less of it than this
/// above a taller sheet would cut a title in half.
const double _head = 96, _headFade = 16;

/// How strong the shadow round an opaque sheet behind is.
const double _edgeAlpha = 0.22;

/// More sheets behind than this look no deeper.
const double _steps = 2;

/// A sheet's place in the pile.
class SheetStackNode {
  final List<SheetStackNode> _above = [];
  final List<SheetStackNode> _below = [];
  final _Signal _moved = _Signal();
  _RenderStepBack? _box;

  /// Another sheet is on this one.
  final ValueNotifier<bool> covered = ValueNotifier(false);

  /// This one is on another sheet, which takes the dimming: no scrim of its own.
  bool onSheet = false;

  /// The row that last acted in this sheet. A screen reader is brought back to
  /// it when what the row opened has gone.
  RenderObject? opener;

  /// Something about this sheet's place changed.
  void changed() {
    _moved.tell();
    for (final lower in _below) {
      lower.changed();
    }
  }

  void _cover(SheetStackNode upper) {
    if (_above.contains(upper)) return;
    _above.add(upper);
    upper._below.add(this);
    _soon(() {
      covered.value = _above.isNotEmpty;
      changed();
    });
  }

  void _leave() {
    for (final lower in _below) {
      lower._uncover(this);
    }
    for (final upper in _above) {
      upper._below.remove(this);
    }
    _below.clear();
    _above.clear();
  }

  void _uncover(SheetStackNode upper) {
    _above.remove(upper);
    _soon(() {
      covered.value = _above.isNotEmpty;
      changed();
      if (_above.isEmpty) _focus(opener);
    });
  }

  /// Brings a screen reader back to [row]: to the first part of it that is
  /// named for one.
  static void _focus(RenderObject? row) {
    if (row == null || !row.attached) return;
    RenderObject? named;
    void look(RenderObject part) {
      if (named != null) return;
      if (part is RenderSemanticsAnnotations) {
        named = part;
      } else {
        part.visitChildren(look);
      }
    }

    look(row);
    named?.sendSemanticsEvent(const FocusSemanticEvent());
  }

  /// Routes come and go while the tree is being built; wait for that to end.
  static void _soon(VoidCallback run) {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => run());
    } else {
      run();
    }
  }
}

class _Signal extends ChangeNotifier {
  void tell() => notifyListeners();
}

/// A route that can have a sheet on it, or be on one.
mixin SheetStackRoute<T> on ModalRoute<T> {
  final SheetStackNode node = SheetStackNode();

  @override
  void install() {
    super.install();
    animation!.addListener(node.changed);
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    if (nextRoute is SheetStackRoute) node._cover(nextRoute.node);
  }

  @override
  void didChangePrevious(Route<dynamic>? previousRoute) {
    super.didChangePrevious(previousRoute);
    node.onSheet = previousRoute is SheetStackRoute;
  }

  @override
  void dispose() {
    node._leave();
    super.dispose();
  }
}

/// A modal bottom sheet, as [showModalBottomSheet] makes it, that takes part.
class _StackedBottomSheetRoute<T> extends ModalBottomSheetRoute<T>
    with SheetStackRoute<T> {
  _StackedBottomSheetRoute({
    required super.builder,
    required this.radius,
    super.capturedThemes,
    super.barrierLabel,
    super.backgroundColor,
    super.modalBarrierColor,
    required super.isScrollControlled,
    super.useSafeArea,
    super.sheetAnimationStyle,
  });

  /// Of the sheet's top corners, for the dimming.
  final double radius;

  @override
  Color get barrierColor =>
      node.onSheet ? const Color(0x00000000) : super.barrierColor;
}

/// [showModalBottomSheet] for a sheet that others may stand on. [radius] is
/// that of its top corners.
Future<T?> showStackedSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  required double radius,
  Color? backgroundColor,
  Color? barrierColor,
  bool isScrollControlled = false,
  bool useSafeArea = false,
  AnimationStyle? sheetAnimationStyle,
}) {
  final navigator = Navigator.of(context);
  late final _StackedBottomSheetRoute<T> route;
  route = _StackedBottomSheetRoute<T>(
    radius: radius,
    builder: (context) => SheetHeldStill(
      node: route.node,
      child: Builder(
        builder: (context) => SheetStepBack(
          node: route.node,
          radius: radius,
          shade: const Color(0xFF000000),
          still: MediaQuery.disableAnimationsOf(context),
          child: builder(context),
        ),
      ),
    ),
    capturedThemes:
        InheritedTheme.capture(from: context, to: navigator.context),
    barrierLabel: MaterialLocalizations.of(context).scrimLabel,
    backgroundColor: backgroundColor,
    modalBarrierColor:
        barrierColor ?? Theme.of(context).bottomSheetTheme.modalBarrierColor,
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    sheetAnimationStyle: sheetAnimationStyle,
  );
  return navigator.push(route);
}

/// Holds the keyboard's room as it was while another sheet is on top, so that
/// typing up there moves nothing down here.
class SheetHeldStill extends StatefulWidget {
  const SheetHeldStill({super.key, required this.node, required this.child});

  final SheetStackNode node;
  final Widget child;

  @override
  State<SheetHeldStill> createState() => _SheetHeldStillState();
}

class _SheetHeldStillState extends State<SheetHeldStill> {
  EdgeInsets? _insets, _padding;

  @override
  void initState() {
    super.initState();
    widget.node.covered.addListener(_rebuild);
  }

  @override
  void dispose() {
    widget.node.covered.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  @override
  Widget build(BuildContext context) {
    var media = MediaQuery.of(context);
    if (widget.node.covered.value && _insets != null) {
      media = media.copyWith(viewInsets: _insets, padding: _padding);
    } else {
      _insets = media.viewInsets;
      _padding = media.padding;
    }
    return MediaQuery(data: media, child: widget.child);
  }
}

/// Lets rows find their sheet.
class _SheetPlace extends InheritedWidget {
  const _SheetPlace({required this.node, required super.child});

  final SheetStackNode node;

  @override
  bool updateShouldNotify(_SheetPlace old) => node != old.node;
}

/// What a row that opens over its menu answers when closing the menu is all
/// that is left.
void sheetDone() {}

/// What a row of a sheet does when tapped. Nothing once something is over the
/// sheet, so a second tap cannot open a second one. [row] is the row's context.
void tapSheetRow(BuildContext row, VoidCallback onTap) {
  if (ModalRoute.of(row)?.isCurrent == false) return;
  row.getInheritedWidgetOfExactType<_SheetPlace>()?.node.opener =
      row.findRenderObject();
  onTap();
}

/// The part of a sheet that steps back and dims. [child] is the whole surface;
/// it is moved and painted over, never rebuilt or repainted.
class SheetStepBack extends StatelessWidget {
  const SheetStepBack({
    super.key,
    required this.node,
    required this.child,
    required this.radius,
    required this.shade,
    this.edge,
    this.still = false,
    this.restOffset = 0,
    this.floorInset = 0,
    this.above = 0,
    this.below = 0,
  });

  final SheetStackNode node;
  final Widget child;

  /// Of the top corners.
  final double radius;
  final Color shade;

  /// A soft shadow that sets an opaque sheet off from the page once dimmed: on
  /// a light page the two are nearly the same tone. None for glass.
  final Color? edge;

  /// Reduced motion: dim only.
  final bool still;

  /// How far below its box's full height the sheet rests.
  final double restOffset;

  /// What the sheet stands on, above the foot of its navigator: the keyboard.
  final double floorInset;

  /// How far the surface runs on above and below the box.
  final double above, below;

  @override
  Widget build(BuildContext context) {
    final view = View.of(context);
    return _SheetPlace(
      node: node,
      child: _StepBack(
        node: node,
        navigator: Navigator.of(context),
        screenWidth: MediaQuery.sizeOf(context).width,
        statusBar: view.viewPadding.top / view.devicePixelRatio,
        radius: radius,
        shade: shade,
        edge: edge,
        still: still,
        restOffset: restOffset,
        floorInset: floorInset,
        above: above,
        below: below,
        child: RepaintBoundary(child: child),
      ),
    );
  }
}

class _StepBack extends SingleChildRenderObjectWidget {
  const _StepBack({
    required this.node,
    required this.navigator,
    required this.screenWidth,
    required this.statusBar,
    required this.radius,
    required this.shade,
    required this.edge,
    required this.still,
    required this.restOffset,
    required this.floorInset,
    required this.above,
    required this.below,
    required super.child,
  });

  final SheetStackNode node;
  final NavigatorState navigator;
  final double screenWidth, statusBar, radius, restOffset, floorInset;
  final double above, below;
  final Color shade;
  final Color? edge;
  final bool still;

  @override
  _RenderStepBack createRenderObject(BuildContext context) =>
      _RenderStepBack(this);

  @override
  void updateRenderObject(BuildContext context, _RenderStepBack renderObject) =>
      renderObject.config = this;
}

class _RenderStepBack extends RenderProxyBox {
  _RenderStepBack(this._config);

  _StepBack _config;
  set config(_StepBack value) {
    final old = _config;
    _config = value;
    markNeedsPaint();
    if (old.restOffset != value.restOffset ||
        old.floorInset != value.floorInset) {
      value.node.changed();
    }
  }

  SheetStackNode get _node => _config.node;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _node._box = this;
    _node._moved.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _node._moved.removeListener(markNeedsPaint);
    if (_node._box == this) _node._box = null;
    for (final lower in _node._below) {
      lower._moved.tell();
    }
    super.detach();
  }

  @override
  void performLayout() {
    super.performLayout();
    // Those below follow this one's size.
    for (final lower in _node._below) {
      lower.changed();
    }
  }

  bool get _ready => attached && hasSize;

  double get _floor {
    final box = _config.navigator.context.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset(0, box.size.height)).dy -
        _config.floorInset;
  }

  double get _top => localToGlobal(Offset.zero).dy;

  double get _restHeight => size.height - _config.restOffset;

  /// How much of this sheet is on the screen, 0 to 1.
  double get _showing => _restHeight <= 0
      ? 0
      : ((_floor - _top) / _restHeight).clamp(0.0, 1.0);

  /// The sheets over this one that are laid out.
  Iterable<_RenderStepBack> get _uppers => [
        for (final upper in _node._above)
          if (upper._box case final box? when box._ready) box,
      ];

  /// How many steps back this one stands.
  double get _depth {
    var depth = 0.0;
    for (final upper in _uppers) {
      depth = math.max(depth, upper._showing * (1 + upper._depth));
    }
    return math.min(depth, _steps);
  }

  /// Where a top edge at [top] goes to make way for what is over it: a step up,
  /// and under a taller sheet far enough to show above it, if there is room.
  double _raised(double top) {
    _RenderStepBack? over;
    var showing = 0.0;
    for (final upper in _uppers) {
      final s = upper._showing;
      if (s > showing) {
        showing = s;
        over = upper;
      }
    }
    if (over == null) return top;
    final step = _rise *
        _config.screenWidth *
        (_steps - over._depth).clamp(0.0, 1.0);
    final upper = over._raised(over._floor - over._restHeight);
    // A sheet only a little taller than the one over it goes down to an edge
    // like any other, rather than show half a title.
    final peek = upper - top;
    var to = peek <= 0 || peek >= _head + _headFade
        ? math.min(top, upper) - step
        : lerpDouble(
            upper, top, ((peek - _head) / _headFade).clamp(0.0, 1.0))! -
            step;
    if (to < _config.statusBar) to = top - step;
    return top + showing * (to - top);
  }

  /// Scaled about the middle of its top edge, then moved up.
  Matrix4 _transform(double depth) {
    if (depth <= 0 || _config.still) return Matrix4.identity();
    final s = 1 - _shrink * depth;
    final top = _top;
    return Matrix4.diagonal3Values(s, s, 1)
      ..setTranslationRaw(
        size.width / 2 * (1 - s),
        _raised(top) - top - _config.above * (1 - s),
        0,
      );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final depth = _ready ? _depth : 0.0;
    if (depth <= 0) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform(depth),
      (context, offset) {
        final surface = RRect.fromLTRBAndCorners(
          0,
          -_config.above,
          size.width,
          size.height + _config.below,
          topLeft: Radius.circular(_config.radius),
          topRight: Radius.circular(_config.radius),
        ).shift(offset);
        if (_config.edge case final edge?) {
          context.canvas.drawRRect(
            surface,
            BoxShadow(
              color: edge.withValues(alpha: _edgeAlpha * math.min(depth, 1)),
              blurRadius: 18,
            ).toPaint(),
          );
        }
        super.paint(context, offset);
        context.canvas.drawRRect(
          surface,
          Paint()
            ..color = _config.shade.withValues(
                alpha: 1 - math.pow(1 - _darken, depth).toDouble()),
        );
      },
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    if (_ready) transform.multiply(_transform(_depth));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _transform(_ready ? _depth : 0),
        position: position,
        hitTest: (result, position) =>
            super.hitTestChildren(result, position: position),
      );
}
