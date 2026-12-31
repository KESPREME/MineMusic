/// One picture that flies from the tile that was tapped to the header of the
/// page it opens, and back.
///
/// Both themes use this; each brings its own values. Everything here is read
/// while painting: during a flight neither the page nor the list under it is
/// built or laid out again.
///
/// * [PictureSource] is a tile. [PictureTile] marks its picture, if that is not
///   the whole of it.
/// * [PictureTarget] marks the header's picture on the page.
/// * [FlyingPicture] draws the one copy that travels.
/// * [PictureStage] holds back a part of the page until it is its turn.
library;

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A tile's picture as it stands on screen, in global coordinates.
typedef TilePlace = ({
  /// Where the picture is laid out, which may be more than shows of it.
  Rect rect,

  /// What shows of it, with its corners.
  RRect window,

  /// Its outline where that is no rounded box, filling any rect.
  ShapeBorder? Function(double travel)? shape,
});

// The parts of a page that wait their turn, for [PictureStage].

/// A bar that comes in from above, where its glass may not be faded.
const int kStageBar = -2;

/// The page's ground itself: it comes as the list under it goes.
const int kStageGround = -1;

/// What lies on the header's picture: its bar, its shade, a name.
const int kStageOverPicture = 0;
const int kStageTitle = 1;
const int kStageButtons = 2;
const int kStageRows = 3;

/// One flight, from the tap until the page is closed. Its values are read at
/// paint time; [changed] says they may be different.
abstract class PictureFlight extends ChangeNotifier {
  PictureFlight({required this.source, this.themes})
      : side = source.place()?.rect.longestSide ?? 0,
        tile = source.place()?.window.outerRect.size ?? Size.zero;

  /// The tile it started from.
  final PictureSourceState source;

  /// What the tile stood in, for a picture drawn from the theme.
  final CapturedThemes? themes;

  /// The tile's size at the tap. The copy is laid out at it, so that what
  /// stands in for a missing picture looks as it did.
  final double side;

  /// How much of the tile's picture showed at the tap: what its caption is
  /// laid out over.
  final Size tile;

  /// The header's picture, once the page has built one.
  RenderBox? target;
  BorderRadius targetCorners = BorderRadius.zero;

  /// Where the header holds a picture that is larger than its box.
  Alignment targetAlignment = Alignment.center;

  /// The sharper picture of the header. It shows once it is decoded.
  ImageProvider? get sharp => _sharp;
  ImageProvider? _sharp;

  /// The copy is travelling: the header and the tile paint nothing of theirs.
  bool get flying;

  /// How far along: 0 on the tile, 1 in the header.
  double get travel;

  /// The page has finished arriving.
  bool get landed;

  /// Whether the tile's own picture is away.
  bool get tileAway;

  /// How much of part [index] of the page shows, and how far below its place
  /// it stands.
  (double, double) stage(int index);

  /// What to paint behind a page whose own ground is [page].
  Color ground(Color page);

