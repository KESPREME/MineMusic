import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/services.dart' show PredictiveBackEvent;

import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';

/// A card that grows into the page it opens, and the page shrinks back into it.
///
/// Wrap the part that turns into the page, usually the picture, and open with
/// [M3OpenState.open] from the [builder]'s callback:
///
/// ```dart
/// M3Open(
///   page: (_) => AlbumPage(...),
///   picture: (_) => cover,
///   builder: (context, open) => M3Press(onTap: open, ...),
/// )
/// ```
class M3Open extends StatefulWidget {
  const M3Open({
    super.key,
    required this.page,
    required this.builder,
    this.picture,
    this.corner = M3Corners.large,
  });

  final WidgetBuilder page;
  final Widget Function(BuildContext context, VoidCallback open) builder;

  /// What the card shows, to fill any size, from the same cache entry. It fades
  /// into the page on the way. Without it the container is a plain surface.
  final WidgetBuilder? picture;

  /// The card's corner radius.
  final double corner;

  @override
  State<M3Open> createState() => M3OpenState();
}

class M3OpenState extends State<M3Open> {
  Rect? _last;

  /// Where the card is, in [navigator]. The last place known once it has gone.
  Rect? _rect(NavigatorState navigator) {
    if (!mounted) return _last;
    final box = context.findRenderObject();
    final page = navigator.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return _last;
    return _last = MatrixUtils.transformRect(
        box.getTransformTo(page), Offset.zero & box.size);
  }

  Future<T?> open<T>() {
    final navigator = Navigator.of(context);
    _rect(navigator);
    return navigator.push<T>(M3OpenRoute<T>(
      builder: widget.page,
      from: () => _rect(navigator),
      picture: widget.picture,
      corner: widget.corner,
      motion: M3Motion.of(context),
    ));
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, open);
}

/// The way between a card and its page. Everything follows from the progress
/// alone, so a back gesture can hold it anywhere.
class M3OpenRoute<T> extends PageRoute<T> {
  M3OpenRoute({
    required this.builder,
    required this.from,
    required this.motion,
    this.picture,
    this.corner = M3Corners.large,
    super.settings,
  });

  final WidgetBuilder builder;

  /// The card's place now; null grows the page from the middle.
  final Rect? Function() from;
  final WidgetBuilder? picture;
  final double corner;
  final M3Motion motion;

  /// How far a back gesture alone takes it.
  static const double _gesture = .35;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => M3Motion.pictureIn;

  @override
  Simulation createSimulation({required bool forward}) => _Arrival(
        motion.reduced ? motion.effectsDefault : motion.spatialDefault,
        controller?.value ?? (forward ? 0 : 1),
        forward ? 1 : 0,
        controller?.velocity ?? 0,
      );

  // The page under it stands still: the container covers it.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  void handleStartBackGesture({double progress = 0}) =>
      super.handleStartBackGesture(progress: 1 - (1 - progress) * _gesture);

  @override
  void handleUpdateBackGestureProgress({required double progress}) =>
      super.handleUpdateBackGestureProgress(
          progress: 1 - (1 - progress) * _gesture);

  @override
  void handleCommitBackGesture() {
    final navigator = this.navigator;
    // From where the finger left it.
    if (isCurrent) navigator?.pop();
    navigator?.didStopUserGesture();
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: builder(context),
      );

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      _BackGesture(
        route: this,
        child: motion.reduced
            ? FadeTransition(opacity: animation, child: child)
            : AnimatedBuilder(
                animation: animation,
                child: RepaintBoundary(child: child),
                builder: (context, child) => _way(context, animation, child!),
              ),
      );

