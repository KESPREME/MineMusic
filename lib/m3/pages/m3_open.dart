import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/services.dart' show PredictiveBackEvent;

import '../../core/navigation/back_gesture.dart';
import '../../widgets/picture_flight.dart';
import '../motion/m3_spring.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';
import 'detail/m3_detail_art.dart' show M3CoverScope;

/// A tile that opens its page.
///
/// Where the page has a header picture ([PictureTarget]) the tile's picture
/// flies there, one picture all the way, the ground comes behind it and then
/// the rest of the page. A page without one grows out of the tile instead.
///
/// ```dart
/// M3Open(
///   page: (_) => AlbumPage(...),
///   picture: (_) => cover,
///   builder: (context, open) => M3Press(onTap: open, ...),
/// )
/// ```
///
/// Where the picture is only a part of the tile, mark it with [PictureTile].
class M3Open extends StatefulWidget {
  const M3Open({
    super.key,
    required this.page,
    required this.builder,
    this.picture,
    this.cover,
    this.caption,
    this.away,
    this.corner = M3Corners.large,
  });

  final WidgetBuilder page;
  final Widget Function(BuildContext context, VoidCallback open) builder;

  /// What the tile shows, to fill any size, from the same cache entry.
  final WidgetBuilder? picture;

  /// Where the picture comes from, if the page takes its colours from it. They
  /// are read as the finger comes down, so that the page has them from its
  /// first frame.
  final String? cover;

  /// What lies on the tile's picture, laid out over the whole of it. It leaves
  /// with the picture and is back as that lands.
  final WidgetBuilder? caption;

  /// Told whether the picture is away, where the tile's own caption stands
  /// outside of it ([PictureCaption]).
  final ValueNotifier<bool>? away;

  /// The picture's corner radius.
  final double corner;

  @override
  State<M3Open> createState() => M3OpenState();
}

class M3OpenState extends State<M3Open> {
  PictureSourceState? _source;

  /// The page is on its way or up: a second tap opens nothing.
  bool _open = false;

  Future<T?> open<T>() async {
    final source = _source;
    if (_open || source == null) return null;
    final navigator = Navigator.of(context);
    _open = true;
    try {
      return await navigator.push<T>(M3OpenRoute<T>(
        builder: widget.page,
        source: source,
        corner: widget.corner,
        motion: M3Motion.of(context),
        ground: Theme.of(context).colorScheme.surface,
        themes: InheritedTheme.capture(from: context, to: navigator.context),
      ));
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => PictureSource(
        picture: widget.picture,
        corner: widget.corner,
        caption: widget.caption,
        away: widget.away,
        onTouch: switch (widget.cover) {
          final url? when url.isNotEmpty => () => M3CoverScope.warm(url),
          _ => null,
        },
        builder: (context, source) {
          _source = source;
          return PictureWhole(
              source: source, child: widget.builder(context, open));
        },
      );
}

/// A cookie tile's outline opening out into the header's on the way.
final ShapeBorder? Function(double travel) m3FromCookie = () {
  final morph = M3Morph(
      M3Shapes.cookie9Sided, M3Polygon.roundedSquare(.001));
  return (double travel) => M3MorphBorder(morph, travel);
}();

/// The picture of a tile drawn by [M3ShapedArt] at [side], from the same
/// cache entry; null without one, and then nothing flies.
WidgetBuilder? m3ShapedPicture(ImageProvider? image, double side) =>
    image == null
        ? null
        : (context) => Image(
              image: ResizeImage(image,
                  width: (side * MediaQuery.devicePixelRatioOf(context))
                      .round()),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            );

/// How the page goes back.
enum M3Way {
  /// The picture flies back to its tile.
  picture,

  /// The page itself shrinks to the tile.
  box,

  /// The tile is gone: the page fades.
  fade,
}

/// The way between a tile and its page. Where things are follows from the
/// route's progress, so a back gesture can hold it anywhere.
class M3OpenRoute<T> extends PageRoute<T> {
  M3OpenRoute({
    required this.builder,
    required this.source,
    required this.motion,
    required this.ground,
    this.themes,
    this.corner = M3Corners.large,
    super.settings,
  });

  final WidgetBuilder builder;
  final PictureSourceState source;
  final M3Motion motion;

  /// The colour of the page the tile is on.
  final Color ground;

  /// The tile's themes, for the picture in flight.
  final CapturedThemes? themes;
  final double corner;

  late final M3PageFlight flight;

  /// The route's own progress. Its `animation` reads as complete for the one
  /// frame a new route is held off stage to be measured.
  AnimationController get progress => controller!;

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
  void install() {
    super.install();
    flight = M3PageFlight._(this, navigator!);
  }

  @override
  TickerFuture didPush() {
    final pushed = super.didPush();
    flight._arrive();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => flight._built = true);
    return pushed;
  }

  @override
  bool didPop(T? result) {
    flight._leave(controller!.value);
    return super.didPop(result);
  }

  @override
  void dispose() {
    flight.dispose();
    super.dispose();
  }

  @override
  Simulation createSimulation({required bool forward}) => _Arrival(
        motion.reduced ? motion.effectsDefault : motion.spatialDefault,
        controller?.value ?? (forward ? 0 : 1),
        forward ? 1 : 0,
        controller?.velocity ?? 0,
      );

  // The page under it stands still: this one covers it.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  void handleStartBackGesture({double progress = 0}) {
    flight._held = true;
    super.handleStartBackGesture(progress: 1 - (1 - progress) * _gesture);
    flight.changed();
  }