  /// The header's picture, in global coordinates; null until it is laid out.
  Rect? targetRect() {
    final box = target;
    if (box == null || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
  }

  /// Where the copy is now; null when there is nothing to draw it from.
  ({Rect rect, RRect window, ShapeBorder? shape, Alignment alignment})? now() {
    if (!flying) return null;
    final from = source.place();
    final to = targetRect();
    if (from == null || to == null) return null;
    final t = travel.clamp(0.0, 1.0);
    final end = targetCorners.toRRect(to);
    return (
      rect: Rect.lerp(from.rect, to, t)!,
      window: RRect.lerp(from.window, end, t)!,
      shape: from.shape?.call(t),
      alignment: Alignment.lerp(Alignment.center, targetAlignment, t)!,
    );
  }

  /// The header has moved on to another photo than the tile's: on the way back
  /// that one turns into the tile's.
  bool sharpIsAnother = false;

  /// How much of [sharp] lies over the tile's picture.
  double get sharpness =>
      sharpIsAnother ? flightSpan(travel, .1, .7) : 1;

  set sharp(ImageProvider? value) {
    if (value == _sharp) return;
    _sharp = value;
    // Said while the page is being built: the copy takes it after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => changed());
  }

  bool _disposed = false;

  void changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The flight of the page it is on.
class PictureFlightScope extends InheritedWidget {
  const PictureFlightScope(
      {super.key, required this.flight, required super.child});

  final PictureFlight flight;

  static PictureFlight? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PictureFlightScope>()
      ?.flight;

  @override
  bool updateShouldNotify(PictureFlightScope old) => flight != old.flight;
}

// ── The tile ────────────────────────────────────────────────────────────────

/// Something that opens a page with a picture from it.
class PictureSource extends StatefulWidget {
  const PictureSource({
    super.key,
    this.picture,
    this.corner = 0,
    this.caption,
    this.onTouch,
    this.away,
    required this.builder,
  });

  /// What the tile shows, to fill any size, from the same cache entry.
  final WidgetBuilder? picture;

  /// The corner radius of the picture, where no [PictureTile] says otherwise.
  final double corner;

  /// What lies on the picture, laid out over the whole of it. It fades as the
  /// picture leaves and is there again as it lands.
  final WidgetBuilder? caption;

  /// A finger has come down on the tile: it may be about to open.
  final VoidCallback? onTouch;

  /// Told whether the picture is away, for a [PictureCaption] that stands
  /// outside this widget. The caller disposes of it.
  final ValueNotifier<bool>? away;

  final Widget Function(BuildContext context, PictureSourceState source)
      builder;

  @override
  State<PictureSource> createState() => PictureSourceState();
}

class PictureSourceState extends State<PictureSource> {
  /// The part of the tile that is its picture, when it is not all of it.
  _PictureTileState? _tile;
  PictureFlight? _flight;
  TilePlace? _last;
  late WidgetBuilder? _picture = widget.picture;
  late WidgetBuilder? _caption = widget.caption;

  /// Kept once the tile has gone.
  WidgetBuilder? get picture => _picture;
  WidgetBuilder? get caption => _caption;

  @override
  void didUpdateWidget(PictureSource oldWidget) {
    super.didUpdateWidget(oldWidget);
    _picture = widget.picture;
    _caption = widget.caption;
  }

  /// The page this tile opens is [flight]'s; null when it has closed.
  set flight(PictureFlight? flight) {
    if (identical(flight, _flight)) return;
    _flight?.removeListener(_update);
    _flight = flight?..addListener(_update);
    _update();
  }

  PictureFlight? get flight => _flight;

  /// Whether the tile's picture is away, for the gate that hides it.
  final ValueNotifier<bool> away = ValueNotifier(false);

  void _update() {
    if (!mounted) return;
    away.value = _flight?.tileAway ?? false;
    widget.away?.value = away.value;
  }

  RenderBox? get _box {
    final of = (_tile ?? this) as State;
    if (!of.mounted) return null;
    final box = of.context.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  /// The tile is still there to go back to.
  bool get alive => mounted && _box != null;

  /// Where the picture is; the last place known once the tile has gone.
  TilePlace? place() {
    final box = _box;
    if (box == null) return _last;
    final rect = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    final corner = _tile?.widget.corner ?? widget.corner;
    final shown = _clipped(box, rect);
    return _last = (
      rect: rect,
      window: RRect.fromRectAndRadius(
          shown, Radius.circular(math.min(corner, shown.shortestSide / 2))),
      shape: _tile?.widget.shape,
    );
  }

  /// What of [rect] the lists and masks above leave to be seen.
  static Rect _clipped(RenderBox box, Rect rect) {
    var shown = rect;
    RenderObject child = box;
    while (child.parent != null) {
      final parent = child.parent!;
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null) {
        final on =
            MatrixUtils.transformRect(parent.getTransformTo(null), clip);
        if (shown.overlaps(on)) shown = shown.intersect(on);
      }
      child = parent;
    }
    return shown;
  }

  @override
  void dispose() {
    _flight?.removeListener(_update);
    _flight = null;
    away.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Source(
        state: this,
        child: Listener(
          onPointerDown:
              widget.onTouch == null ? null : (_) => widget.onTouch!(),
          child: Builder(builder: (context) => widget.builder(context, this)),
        ),
      );
}

class _Source extends InheritedWidget {
  const _Source({required this.state, required super.child});

  final PictureSourceState state;

  @override
  bool updateShouldNotify(_Source old) => state != old.state;
}

/// The picture within a tile. It paints nothing while the copy is away.
class PictureTile extends StatefulWidget {
  const PictureTile(
      {super.key, this.corner = 0, this.shape, required this.child});

  final double corner;

  /// The outline at a moment of the way, when it is no rounded box.
  final ShapeBorder? Function(double travel)? shape;

  final Widget child;

  @override
  State<PictureTile> createState() => _PictureTileState();
}

class _PictureTileState extends State<PictureTile> {
  PictureSourceState? _source;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source =
        context.dependOnInheritedWidgetOfExactType<_Source>()?.state;
    if (identical(source, _source)) return;
    if (_source?._tile == this) _source!._tile = null;
    _source = source?.._tile = this;
  }

  @override
  void dispose() {
    if (_source?._tile == this) _source!._tile = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    return source == null
        ? widget.child
        : _Gate(hidden: source.away, child: widget.child);
  }
}

/// A tile that is all picture: hidden as a whole while the copy is away, unless
/// a [PictureTile] inside it says which part that is.
class PictureWhole extends StatelessWidget {
  const PictureWhole({super.key, required this.source, required this.child});

  final PictureSourceState source;
  final Widget child;

  @override
  Widget build(BuildContext context) => _Gate(
      hidden: source.away, when: () => source._tile == null, child: child);
}

/// What lies on a tile's picture but is no part of the tile: hidden while the
/// picture is away, when the copy carries its own.
class PictureCaption extends StatelessWidget {
  const PictureCaption({super.key, required this.away, required this.child});

  final ValueNotifier<bool> away;
  final Widget child;

  @override
  Widget build(BuildContext context) => _Gate(hidden: away, child: child);
}

class _Gate extends SingleChildRenderObjectWidget {
  const _Gate({required this.hidden, this.when, super.child});

  final ValueNotifier<bool> hidden;
  final bool Function()? when;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGate(hidden, when);

  @override
  void updateRenderObject(BuildContext context, _RenderGate renderObject) =>
      renderObject
        ..hidden = hidden
        ..when = when;
}

class _RenderGate extends RenderProxyBox {
  _RenderGate(this._hidden, this.when);

  ValueNotifier<bool> _hidden;
  bool Function()? when;

  set hidden(ValueNotifier<bool> value) {
    if (identical(value, _hidden)) return;
    if (attached) _hidden.removeListener(markNeedsPaint);
    _hidden = value;
    if (attached) _hidden.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _hidden.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _hidden.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_hidden.value && (when?.call() ?? true)) return;
    super.paint(context, offset);
  }
}

// ── The header ──────────────────────────────────────────────────────────────

/// The picture of the page's header: where the copy lands.
class PictureTarget extends SingleChildRenderObjectWidget {
  const PictureTarget({
    super.key,
    this.corners = BorderRadius.zero,
    this.alignment = Alignment.center,
    this.sharp,
    this.another,
    super.child,
  });

