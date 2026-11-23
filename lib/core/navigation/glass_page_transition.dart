import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';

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
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;

    final backdrop = backdropBuilder;
    final wantsBackdrop =
        backdrop != null && route.settings.arguments is TransparentAtRest;

    return _GlassPageTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      textDirection: Directionality.of(context),
      backdrop: wantsBackdrop ? backdrop(context) : null,
      child: child,
    );
  }
}

class _GlassPageTransition extends StatefulWidget {
  const _GlassPageTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.textDirection,
    required this.backdrop,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final TextDirection textDirection;
  final Widget? backdrop;
  final Widget child;

  @override
  State<_GlassPageTransition> createState() => _GlassPageTransitionState();
}

class _GlassPageTransitionState extends State<_GlassPageTransition> {
  late CurvedAnimation _primary;
  late CurvedAnimation _secondary;

  static final Animatable<Offset> _enter =
      Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero);
  static final Animatable<Offset> _cover = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-GlassPageTransitionsBuilder.parallax, 0),
  );

  // Forward uses the curve; reverse uses it flipped, so the page leaves along
  // the path it arrived on instead of replaying the curve's slow tail first.
  CurvedAnimation _curved(Animation<double> parent) => CurvedAnimation(
        parent: parent,
        curve: Motion.pageCurve,
        reverseCurve: Motion.pageCurve.flipped,
      );

  @override
  void initState() {
    super.initState();
    _primary = _curved(widget.animation);
    _secondary = _curved(widget.secondaryAnimation);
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
    _primary.dispose();
    _secondary.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