  Widget _way(BuildContext context, Animation<double> animation, Widget child) {
    final t = animation.value;
    final open = animation.isCompleted;
    final size = MediaQuery.sizeOf(context);
    final place = open ? null : from();
    final start = place ??
        Rect.fromCenter(
            center: size.center(Offset.zero),
            width: size.width * .8,
            height: size.height * .8);
    final frame = M3OpenFrame.at(t, from: start, page: size, corner: corner);
    final scale = frame.container.width / size.width;
    final surface = Theme.of(context).colorScheme.surface;
    final picture = this.picture;

    // The same tree at rest, so that the page keeps its state.
    return ClipRRect(
      clipper: _Clip(RRect.fromRectAndRadius(
          frame.container, Radius.circular(frame.corner))),
      clipBehavior: open ? Clip.none : Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!open) ...[
            // Without a picture the card dissolves into the page's colour.
            ColoredBox(
                color: surface.withValues(
                    alpha: picture == null ? frame.ground : 1)),
            if (picture != null)
              Positioned.fromRect(
                rect: Rect.fromLTWH(
                  frame.container.left,
                  frame.container.top,
                  frame.container.width,
                  lerpDouble(start.height, size.width, t)!,
                ),
                child: ExcludeSemantics(child: Builder(builder: picture)),
              ),
          ],
          Opacity(
            opacity: frame.page,
            child: Transform(
              transform: Matrix4.translationValues(
                  frame.container.left, frame.container.top, 0)
                ..scaleByDouble(scale, scale, 1, 1),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

/// Where the container is at one moment of the way.
@immutable
class M3OpenFrame {
  const M3OpenFrame({
    required this.container,
    required this.corner,
    required this.page,
    required this.ground,
  });

  factory M3OpenFrame.at(
    double t, {
    required Rect from,
    required Size page,
    required double corner,
  }) {
    double span(double begin, double end) =>
        ((t - begin) / (end - begin)).clamp(0.0, 1.0);
    return M3OpenFrame(
      container: Rect.lerp(from, Offset.zero & page, t)!,
      corner:
          lerpDouble(corner, M3Corners.extraLarge, t)! * (1 - span(.9, 1)),
      // Quick, so that the two pictures are hardly seen as two.
      page: span(.1, .4),
      ground: span(0, .15),
    );
  }

  final Rect container;
  final double corner;

  /// How much of the page shows.
  final double page;

  /// How much of the container's own colour does.
  final double ground;
}

class _Clip extends CustomClipper<RRect> {
  const _Clip(this.shape);

  final RRect shape;

  @override
  RRect getClip(Size size) => shape;

  @override
  bool shouldReclip(_Clip old) => shape != old.shape;
}

/// A spring that stops where it first arrives: a page has nothing beyond its
/// ends to show.
class _Arrival extends Simulation {
  _Arrival(SpringDescription spring, this._from, this._to, double velocity)
      : _spring = SpringSimulation(spring, _from, _to, velocity);

  final SpringSimulation _spring;
  final double _from;
  final double _to;

  bool _there(double x) =>
      _from == _to || (x - _to) * (_from - _to) <= 0 || (x - _to).abs() < .001;

  @override
  double x(double time) {
    final x = _spring.x(time);
    return _there(x) ? _to : x;
  }

  @override
  double dx(double time) => _there(_spring.x(time)) ? 0 : _spring.dx(time);

  @override
  bool isDone(double time) => _there(_spring.x(time)) || _spring.isDone(time);
}

/// Hands Android's back gesture to the route.
class _BackGesture extends StatefulWidget {
  const _BackGesture({required this.route, required this.child});

  final PageRoute<dynamic> route;
  final Widget child;

  @override
  State<_BackGesture> createState() => _BackGestureState();
}

class _BackGestureState extends State<_BackGesture>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final route = widget.route;
    if (backEvent.isButtonEvent ||
        !route.isCurrent ||
        !route.popGestureEnabled) {
      return false;
    }
    route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      widget.route
          .handleUpdateBackGestureProgress(progress: 1 - backEvent.progress);

  @override
  void handleCancelBackGesture() => widget.route.handleCancelBackGesture();

  @override
  void handleCommitBackGesture() => widget.route.handleCommitBackGesture();

  @override
  Widget build(BuildContext context) => widget.child;
}