  final BorderRadius corners;

  /// How the header places a picture that does not fill its box evenly.
  final Alignment alignment;

  /// The picture it shows in the end, for the copy to take on the way.
  final ImageProvider? sharp;

  /// The photo that has taken the place of the tile's since the page arrived,
  /// for the way back.
  final ImageProvider? another;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTarget(PictureFlightScope.maybeOf(context), corners, alignment)
        ..sharp = sharp
        ..another = another;

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderTarget)
      ..flight = PictureFlightScope.maybeOf(context)
      ..corners = corners
      ..alignment = alignment
      ..sharp = sharp
      ..another = another;
  }
}

class _RenderTarget extends RenderProxyBox {
  _RenderTarget(this._flight, this._corners, this._alignment);

  PictureFlight? _flight;
  BorderRadius _corners;
  Alignment _alignment;

  set alignment(Alignment value) {
    _alignment = value;
    if (identical(_flight?.target, this)) _flight!.targetAlignment = value;
  }

  set flight(PictureFlight? value) {
    if (identical(value, _flight)) return;
    _leave();
    _flight = value;
    if (attached) _enter();
    markNeedsPaint();
  }

  set corners(BorderRadius value) {
    _corners = value;
    if (identical(_flight?.target, this)) _flight!.targetCorners = value;
  }

  set sharp(ImageProvider? value) {
    if (value != null) _flight?.sharp = value;
  }

  set another(ImageProvider? value) {
    final flight = _flight;
    if (value == null || flight == null || !flight.landed) return;
    flight
      ..sharpIsAnother = true
      ..sharp = value;
  }

  void _enter() {
    _flight
      ?..target = this
      ..targetCorners = _corners
      ..targetAlignment = _alignment
      ..addListener(markNeedsPaint);
  }