  @override
  void handleUpdateBackGestureProgress({required double progress}) {
    flight._held = true;
    super.handleUpdateBackGestureProgress(
        progress: 1 - (1 - progress) * _gesture);
  }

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
        child: PictureFlightScope(flight: flight, child: builder(context)),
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

  /// A rect of the screen, as the navigator sees it.
  Rect _within(Rect global) {
    final box = navigator?.context.findRenderObject();
    return box is RenderBox && box.attached
        ? global.shift(-box.localToGlobal(Offset.zero))
        : global;
  }

  Widget _way(BuildContext context, Animation<double> animation, Widget child) {
    final open = animation.isCompleted;
    final size = MediaQuery.sizeOf(context);
    final way = flight.way;
    // The picture is on its way, or about to be: the page stands where it is.
    final waits = flight._waits;
    final flies = (flight.carries || waits) && way == M3Way.picture && !flight._held;
    // Drawn smaller: with the finger, on its way into the tile, or left so
    // where the finger let go.
    final shrunkAt = open || way == M3Way.fade
        ? 1.0
        : (flies ? flight._leftAt : animation.value);
    final shrunk = shrunkAt < 1 && !open;
    M3OpenFrame? frame;
    Rect? tile;
    if (shrunk || (!flies && !open && way != M3Way.fade)) {
      final place = source.place()?.rect;
      tile = place == null ? null : _within(place);
      final start = tile ??
          Rect.fromCenter(
              center: size.center(Offset.zero),
              width: size.width * .8,
              height: size.height * .8);
      frame =
          M3OpenFrame.at(shrunkAt, from: start, page: size, corner: corner);
    }
    // A page that the picture does not go to grows out of the tile, its
    // picture crossing over into the page's.
    final box = !flies && !open && way != M3Way.fade;
    final picture = flight.carries ? null : source.picture;
    final surface = Theme.of(context).colorScheme.surface;
    final scale = frame == null ? 1.0 : frame.container.width / size.width;

    // The same tree at all times, so that the page keeps its state.
    return ClipRRect(
      clipper: _Clip(frame == null
          ? RRect.fromRectAndRadius(Offset.zero & size, Radius.zero)
          : RRect.fromRectAndRadius(
              flies ? _around(frame.container) : frame.container,
              Radius.circular(frame.corner))),
      clipBehavior: frame == null ? Clip.none : Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (box && frame != null) ...[
            // Without a picture the box dissolves into the page's colour.
            ColoredBox(
                color: surface.withValues(
                    alpha: picture == null ? frame.ground : 1)),
            if (picture != null && tile != null)
              Positioned.fromRect(
                rect: Rect.fromLTWH(
                  frame.container.left,
                  frame.container.top,
                  frame.container.width,
                  lerpDouble(tile.height, size.width, shrunkAt)!,
                ),
                child: ExcludeSemantics(child: Builder(builder: picture)),
              ),
          ],
          Opacity(
            opacity: waits
                ? 0
                : way == M3Way.fade
                ? animation.value.clamp(0.0, 1.0)
                : box && frame != null
                    ? frame.page
                    : 1,
            child: Transform(
              transform: frame == null
                  ? Matrix4.identity()
                  : (Matrix4.translationValues(
                      frame.container.left, frame.container.top, 0)
                    ..scaleByDouble(scale, scale, 1, 1)),
              child: child,
            ),
          ),
        ],
      ),
    );
  }

  /// [container], with room for the picture that has left it.
  Rect _around(Rect container) {
    final flying = flight.now()?.rect;
    return flying == null
        ? container
        : container.expandToInclude(_within(flying));
  }
}

/// A page's flight, on the springs of the scheme: the picture by the route's
/// progress, colour and opacity on effects springs of their own.
class M3PageFlight extends PictureFlight {
  M3PageFlight._(this._route, TickerProvider vsync)
      : super(source: _route.source, themes: _route.themes) {
    M3Spring spring() => M3Spring(vsync: vsync)..addListener(_advance);
    _dim = spring();
    _tone = spring();
    _fades = [for (var i = 0; i < 4; i++) spring()];
    _rises = [for (var i = 0; i < 4; i++) spring()];
    _progress
      ..addListener(_advance)
      ..addStatusListener(_status);
    source.flight = this;
  }

  /// How far a part rises into its place.
  static const double _rise = 12;

  final M3OpenRoute<dynamic> _route;

