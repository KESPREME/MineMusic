import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/tokens/motion.dart';
import 'back_gesture.dart';

/// Marks a pushed page that is transparent at rest, so it shows the shell's
/// ambient backdrop through itself. Pass it as the route's arguments:
///
/// ```dart
/// MaterialPageRoute(
///   settings: const RouteSettings(arguments: TransparentAtRest()),
///   builder: ...,
/// )
/// ```
///
/// While the page slides, [GlassPageTransitionsBuilder] draws that backdrop
/// behind it, inside the sliding layer, so the page below does not show
/// through. An opaque page needs no marker and pays nothing. Only for routes on
/// the shell's navigator: the backdrop is what sits behind them at rest.
class TransparentAtRest {
  const TransparentAtRest();
}

/// Horizontal slide with parallax for glass-theme page routes.
///
/// The incoming page travels from the right edge over [Motion.page]; the page it
/// covers drifts a quarter of the width to the left on the same curve. Popping
/// reverses it over the shorter [Motion.pageExit].
///
/// Transform only: no [FadeTransition], no [Opacity], no colour box. The
/// default Android builder (FadeForwards) fades both pages, which turns every
/// glass lens on them flat (CONTEXT invariant 17), and paints the theme's
/// surface colour behind the page it covers, so a page that is transparent over
/// the shell's ambient wash went black for the length of the transition.
///
/// The pages below move with the transition animation of the page above, not
/// with their own, so nothing here depends on which page is on top.
///
/// Reduced motion: no slide and a zero-length route. The page is simply there,
/// the same end state without a transition.
///
/// Android's system back swipe (predictive back) scrubs the same slide: the
/// framework's own builder is what registers the observer that receives that
/// gesture, so this one does too. The finger is the curve while it is down
/// (linear, 1:1), and the route finishes the pop or the snap-back from where
/// the finger left it.
class GlassPageTransitionsBuilder extends PageTransitionsBuilder {
  const GlassPageTransitionsBuilder({this.backdropBuilder});

  /// What is behind a [TransparentAtRest] page when it is at rest. Null draws
  /// nothing.
  final WidgetBuilder? backdropBuilder;

  /// How far the covered page drifts, as a fraction of its width.
  static const double parallax = 0.25;

  // The route reads these once, when it is pushed or popped, and they have no
  // context. Reduced motion is read from the same place MediaQuery reads it.
  static bool get _reduceMotion => WidgetsBinding
      .instance.platformDispatcher.accessibilityFeatures.disableAnimations;

  @override
  Duration get transitionDuration =>
      _reduceMotion ? Duration.zero : Motion.page;

  @override
  Duration get reverseTransitionDuration =>
      _reduceMotion ? Duration.zero : Motion.pageExit;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final backdrop = backdropBuilder;
    final wantsBackdrop = !reduceMotion &&
        backdrop != null &&
        route.settings.arguments is TransparentAtRest;

    // Under reduced motion the wrapper stays (it carries the back gesture, so
    // the swipe still pops the page) and draws nothing.
    return _GlassPageTransition(
      route: route,
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      textDirection: Directionality.of(context),
      reduceMotion: reduceMotion,
      backdrop: wantsBackdrop ? backdrop(context) : null,
      child: child,
    );
  }
}