  void _leave() {
    final flight = _flight;
    if (flight == null) return;
    flight.removeListener(markNeedsPaint);
    if (identical(flight.target, this)) flight.target = null;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _enter();
  }

  @override
  void detach() {
    _leave();
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_flight?.flying ?? false) return;
    super.paint(context, offset);
  }
}

// ── The copy ────────────────────────────────────────────────────────────────

/// The one picture on its way. Give it the whole of the page or of the screen.
/// It takes no touches.
class FlyingPicture extends StatelessWidget {
  const FlyingPicture(this.flight, {super.key});

  final PictureFlight flight;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ExcludeSemantics(
          child: ListenableBuilder(
            listenable: _Sharpened(flight),
            builder: (context, _) {
              final picture = flight.source.picture;
              if (picture == null) return const SizedBox.shrink();
              final sharp = flight.sharp;
              Widget child = Builder(builder: picture);
              child = flight.themes?.wrap(child) ?? child;
              final caption = flight.source.caption;
              final copy = _Flyer(
                flight: flight,
                child: RepaintBoundary(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      child,
                      if (sharp != null)
                        _Sharp(
                          flight: flight,
                          child: Image(
                            image: sharp,
                            fit: BoxFit.cover,
                            alignment: flight.targetAlignment,
                            gaplessPlayback: true,
                            excludeFromSemantics: true,
                            errorBuilder: (_, __, ___) =>
                                const SizedBox.shrink(),
                          ),
                        ),
                    ],
                  ),
                ),
              );
              if (caption == null) return copy;
              Widget over = Builder(builder: caption);
              over = flight.themes?.wrap(over) ?? over;
              return Stack(
                fit: StackFit.expand,
                children: [
                  copy,
                  _Caption(flight: flight, child: RepaintBoundary(child: over)),
                ],
              );
            },
          ),
        ),
      );
}

/// What lay on the tile's picture, at the foot of the copy.
class _Caption extends SingleChildRenderObjectWidget {
  const _Caption({required this.flight, super.child});

  final PictureFlight flight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCaption(flight);

  @override
  void updateRenderObject(BuildContext context, _RenderCaption renderObject) =>
      renderObject.flight = flight;
}

class _RenderCaption extends RenderProxyBox {
  _RenderCaption(this._flight);

  PictureFlight _flight;
  final _fade = LayerHandle<OpacityLayer>();