  late final AnimationController _progress = _route.progress;
  late final M3Spring _dim;
  late final M3Spring _tone;
  late final List<M3Spring> _fades;
  late final List<M3Spring> _rises;

  bool _held = false;
  bool _left = false;
  M3Way _wayBack = M3Way.picture;

  /// Where the route stood as it was popped: short of 1 when the finger or an
  /// unfinished flight had it.
  double _leftAt = 1;

  M3Way get way => _left ? _wayBack : M3Way.picture;

  /// The page has a header picture for the tile's to fly to.
  bool get carries =>
      !_route.motion.reduced && source.picture != null && target != null;

  /// The page has been laid out once, so a header picture would be known.
  bool _built = false;

  /// Until then the tile stays as it is, and the page out of sight.
  bool get _waits =>
      !_built &&
      !_route.motion.reduced &&
      source.picture != null &&
      target == null;

  /// The parts of the page follow the flight.
  bool get _staged => carries && way == M3Way.picture && !_held;

  @override
  bool get flying => _staged && !_progress.isCompleted;

  @override
  bool get landed => _progress.isCompleted;

  @override
  bool get tileAway =>
      carries &&
      way == M3Way.picture &&
      _progress.status != AnimationStatus.dismissed;

  @override
  double get travel =>
      (_progress.value / (_left ? _leftAt : 1)).clamp(0.0, 1.0);

  @override
  Color ground(Color page) => !_staged
      ? page
      : Color.lerp(_route.ground, page, _tone.value.clamp(0.0, 1.0))!
          .withValues(alpha: _dim.value.clamp(0.0, 1.0));

  @override
  (double, double) stage(int index) {
    if (!_staged) return (1, 0);
    // Glass's bar, should the theme change with the page open: it is no part of
    // this flight.
    if (index == kStageBar) return (1, 0);
    if (index == kStageGround) return (_dim.value.clamp(0.0, 1.0), 0);
    return (
      _fades[index].value.clamp(0.0, 1.0),
      index == kStageOverPicture ? 0 : _rise * (1 - _rises[index].value),
    );
  }

  void _arrive() {
    _to(_dim, 1, _route.motion.effectsDefault);
  }

  void _leave(double at) {
    // A gesture's end leaves the route short of the top; anything else is as
    // good as there.
    final held = _held;
    _held = false;
    _leftAt = held ? at.clamp(.01, 1.0) : 1;
    _wayBack = _choose();
    _left = true;
    final motion = _route.motion;
    _to(_tone, 0, motion.effectsDefault);
    for (var i = 0; i < _fades.length; i++) {
      _to(_fades[i], 0, motion.effectsFast);
      _to(_rises[i], 0, motion.spatialFast);
    }
    _advance();
  }

  M3Way _choose() {
    final place = source.alive ? source.place() : null;
    final navigator = _route.navigator?.context.findRenderObject();
    if (place == null || navigator is! RenderBox) return M3Way.fade;
    final screen = navigator.localToGlobal(Offset.zero) & navigator.size;
    if (!screen.overlaps(place.window.outerRect)) return M3Way.fade;
    final header = targetRect();
    if (header == null || header.height <= 0) return M3Way.box;
    final shows = header.intersect(screen).height / header.height;
    return shows >= .5 ? M3Way.picture : M3Way.box;
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed) _held = false;
    _advance();
  }

  static void _to(M3Spring spring, double target, SpringDescription way) {
    if (spring.target != target) spring.animateTo(target, way);
  }

  void _show(int index) {
    _to(_fades[index], 1, _route.motion.effectsDefault);
    _to(_rises[index], 1, _route.motion.spatialFast);
  }

  /// Each part sets off the next: the colour under way, the title near the
  /// end of it and once the list is gone from behind, what lies on the picture
  /// as it lands.
  void _advance() {
    if (!_left) {
      final at = travel;
      if (at >= .4) _to(_tone, 1, _route.motion.effectsSlow);
      if (at >= .85 && _dim.value >= .95) _show(kStageTitle);
      // Close enough to landing not to be seen moving over the picture, so
      // that a name on it comes before the buttons under it.
      if (at >= .96 && _dim.value >= .95) _show(kStageOverPicture);
      if (_fades[kStageTitle].value >= .3 &&
          _fades[kStageOverPicture].value >= .3) {
        _show(kStageButtons);
      }
      if (_fades[kStageButtons].value >= .3) _show(kStageRows);
    } else if (_fades.every((fade) => fade.value <= .2)) {
      // Details first: the ground lifts off the list once they are gone, so
      // that the two are never read through each other.
      _to(_dim, 0, _route.motion.effectsDefault);
    }
    changed();
  }

  @override
  void dispose() {
    _progress.removeListener(_advance);
    _progress.removeStatusListener(_status);
    source.flight = null;
    for (final spring in [_dim, _tone, ..._fades, ..._rises]) {
      spring.dispose();
    }
    super.dispose();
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
    double span(double begin, double end) => flightSpan(t, begin, end);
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
        !ownsBackGesture(route) ||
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