class _GlassPageTransition extends StatefulWidget {
  const _GlassPageTransition({
    required this.route,
    required this.animation,
    required this.secondaryAnimation,
    required this.textDirection,
    required this.reduceMotion,
    required this.backdrop,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final TextDirection textDirection;
  final bool reduceMotion;
  final Widget? backdrop;
  final Widget child;

  @override
  State<_GlassPageTransition> createState() => _GlassPageTransitionState();
}

/// [curve], except while a system back gesture drives the route: then the
/// value passes straight through. The finger is the curve (1:1), and the run
/// out after release continues from where the finger left, with no step.
class _FingerCurve extends Curve {
  const _FingerCurve(this.curve, this.followsFinger);

  final Curve curve;
  final ValueGetter<bool> followsFinger;

  @override
  double transformInternal(double t) =>
      followsFinger() ? t : curve.transform(t);
}

class _GlassPageTransitionState extends State<_GlassPageTransition>
    with WidgetsBindingObserver {
  late CurvedAnimation _primary;
  late CurvedAnimation _secondary;

  static final Animatable<Offset> _enter =
      Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero);
  static final Animatable<Offset> _cover = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-GlassPageTransitionsBuilder.parallax, 0),
  );

  // Navigator-wide, so the page below reads the same answer as the page above.
  // True from the first back-gesture event until the route has finished the pop
  // or the snap-back that follows the release.
  bool _isGestureDriven() =>
      widget.route.navigator?.userGestureInProgress ?? false;

  // Forward uses the curve; reverse uses it flipped, so the page leaves along
  // the path it arrived on instead of replaying the curve's slow tail first.
  CurvedAnimation _curved(Animation<double> parent) => CurvedAnimation(
        parent: parent,
        curve: _FingerCurve(Motion.pageCurve, _isGestureDriven),
        reverseCurve: _FingerCurve(Motion.pageCurve.flipped, _isGestureDriven),
      );

  @override
  void initState() {
    super.initState();
    _primary = _curved(widget.animation);
    _secondary = _curved(widget.secondaryAnimation);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(_GlassPageTransition old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation) {
      _primary.dispose();
      _primary = _curved(widget.animation);
    }
    if (old.secondaryAnimation != widget.secondaryAnimation) {
      _secondary.dispose();
      _secondary = _curved(widget.secondaryAnimation);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _primary.dispose();
    _secondary.dispose();
    super.dispose();
  }

  // Begin system back gesture. The same calls the framework's predictive back
  // builder makes: they drive the route's own controller, which the slides
  // below already follow.

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    final route = widget.route;
    if (backEvent.isButtonEvent ||
        !ownsBackGesture(route) ||
        !route.popGestureEnabled) {
      return false;
    }
    route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    widget.route
        .handleUpdateBackGestureProgress(progress: 1 - backEvent.progress);
  }

  @override
  void handleCancelBackGesture() => widget.route.handleCancelBackGesture();

  // The route's own commit pops, then restarts its controller from full (the
  // framework's builder draws the rest of the pop itself, so it can afford
  // that). Here the slide IS the controller, so that restart would throw the
  // page back to rest and slide it out from there. Pop, and let the controller
  // run on from where the finger left it.
  @override
  void handleCommitBackGesture() {
    final route = widget.route;
    final navigator = route.navigator;
    if (navigator == null) return;
    if (route.isCurrent) navigator.pop();

    // Keep the gesture flag up until the pop has run out, as the route does:
    // it is what holds the slides linear until then.
    final animation = widget.animation;
    if (animation.isAnimating) {
      late final AnimationStatusListener done;
      done = (AnimationStatus status) {
        animation.removeStatusListener(done);
        navigator.didStopUserGesture();
      };
      animation.addStatusListener(done);
    } else {
      navigator.didStopUserGesture();
    }
  }

  // End system back gesture.

  @override
  Widget build(BuildContext context) {
    if (widget.reduceMotion) return widget.child;

    Widget page = widget.child;
    final backdrop = widget.backdrop;
    if (backdrop != null) {
      // The page stays at the same place in the tree for the life of the route;
      // only the layer under it comes and goes.
      page = Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: widget.animation,
              builder: (context, _) =>
                  widget.animation.isCompleted ? const SizedBox.shrink() : backdrop,
            ),
          ),
          page,
        ],
      );
    }
    return SlideTransition(
      position: _secondary.drive(_cover),
      textDirection: widget.textDirection,
      child: SlideTransition(
        position: _primary.drive(_enter),
        textDirection: widget.textDirection,
        child: page,
      ),
    );
  }
}