  set flight(PictureFlight value) {
    if (identical(value, _flight)) return;
    if (attached) _flight.removeListener(markNeedsPaint);
    _flight = value;
    if (attached) _flight.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _flight.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _flight.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() => child?.layout(BoxConstraints.tight(_flight.tile));

  @override
  void paint(PaintingContext context, Offset offset) {
    final now = _flight.now();
    final alpha =
        ((1 - flightSpan(_flight.travel, 0, .25)) * 255).round();
    if (child == null || now == null || alpha == 0) {
      _fade.layer = null;
      return;
    }
    final foot = globalToLocal(now.window.outerRect.bottomLeft);
    _fade.layer = context.pushOpacity(
        offset + foot - Offset(0, _flight.tile.height), alpha, super.paint,
        oldLayer: _fade.layer);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void dispose() {
    _fade.layer = null;
    super.dispose();
  }
}

/// The header's photo over the tile's, as much of it as the flight says.
class _Sharp extends SingleChildRenderObjectWidget {
  const _Sharp({required this.flight, super.child});

  final PictureFlight flight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSharp(flight);

  @override
  void updateRenderObject(BuildContext context, _RenderSharp renderObject) =>
      renderObject.flight = flight;
}

class _RenderSharp extends _RenderStage {
  _RenderSharp(PictureFlight flight) : super(flight, kStageOverPicture);

  @override
  (double, double) get _look => (_flight?.sharpness ?? 1, 0);
}

/// Tells its listeners only when the sharper picture changes, so that nothing
/// is built while the copy flies.
class _Sharpened extends Listenable {
  _Sharpened(this.flight);

  final PictureFlight flight;
  final Map<VoidCallback, VoidCallback> _wrapped = {};

  @override
  void addListener(VoidCallback listener) {
    var last = flight.sharp;
    void check() {
      if (flight.sharp == last) return;
      last = flight.sharp;
      listener();
    }

    _wrapped[listener] = check;
    flight.addListener(check);
  }

  @override
  void removeListener(VoidCallback listener) {
    final check = _wrapped.remove(listener);
    if (check != null) flight.removeListener(check);
  }
}

class _Flyer extends SingleChildRenderObjectWidget {
  const _Flyer({required this.flight, super.child});

  final PictureFlight flight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderFlyingPicture(flight);

  @override
  void updateRenderObject(
          BuildContext context, RenderFlyingPicture renderObject) =>
      renderObject.flight = flight;
}

/// Lays the picture out once, as a square, and moves, scales and cuts it: a
/// square box covers any rect the way the picture itself would.
class RenderFlyingPicture extends RenderProxyBox {
  RenderFlyingPicture(this._flight);

  PictureFlight _flight;

  final _clip = LayerHandle<ClipRRectLayer>();
  final _path = LayerHandle<ClipPathLayer>();
  final _move = LayerHandle<TransformLayer>();

  set flight(PictureFlight value) {
    if (identical(value, _flight)) return;
    if (attached) _flight.removeListener(markNeedsPaint);
    _flight = value;
    if (attached) _flight.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  /// Where the copy was painted last, in global coordinates; null when it was
  /// not.
  Rect? painted;

  /// The part of it that showed.
  RRect? window;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _flight.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _flight.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() {
    final side = _flight.side > 0 ? _flight.side : size.shortestSide;
    child?.layout(BoxConstraints.tight(Size.square(math.max(1, side))));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final now = child == null ? null : _flight.now();
    if (now == null) {
      painted = null;
      window = null;
      _clip.layer = null;
      _path.layer = null;
      _move.layer = null;
      return;
    }
    painted = now.rect;
    window = now.window;
    // From the screen to here.
    final back = Matrix4.tryInvert(getTransformTo(null)) ?? Matrix4.identity();
    final side = child!.size.width;
    final scale = now.rect.longestSide / side;
    final at = now.alignment
        .inscribe(Size.square(side * scale), now.rect)
        .topLeft;
    final place = back.clone()
      ..translateByDouble(at.dx, at.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
    final cut = MatrixUtils.transformRect(back, now.window.outerRect);
    final ratio = now.window.width <= 0 ? 1.0 : cut.width / now.window.width;
    Radius r(Radius radius) => radius * ratio;
    final outline = RRect.fromRectAndCorners(
      cut,
      topLeft: r(now.window.tlRadius),
      topRight: r(now.window.trRadius),
      bottomLeft: r(now.window.blRadius),
      bottomRight: r(now.window.brRadius),
    );

    void picture(PaintingContext context, Offset offset) {
      _move.layer = context.pushTransform(
          needsCompositing, offset, place, (context, offset) {
        context.paintChild(child!, offset);
      }, oldLayer: _move.layer);
    }

    _clip.layer = context.pushClipRRect(
        needsCompositing, offset, cut, outline, (context, offset) {
      final shape = now.shape;
      if (shape == null) {
        _path.layer = null;
        picture(context, offset);
      } else {
        final box = MatrixUtils.transformRect(back, now.rect);
        _path.layer = context.pushClipPath(needsCompositing, offset, box,
            shape.getOuterPath(box), picture,
            oldLayer: _path.layer);
      }
    }, oldLayer: _clip.layer);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void dispose() {
    _clip.layer = null;
    _path.layer = null;
    _move.layer = null;
    super.dispose();
  }
}

// ── The rest of the page ────────────────────────────────────────────────────

/// A part of the page that waits its turn: it fades and rises into place as
/// the flight says. Painted only; it is laid out and takes touches from the
/// moment one can see it. Without a flight it is just [child].
class PictureStage extends SingleChildRenderObjectWidget {
  const PictureStage(
      {super.key,
      required this.index,
      this.touchable = false,
      super.child});

  final int index;

  /// It takes taps from the start, as the way back must.
  final bool touchable;

  /// The same for a sliver.
  static Widget sliver({Key? key, required int index, required Widget child}) =>
      _SliverStage(key: key, index: index, child: child);

  /// Each of a scroll view's [list] held back with the rows. Without a flight
  /// the list is returned as it is. The keys keep slivers matched by their own
  /// kind as they come and go.
  static List<Widget> slivers(BuildContext context, List<Widget> list) {
    if (PictureFlightScope.maybeOf(context) == null) return list;
    final seen = <Type, int>{};
    return [
      for (final child in list)
        sliver(
          key: ValueKey<Object>(child.key ??
              (
                child.runtimeType,
                seen.update(child.runtimeType, (n) => n + 1, ifAbsent: () => 0)
              )),
          index: kStageRows,
          child: child,
        ),
    ];
  }

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStage(PictureFlightScope.maybeOf(context), index)
        ..always = touchable;

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderStage)
      ..always = touchable
      ..flight = PictureFlightScope.maybeOf(context)
      ..index = index;
  }
}

class _SliverStage extends SingleChildRenderObjectWidget {
  const _SliverStage({super.key, required this.index, super.child});

  final int index;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSliverStage(PictureFlightScope.maybeOf(context), index);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderSliverStage)
      ..flight = PictureFlightScope.maybeOf(context)
      ..index = index;
  }
}

mixin _Staged on RenderObject {
  bool get _fills;

  PictureFlight? _flight;
  int _index = 0;
  final _fade = LayerHandle<OpacityLayer>();

  set flight(PictureFlight? value) {
    if (identical(value, _flight)) return;
    if (attached) _flight?.removeListener(markNeedsPaint);
    _flight = value;
    if (attached) _flight?.addListener(markNeedsPaint);
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  /// How much of it shows, and how far below its place.
  (double, double) get _look => _flight?.stage(_index) ?? (1.0, 0.0);

  /// What cannot be seen yet cannot be tapped.
  bool get _touchable => always || _look.$1 >= .3;

  bool always = false;

  /// A fade is a layer of its own, and the clips above must know of it.
  @override
  bool get alwaysNeedsCompositing => _flight != null && _fills;

  set index(int value) {
    if (value == _index) return;
    _index = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _flight?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _flight?.removeListener(markNeedsPaint);
    super.detach();
  }

  void paintStaged(PaintingContext context, Offset offset,
      void Function(PaintingContext, Offset) child) {
    final (shown, rise) = _look;
    final alpha = (shown * 255).round().clamp(0, 255);
    final at = offset + Offset(0, rise);
    if (alpha == 0) {
      _fade.layer = null;
    } else if (alpha == 255) {
      _fade.layer = null;
      child(context, at);
    } else {
      _fade.layer =
          context.pushOpacity(at, alpha, child, oldLayer: _fade.layer);
    }
  }

  @override
  void dispose() {
    _fade.layer = null;
    super.dispose();
  }
}

class _RenderStage extends RenderProxyBox with _Staged {
  _RenderStage(PictureFlight? flight, int index) {
    _flight = flight;
    _index = index;
  }

  @override
  bool get _fills => child != null;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      _touchable && super.hitTest(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      paintStaged(context, offset, super.paint);
}

class _RenderSliverStage extends RenderProxySliver with _Staged {
  _RenderSliverStage(PictureFlight? flight, int index) {
    _flight = flight;
    _index = index;
  }

  @override
  bool get _fills => child != null;

  @override
  bool hitTest(SliverHitTestResult result,
          {required double mainAxisPosition,
          required double crossAxisPosition}) =>
      _touchable &&
      super.hitTest(result,
          mainAxisPosition: mainAxisPosition,
          crossAxisPosition: crossAxisPosition);

  @override
  void paint(PaintingContext context, Offset offset) =>
      paintStaged(context, offset, super.paint);
}

/// A colour over the whole of what it is given, read while painting.
class FlightGround extends StatelessWidget {
  const FlightGround(this.color, {super.key});

  final Color Function() color;

  @override
  Widget build(BuildContext context) => CustomPaint(
      painter: _Ground(PictureFlightScope.maybeOf(context), color),
      size: Size.infinite);
}

class _Ground extends CustomPainter {
  _Ground(this.flight, this.color) : super(repaint: flight);

  final PictureFlight? flight;
  final Color Function() color;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = color();
    if (fill.a == 0) return;
    canvas.drawRect(Offset.zero & size, Paint()..color = fill);
  }

  @override
  bool shouldRepaint(_Ground old) => true;

  @override
  bool? hitTest(Offset position) => false;
}

/// How far [t] has come between [begin] and [end].
double flightSpan(double t, double begin, double end) =>
    ((t - begin) / (end - begin)).clamp(0.0, 1.0);

/// [a] to [b] by [t].
double flightLerp(double a, double b, double t) => lerpDouble(a, b, t)!;
