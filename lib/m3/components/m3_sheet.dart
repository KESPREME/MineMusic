import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/navigation/back_gesture.dart';
import '../../core/navigation/sheet_stack.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';
import 'm3_press.dart';

/// What the sheet shows. Give [scrollController] to a scroll view, so that its
/// drag moves the sheet before it scrolls.
typedef M3SheetBuilder = Widget Function(
    BuildContext context, ScrollController scrollController);

/// Opens a bottom sheet with a drag handle.
///
/// It is as tall as its content, or with [expandable] starts at
/// [initialFraction] of the screen and can be pulled to the top. With [folds],
/// content with an [M3SheetFold] in it starts showing what is above that. The
/// colours of [context] go with it.
Future<T?> showM3Sheet<T>({
  required BuildContext context,
  required M3SheetBuilder builder,
  bool expandable = false,
  double initialFraction = 0.5,
  bool folds = false,
  bool isDismissible = true,
  String label = 'Sheet',
  bool useRootNavigator = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  return navigator.push(M3SheetRoute<T>(
    builder: builder,
    expandable: expandable,
    initialFraction: initialFraction,
    folds: folds,
    isDismissible: isDismissible,
    label: label,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    scrim: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.32),
    dismissLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  ));
}

/// The route behind [showM3Sheet]. Its animation is how much of the sheet has
/// arrived, driven by a spring.
class M3SheetRoute<T> extends PopupRoute<T> with SheetStackRoute<T> {
  M3SheetRoute({
    required this.builder,
    required this.themes,
    required this.scrim,
    required this.dismissLabel,
    this.expandable = false,
    this.initialFraction = 0.5,
    this.folds = false,
    this.isDismissible = true,
    this.label = 'Sheet',
    super.settings,
  });

  /// How far a whole predictive back gesture pulls the sheet down.
  static const double _backPeek = 0.1;

  final M3SheetBuilder builder;
  final CapturedThemes themes;
  final Color scrim;
  final String dismissLabel;
  final bool expandable;
  final double initialFraction;
  final bool folds;
  final bool isDismissible;
  final String label;

  /// What a flick hands to the way out, in sheets per second.
  double _fling = 0;

  @override
  Duration get transitionDuration => Duration.zero; // See createSimulation.

  @override
  bool get barrierDismissible => isDismissible;

  @override
  // On another sheet the darkness goes on that one, not over the page again.
  Color get barrierColor =>
      node.onSheet ? scrim.withValues(alpha: 0) : scrim;

  @override
  String get barrierLabel => dismissLabel;

  @override
  Curve get barrierCurve => Curves.linear;

  @override
  Simulation createSimulation({required bool forward}) {
    final motion = M3Motion.of(navigator!.context);
    final to = forward ? 1.0 : 0.0;
    if (motion.reduced) {
      return SpringSimulation(motion.effectsFast, to, to, 0);
    }
    final velocity = forward ? 0.0 : _fling;
    _fling = 0;
    final spring = SpringSimulation(
        forward ? motion.spatialDefault : motion.spatialFast,
        controller!.value,
        to,
        velocity,
        tolerance: M3Spring.unit);
    return _Arrival(spring, to);
  }

  void _peek(double progress) =>
      controller!.value = 1 - _backPeek * progress.clamp(0.0, 1.0);

  void _unpeek() => controller!.animateWith(createSimulation(forward: true));

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      themes.wrap(SheetHeldStill(node: node, child: M3Sheet._(this)));
}

/// A spring that lands exactly on its target, and on the way out ends once the
/// sheet is out of sight, not when the spring under it comes to rest.
class _Arrival extends Simulation {
  _Arrival(this.spring, this.to);

  final Simulation spring;
  final double to;

  @override
  double x(double time) => isDone(time) ? to : spring.x(time);

  @override
  double dx(double time) => spring.dx(time);

  @override
  bool isDone(double time) =>
      spring.isDone(time) || (to == 0 && spring.x(time) <= 0);
}

/// In the content of a sheet opened with folds: it starts showing what is
/// above this, and is pulled up for the rest.
class M3SheetFold extends StatefulWidget {
  // Not const: each build of what is around it measures again.
  // ignore: prefer_const_constructors_in_immutables
  M3SheetFold({super.key});

  @override
  State<M3SheetFold> createState() => _M3SheetFoldState();
}

