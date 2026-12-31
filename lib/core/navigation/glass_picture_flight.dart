/// The glass theme's way from a tile to its page: the tile's picture flies to
/// the header, the list dims to the page's ground, the ground takes the
/// picture's colour and then the details follow. Back runs the same way, the
/// details first.
///
/// Everything is a function of the route's own progress, so an interrupted
/// page or a back swipe turns round from exactly where it is. No curve
/// overshoots (invariant 16), nothing fades above a glass lens (17) and only
/// paint changes while it moves (21).
library;

import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';
import '../../widgets/picture_flight.dart';

/// A page pushed with its tile's picture. It is a [MaterialPageRoute], so the
/// theme's own builder still carries the system back swipe (invariant 20); that
/// builder is only given a slide when the picture cannot go back.
class GlassPictureRoute<T> extends MaterialPageRoute<T> {
  GlassPictureRoute({
    required super.builder,
    required this.source,
    this.themes,
    super.settings,
  });

  final PictureSourceState source;

  /// The tile's themes, for the picture in flight.
  final CapturedThemes? themes;

  late final GlassPageFlight flight;

  /// What the theme's builder slides by: complete, so that the page stands
  /// still, unless it has to leave the old way.
  final ProxyAnimation _slide = ProxyAnimation(kAlwaysCompleteAnimation);

  /// The route's own progress, 0 on the list and 1 on the page.
  AnimationController get progress => controller!;

  @override
  Duration get transitionDuration =>
      flight.reduced ? Motion.fast : Motion.page;

  @override
  Duration get reverseTransitionDuration =>
      flight.reduced ? Motion.fast : Motion.pageExit;

  // With animations off the framework would run the short fade in a
  // twentieth of its time.
  @override
  AnimationController createAnimationController() => flight.reduced
      ? AnimationController(
          duration: transitionDuration,
          reverseDuration: reverseTransitionDuration,
          animationBehavior: AnimationBehavior.preserve,
          vsync: navigator!,
        )
      : super.createAnimationController();

  @override
  void install() {
    // Before super: it reads the durations.
    flight = GlassPageFlight._(this);
    super.install();
    flight._follow(controller!);
  }

  // The list under it stands still and dims.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  bool didPop(T? result) {
    flight._turn();
    final popped = super.didPop(result);
    if (flight._slides) _slide.parent = controller;
    return popped;
  }

  @override
  void handleStartBackGesture({double progress = 0}) {
    flight._turn();
    if (flight._slides) _slide.parent = controller;
    super.handleStartBackGesture(progress: progress);
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      PictureFlightScope(
        flight: flight,
        child: super.buildPage(context, animation, secondaryAnimation),
      );

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation, Widget child) =>
      super.buildTransitions(context, _slide, secondaryAnimation, child);

  @override
  void dispose() {
    flight.dispose();
    super.dispose();
  }
}

/// The values of one glass flight.
class GlassPageFlight extends PictureFlight {
  GlassPageFlight._(this._route)
      : reduced = WidgetsBinding.instance.platformDispatcher
            .accessibilityFeatures.disableAnimations,
        super(source: _route.source, themes: _route.themes) {
    source.flight = this;
  }

  /// How far a part rises into its place, and the bar comes down.
  static const double _rise = 12;
  static const double _drop = 120;

  final GlassPictureRoute<dynamic> _route;

  /// Read once: nothing flies, and the page fades in shortly.
  final bool reduced;

  AnimationController? _progress;

  /// The picture cannot go back, so the page leaves as other pages do.
  bool _slides = false;

  void _follow(AnimationController progress) {
    _progress = progress
      ..addListener(changed)
      ..addStatusListener(_status);
  }

  void _status(AnimationStatus status) {
    // A back swipe that was let go: the page is whole again.
    if (status == AnimationStatus.completed && _slides) {
      _slides = false;
      _route._slide.parent = kAlwaysCompleteAnimation;
    }
    changed();
  }

  /// Back begins: from here the picture either flies home or the page slides.
  void _turn() {
    if (!landed) return;
    _slides = !reduced && !_canReturn();
    changed();
  }

  bool _canReturn() {
    final place = source.alive ? source.place() : null;
    final navigator = _route.navigator?.context.findRenderObject();
    final header = targetRect();
    if (place == null || header == null || header.height <= 0) return false;
    if (navigator is! RenderBox) return false;
    final screen = navigator.localToGlobal(Offset.zero) & navigator.size;
    return screen.overlaps(place.window.outerRect) &&
        header.intersect(screen).height / header.height >= .5;
  }

  double get _at => _progress?.value ?? 0;

  /// Not the route's `animation`: that reads as complete for the one frame a
  /// new route is held off stage to be measured.
  @override
  bool get landed => _progress?.isCompleted ?? false;

  bool get _carries => !reduced && !_slides && source.picture != null;

  @override
  bool get flying => _carries && target != null && !landed;

  @override
  bool get tileAway =>
      _carries && target != null && !(_progress?.isDismissed ?? true);

  double _between(double begin, double end) => flightSpan(_at, begin, end);

  // Gentle at both ends, so that it lands softly whichever way it goes.
  @override
  double get travel => Motion.drain.transform(_between(0, .6));

  @override
  Color ground(Color page) => landed || _slides
      ? page
      : page.withValues(alpha: reduced ? _at : _between(0, .35));

  @override
  (double, double) stage(int index) {
    if (landed || _slides) return (1, 0);
    if (reduced) return (index == kStageBar ? 1 : _at, 0);
    double risen(double shown) => _rise * (1 - Motion.enter.transform(shown));
    switch (index) {
      case kStageBar:
        return (1, -_drop * (1 - Motion.enter.transform(_between(.5, .85))));
      case kStageGround:
        // With the ground, so that the page is one colour from the start.
        return (_between(.15, .45), 0);
      case kStageOverPicture:
        // The shade is there before the words that need it.
        return (_between(.5, .78), 0);
      case kStageTitle || kStageButtons:
        final shown = _between(.55, .88);
        return (shown, risen(shown));
      default:
        final shown = _between(.68, 1);
        return (shown, risen(shown));
    }
  }

  @override
  void dispose() {
    _progress?.removeListener(changed);
    _progress?.removeStatusListener(_status);
    source.flight = null;
    super.dispose();
  }
}