class _M3SheetFoldState extends State<M3SheetFold> {
  _M3SheetState? _sheet;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sheet = context.findAncestorStateOfType<_M3SheetState>()
      ?.._fold = context
      .._measureSoon();
  }

  @override
  void didUpdateWidget(M3SheetFold oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sheet?._measureSoon();
  }

  @override
  void dispose() {
    if (_sheet?._fold == context) _sheet?._fold = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// The sheet itself. Made by [showM3Sheet].
class M3Sheet extends StatefulWidget {
  const M3Sheet._(this._route);

  static const Key surfaceKey = ValueKey('m3-sheet-surface');
  static const Key handleKey = ValueKey('m3-sheet-handle');

  final M3SheetRoute<Object?> _route;

  @override
  State<M3Sheet> createState() => _M3SheetState();
}

class _M3SheetState extends State<M3Sheet>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// A drag this fast goes on to the next stop.
  static const double _flickVelocity = 700;

  /// How far ahead, in seconds, a slow drag is carried before picking a stop.
  static const double _glance = 0.15;

  /// The surface runs on below the screen, so an overshoot shows no gap.
  static const double _tail = 64;

  final GlobalKey _box = GlobalKey();
  late final _SheetScrollController _scroll = _SheetScrollController(this);
  M3Spring? _spring;

  /// Pixels below the fully open place.
  M3Spring get _offset => _spring!;

  /// Where an expandable or folded sheet rests half open; 0 for the others.
  double _partial = 0;

  /// An [M3SheetFold] in the content.
  BuildContext? _fold;
  bool _measuring = false;

  /// A folded sheet stays out of sight until its height is known.
  bool _measured = false;

  /// Less than this behind the fold is not worth a pull.
  static const double _worthFolding = 64;

  /// The tallest the sheet may be: the screen less the status bar and keyboard.
  double _full = 0;

  bool _dragged = false;
  bool _atFull = false;

  M3SheetRoute<Object?> get _route => widget._route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final top = MediaQuery.viewPaddingOf(context).top;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final wasPartial = _spring != null && _offset.target == _partial;
    _full = math.max(0, size.height - top - keyboard);
    if (_route.expandable) {
      _partial = math.max(0, _full - size.height * _route.initialFraction);
    } else if (_route.folds) {
      _measureSoon();
    }
    if (_spring == null) {
      _spring = M3Spring(
          vsync: this, value: _partial, tolerance: M3Spring.pixels)
        ..addListener(_route.node.changed);
      _atFull = _partial == 0;
    } else if (wasPartial) {
      _offset.jumpTo(_partial);
    }
  }

  void _measureSoon() {
    if (!_route.folds || _measuring) return;
    _measuring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  /// Where a folded sheet rests: what is above the fold, and no more.
  void _measure() {
    _measuring = false;
    if (!mounted) return;
    final mark = _fold?.findRenderObject() as RenderBox?;
    final box = _box.currentContext?.findRenderObject() as RenderBox?;
    var partial = 0.0;
    // A screen reader gets it whole.
    if (mark != null &&
        box != null &&
        !MediaQuery.accessibleNavigationOf(context)) {
      final scrolled = _scroll.hasClients ? _scroll.position.pixels : 0.0;
      final above =
          mark.localToGlobal(Offset.zero, ancestor: box).dy + scrolled;
      final hidden = box.size.height -
          (above + _BarCover._fade + MediaQuery.paddingOf(context).bottom);
      if (hidden >= _worthFolding) partial = hidden;
    }
    if (_measured && (partial - _partial).abs() < 0.5) return;
    final atRest = !_measured || (_partial > 0 && _offset.target == _partial);
    setState(() {
      _measured = true;
      _partial = partial;
      if (atRest) _offset.jumpTo(partial);
      _atFull = _offset.target == 0;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _spring?.dispose();
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) =>
      !backEvent.isButtonEvent &&
      ownsBackGesture(_route) &&
      _route.popDisposition != RoutePopDisposition.doNotPop;

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (_route.isCurrent && !M3Motion.of(context).reduced) {
      _route._peek(backEvent.progress);
    }
  }

  @override
  void handleCancelBackGesture() => _route._unpeek();

  @override
  void handleCommitBackGesture() {
    if (_route.isCurrent) Navigator.of(context).pop();
  }

  double get _hidden => _route.expandable
      ? _full
      : (_box.currentContext?.size?.height ?? _full);

  /// Moves the sheet with a finger, [delta] downwards. Returns what it could
  /// not use.
  double _dragBy(double delta) {
    final next = _offset.value + delta;
    final held =
        next.clamp(0.0, _route.isDismissible ? _hidden : _partial);
    if (held != _offset.value) _dragged = true;
    _offset.jumpTo(held);
    return next - held;
  }

  /// Picks the stop a drag that ended at [velocity] downwards goes to.
  void _settle(double velocity) {
    _dragged = false;
    if (!_route.isCurrent) return;
    final at = _offset.value;
    final hidden = _hidden;
    final stops = [
      0.0,
      if (_partial > 0) _partial,
      if (_route.isDismissible) hidden,
    ];
    final double stop;
    if (velocity.abs() >= _flickVelocity) {
      stop = velocity > 0
          ? stops.firstWhere((s) => s > at + 0.5, orElse: () => stops.last)
          : stops.lastWhere((s) => s < at - 0.5, orElse: () => stops.first);
    } else {
      final ahead = at + velocity * _glance;
      stop = stops
          .reduce((a, b) => (a - ahead).abs() <= (b - ahead).abs() ? a : b);
    }
    if (_route.isDismissible && stop == hidden) {
      _route._fling = hidden - at > 1 ? -velocity / (hidden - at) : 0;
      Navigator.of(context).pop();
    } else {
      _moveTo(stop, velocity);
    }
  }

  void _moveTo(double stop, [double velocity = 0]) {
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _offset.jumpTo(stop);
    } else {
      _offset.animateTo(stop, motion.spatialDefault, velocity: velocity);
    }
    final full = stop == 0;
    if (full != _atFull) setState(() => _atFull = full);
  }

  void _tapHandle() {
    if (_partial > 0 && !_atFull) {
      _moveTo(0);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final top = media.viewPadding.top;
    final expandable = _route.expandable;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _handle(colors),
        Flexible(
          fit: expandable ? FlexFit.tight : FlexFit.loose,
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            removeBottom: true,
            child: Builder(
                builder: (context) => _route.builder(context, _scroll)),
          ),
        ),
      ],
    );

    final body = Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: _route.label,
      onDismiss:
          _route.isDismissible ? () => Navigator.of(context).pop() : null,
      child: GestureDetector(
        excludeFromSemantics: true,
        onVerticalDragUpdate: (details) => _dragBy(details.primaryDelta!),
        onVerticalDragEnd: (details) => _settle(details.primaryVelocity ?? 0),
        onVerticalDragCancel: () {
          if (_dragged) _settle(0);
        },
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: EdgeInsets.only(bottom: media.padding.bottom),
            child: content,
          ),
        ),
      ),
    );

    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 640, maxHeight: _full),
          child: AnimatedBuilder(
            animation: Listenable.merge([_route.animation, _offset]),
            child: SizedBox(
              key: _box,
              width: double.infinity,
              height: expandable ? _full : null,
              child: body,
            ),
            builder: (context, child) {
              final arrived = _route.folds && !_measured
                  ? 0.0
                  : _route.animation!.value.clamp(0.0, 1.0);
              final sink =
                  arrived * _offset.value + (1 - arrived) * _full;
              // The last stretch to the top: the surface covers the status bar
              // and its corners square off.
              final above = expandable ? math.max(0.0, top - sink) : 0.0;
              final round = expandable
                  ? (sink / math.max(top, M3Corners.extraLarge))
                      .clamp(0.0, 1.0)
                  : 1.0;
              return FractionalTranslation(
                translation: Offset(0, 1 - arrived),
                child: Transform.translate(
                  offset: Offset(0, arrived * _offset.value),
                  child: SheetStepBack(
                    node: _route.node,
                    radius: M3Corners.extraLarge * round,
                    shade: colors.scrim,
                    edge: colors.shadow,
                    still: M3Motion.of(context).reduced,
                    restOffset: _partial,
                    floorInset: media.viewInsets.bottom,
                    above: above,
                    below: _tail,
                    child: CustomPaint(
                      key: M3Sheet.surfaceKey,
                      painter: _Surface(
                        color: colors.surfaceContainerLow,
                        radius: M3Corners.extraLarge * round,
                        above: above,
                        below: _tail,
                      ),
                      // Half open, the list runs on below the screen. It must
                      // not run through the system's buttons on its way.
                      foregroundPainter: (expandable || _partial > 0) &&
                              sink > 0
                          ? _BarCover(
                              color: colors.surfaceContainerLow,
                              bar: media.padding.bottom,
                              below: sink,
                            )
                          : null,
                      child: child,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _handle(ColorScheme colors) {
    final grows = _partial > 0 && !_atFull;
    final grip = SizedBox(
      width: 64,
      height: 48,
      child: Center(
        child: SizedBox(
          width: 32,
          height: 4,
          child: DecoratedBox(
            decoration: ShapeDecoration(
                color: colors.onSurfaceVariant, shape: const StadiumBorder()),
          ),
        ),
      ),
    );
    if (!grows && !_route.isDismissible) {
      return KeyedSubtree(key: M3Sheet.handleKey, child: grip);
    }
    return M3Press(
      key: M3Sheet.handleKey,
      onTap: _tapHandle,
      semanticLabel: grows ? 'Expand sheet' : 'Close sheet',
      builder: (context, pressed, _) =>
          Transform.scale(scale: 1 + 0.2 * pressed, child: grip),
    );
  }
}

class _Surface extends CustomPainter {
  _Surface({
    required this.color,
    required this.radius,
    required this.above,
    required this.below,
  });

  final Color color;
  final double radius;
  final double above;
  final double below;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromLTRBAndCorners(
        0,
        -above,
        size.width,
        size.height + below,
        topLeft: Radius.circular(radius),
        topRight: Radius.circular(radius),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Surface old) =>
      color != old.color ||
      radius != old.radius ||
      above != old.above ||
      below != old.below;
}

/// The sheet's colour over the strip the system bar takes, with a short fade
/// above it.
class _BarCover extends CustomPainter {
  _BarCover({required this.color, required this.bar, required this.below});

  static const double _fade = 16;

  final Color color;
  final double bar;

  /// How much of the sheet is off the bottom of the screen.
  final double below;

  @override
  void paint(Canvas canvas, Size size) {
    if (bar <= 0) return;
    final bottom = size.height - below;
    final top = bottom - bar;
    if (top - _fade < 0) return;
    final fade = Rect.fromLTRB(0, top - _fade, size.width, top);
    canvas
      ..drawRect(
        fade,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color.withValues(alpha: 0), color],
          ).createShader(fade),
      )
      ..drawRect(Rect.fromLTRB(0, top, size.width, bottom),
          Paint()..color = color);
  }

  @override
  bool shouldRepaint(_BarCover old) =>
      color != old.color || bar != old.bar || below != old.below;
}

/// Hands drags to the sheet first: it grows before the list scrolls, and
/// shrinks once the list is back at its top.
class _SheetScrollController extends ScrollController {
  _SheetScrollController(this.sheet);

  final _M3SheetState sheet;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics,
          ScrollContext context, ScrollPosition? oldPosition) =>
      _SheetScrollPosition(
        sheet: sheet,
        physics: physics,
        context: context,
        oldPosition: oldPosition,
      );
}

class _SheetScrollPosition extends ScrollPositionWithSingleContext {
  _SheetScrollPosition({
    required this.sheet,
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  final _M3SheetState sheet;

  @override
  void applyUserOffset(double delta) {
    if (delta < 0 && sheet._offset.value > 0) {
      final rest = sheet._dragBy(delta);
      if (rest < 0) super.applyUserOffset(rest);
    } else if (delta > 0) {
      final toTop = math.max(0.0, pixels - minScrollExtent);
      if (delta <= toTop) {
        super.applyUserOffset(delta);
      } else {
        if (toTop > 0) super.applyUserOffset(toTop);
        sheet._dragBy(delta - toTop);
      }
    } else {
      super.applyUserOffset(delta);
    }
  }

  @override
  void goBallistic(double velocity) {
    // A flick up at the top goes on into the list.
    if (sheet._dragged && !(sheet._offset.value == 0 && velocity > 0)) {
      sheet._settle(-velocity);
      super.goBallistic(0);
    } else {
      sheet._dragged = false;
      super.goBallistic(velocity);
    }
  }
}
