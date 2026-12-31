import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../motion/m3_spring.dart';
import '../motion/m3_spring_builder.dart';
import '../player/m3_flight.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_badge.dart';
import 'm3_fold.dart';
import 'm3_play_pause.dart';
import 'm3_press.dart';
import 'm3_tone.dart';

/// The playing song in one strip: cover, names, play, next and a thin line of
/// progress. Looks only; put it in an `M3AlbumTheme` to tint it by the cover.
///
/// A swipe towards the start is the next song, towards the end the previous
/// one, with a finger that meets resistance.
///
/// Under an `M3BottomStack` it folds into an [M3Badge] as the stack says (see
/// [M3Fold]): the words go, the container closes round the cover and turns into
/// its scallop, and a ring of progress comes. Folded, a tap opens and a long
/// press plays or pauses. Nothing is laid out for it.
class M3MiniPlayer extends StatefulWidget {
  const M3MiniPlayer({
    super.key,
    required this.title,
    required this.artist,
    required this.playing,
    this.loading = false,
    required this.cover,
    this.coverCopy,
    this.contentOnly = false,
    this.progress,
    this.progressBar,
    this.playButton,
    this.coverShape,
    this.onTap,
    this.onPlayPause,
    this.onNext,
    this.onPrevious,
  });

  static const Key progressKey = ValueKey('m3-mini-progress');
  static const Key containerKey = ValueKey('m3-mini-container');
  static const Key ringKey = ValueKey('m3-mini-ring');

  /// Around the container.
  static const EdgeInsets margin = EdgeInsets.fromLTRB(8, 0, 8, 8);

  /// How far up from the bar the ground under the strip reaches: its margin,
  /// and the rounded corners above that, which would show the page through.
  static const double _ground = 8 + M3Corners.largeIncreased;

  /// What of that ground is there now: it goes down with a swipe and draws in
  /// as the strip narrows towards its badge.
  static double groundUnder(M3Fold fold) =>
      math.max(0, _ground - fold.sunk.value) * (1 - fold.narrow);

  static const double _artSize = 48;
  static const double _nextSize = 48;
  static const double _lineHeight = 3;
  static const EdgeInsetsDirectional _rowPadding =
      EdgeInsetsDirectional.fromSTEB(8, 8, 4, 8);
  static const EdgeInsets _linePadding = EdgeInsets.fromLTRB(16, 0, 16, 8);

  /// What is under the row.
  static double get _foot => _lineHeight + _linePadding.vertical;

  /// Where the badge it folds into stands, round its cover, in a strip of
  /// [size] with its [margin].
  static Rect badgeRect(Size size, TextDirection direction) =>
      _badgeIn(margin.deflateSize(size), direction).shift(margin.topLeft);

  /// The same, in the container.
  static Rect _badgeIn(Size size, TextDirection direction) {
    final along = _rowPadding.start + _artSize / 2;
    return Rect.fromCenter(
      center: Offset(
        direction == TextDirection.ltr ? along : size.width - along,
        (size.height - _foot) / 2,
      ),
      width: M3Badge.size,
      height: M3Badge.size,
    );
  }

  /// How far the container's far end has come towards the cover.
  static double _closed(M3Fold fold) =>
      math.max(
          0,
          fold.miniWidth -
              margin.horizontal -
              (_rowPadding.start + _artSize / 2 + M3Badge.size / 2)) *
      fold.narrow;

  static Rect _outlineRect(M3Fold fold, Size size, TextDirection direction) =>
      Rect.lerp(Offset.zero & size, _badgeIn(size, direction), fold.narrow)!;

  /// The container as it is now, [inset] inside its edge.
  static Path _outline(M3Fold fold, Size size, TextDirection direction,
      [double inset = 0]) {
    final rect = _outlineRect(fold, size, direction).deflate(inset);
    final scallop = fold.scallop;
    final path = Path();
    if (scallop > 0) {
      _toScallop.writePath(scallop, path, rect);
      return path;
    }
    const corner = M3Corners.largeIncreased;
    return path
      ..addRRect(RRect.fromRectAndRadius(
          rect,
          Radius.circular(
              corner + (M3Badge.size / 2 - corner) * fold.narrow)));
  }

  /// The strip's whole height, margin included, with the flat line.
  static double heightFor(BuildContext context) {
    final type = M3Type.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle style) =>
        scaler.scale(style.fontSize!) * style.height!;
    final names = line(type.emphasized.titleSmall!) +
        line(type.baseline.bodySmall!);
    return margin.vertical +
        _rowPadding.vertical +
        math.max(math.max(_artSize, _nextSize), names) +
        _lineHeight +
        _linePadding.vertical;
  }

  final String title;
  final String artist;
  final bool playing;

  /// The raw state of the player; the button waits before showing it.
  final bool loading;

  /// The image, clipped to the cover's shape.
  final Widget cover;

  /// The picture alone, to travel into the open player. Without it the cover
  /// takes no part in that.
  final WidgetBuilder? coverCopy;

  /// No container and no cover: what is left while both of them travel.
  final bool contentOnly;

  /// 0 to 1, for the flat line.
  final ValueListenable<double>? progress;

  /// Instead of the flat line, such as a wavy one.
  final Widget? progressBar;

  /// Instead of the small play button.
  final Widget? playButton;

  /// Instead of a circle that grows scallops while playing.
  final ShapeBorder? coverShape;

  final VoidCallback? onTap;
  final VoidCallback? onPlayPause;
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;

  @override
  State<M3MiniPlayer> createState() => _M3MiniPlayerState();
}

/// The cover's circle growing scallops, and the badge's.
final M3Morph _toScallop = M3Morph(M3Shapes.circle, M3Shapes.cookie9Sided);

final ValueNotifier<bool> _neverFolded = ValueNotifier(false);

class _M3MiniPlayerState extends State<M3MiniPlayer>
    with SingleTickerProviderStateMixin {
  /// A swipe this long commits; a shorter one only if it was flicked.
  static const double _commitDistance = 72;
  static const double _flickDistance = 16;
  static const double _flickVelocity = 700;

  late final M3Spring _offset =
      M3Spring(vsync: this, tolerance: M3Spring.pixels);

  /// How far the finger has gone, before resistance.
  double _pull = 0;

  /// The system took the finger away, which the drag reports as its end.
  bool _lost = false;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  double get _width => context.size!.width;

  bool get _rtl => Directionality.of(context) == TextDirection.rtl;

  VoidCallback? _action(double pull) =>
      (_rtl ? pull > 0 : pull < 0) ? widget.onNext : widget.onPrevious;

  /// The share of the finger the content follows, less where there is no song
  /// to go to.
  double _give(double pull) => _action(pull) == null ? 0.25 : 0.9;

  double _resisted(double pull) =>
      pull.sign * _width * (1 - 1 / (pull.abs() * _give(pull) / _width + 1));

  void _onDragStart(DragStartDetails details) {
    _lost = false;
    // Picks up content still on its way home where it is.
    final at = _offset.value;
    final share = (at.abs() / _width).clamp(0.0, 0.9);
    _pull = at.sign * _width / _give(at) * (1 / (1 - share) - 1);
    _offset.jumpTo(at);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _pull += details.primaryDelta!;
    _offset.jumpTo(_resisted(_pull));
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final commit = !_lost &&
        (_pull.abs() >= _commitDistance ||
            (_pull.abs() >= _flickDistance &&
                velocity.abs() >= _flickVelocity &&
                velocity.sign == _pull.sign));
    final action = _action(_pull);
    final slope = _give(_pull);
    final pull = _pull;
    _pull = 0;
    if (commit && action != null) {
      M3Haptics.commit();
      action();
      // The new song comes in from the other side.
      _offset.jumpTo(-pull.sign * _width / 4);
    }
    _home(velocity * slope);
  }

  void _home([double velocity = 0]) {
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _offset.jumpTo(0);
    } else {
      _offset.animateTo(0, motion.spatialDefault, velocity: velocity);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The copy that travels to the player never folds.
    final fold = widget.contentOnly ? null : M3Fold.maybeOf(context);
    return ValueListenableBuilder<bool>(
      valueListenable: fold?.folded ?? _neverFolded,
      builder: (context, folded, _) => _strip(context, fold, folded),
    );
  }

  /// [child] fading away as the strip folds.
  Widget _words(M3Fold? fold, Widget child) => fold == null
      ? child
      : FadeTransition(
          opacity: Animation.fromValueListenable(fold.t,
              transformer: (_) => fold.words),
          child: child,
        );

  /// The same, ending where the buttons now begin.
  Widget _names(M3Fold? fold, TextDirection direction, Widget child) =>
      fold == null
          ? child
          : ClipRect(
              clipper: _NamesClip(fold, direction),
              child: _words(fold, child),
            );

  Widget _strip(BuildContext context, M3Fold? fold, bool folded) {
    final colors = Theme.of(context).colorScheme;
    final direction = Directionality.of(context);
    final type = M3Type.of(context);
    const shape = RoundedRectangleBorder(
        borderRadius:
            BorderRadius.all(Radius.circular(M3Corners.largeIncreased)));
    // The buttons stay; the names go behind them.
    final aside = widget.contentOnly ? M3FlightAside.of(context) : 0.0;
    final swipes = widget.onNext != null || widget.onPrevious != null;

    final song = Semantics(
      customSemanticsActions: {
        if (widget.onNext != null)
          const CustomSemanticsAction(label: 'Next track'): widget.onNext!,
        if (widget.onPrevious != null)
          const CustomSemanticsAction(label: 'Previous track'):
              widget.onPrevious!,
      },
      child: Row(
        children: [
          ExcludeSemantics(child: _art(fold, folded)),
          const SizedBox(width: 12),
          Expanded(
            child: _names(
              fold,
              direction,
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type.emphasized.titleSmall!
                        .copyWith(color: colors.onPrimaryContainer),
                  ),
                  Text(
                    widget.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type.baseline.bodySmall!.copyWith(
                        color: m3QuietOn(colors.primaryContainer,
                            colors.onPrimaryContainer)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    Widget button(Widget child) => fold == null
        ? child
        : IgnorePointer(
            ignoring: folded,
            // At the far end of the container for as long as they show.
            child: AnimatedBuilder(
              animation: fold.t,
              child: _words(fold, child),
              builder: (context, child) => Transform.translate(
                offset: Offset(
                    M3MiniPlayer._closed(fold) *
                        (direction == TextDirection.ltr ? -1 : 1),
                    0),
                child: child,
              ),
            ),
          );

    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: M3MiniPlayer._rowPadding,
          child: Row(
            children: [
              Expanded(
                child: _fadedEdge(
                  ClipRect(
                    child: AnimatedBuilder(
                      animation: _offset,
                      builder: (context, child) => Transform.translate(
                          offset: Offset(_offset.value + aside, 0),
                          child: child),
                      child: song,
                    ),
                  ),
                  colors.onPrimaryContainer.withValues(alpha: 1),
                ),
              ),
              button(widget.playButton ??
                  M3PlayPause(
                    playing: widget.playing,
                    loading: widget.loading,
                    onPressed: widget.onPlayPause,
                    size: 40,
                  )),
              button(M3Press(
                onTap: widget.onNext,
                semanticLabel: 'Next track',
                stateLayerColor: colors.onPrimaryContainer,
                builder: (context, pressed, _) => SizedBox.square(
                  dimension: M3MiniPlayer._nextSize,
                  child: Transform.scale(
                    scale: 1 - 0.1 * pressed,
                    child: Icon(Icons.skip_next_rounded,
                        color: widget.onNext == null
                            ? colors.onPrimaryContainer.withValues(alpha: 0.38)
                            : colors.onPrimaryContainer),
                  ),
                ),
              )),
            ],
          ),
        ),
        Padding(
          padding: M3MiniPlayer._linePadding,
          child: _words(fold, widget.progressBar ?? _line(colors)),
        ),
      ],
    );

    final content = fold == null
        ? DecoratedBox(
            decoration: ShapeDecoration(
                color: widget.contentOnly ? null : colors.primaryContainer,
                shape: widget.contentOnly
                    ? shape
                    : shape.copyWith(side: m3FloatingEdge(colors))),
            child: column,
          )
        : CustomPaint(
            key: M3MiniPlayer.containerKey,
            painter: _FoldContainer(fold, colors.primaryContainer,
                m3FloatingEdge(colors), direction),
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                ClipPath(
                    clipper: _FoldClip(fold, direction), child: column),
                // Round the cover, wherever the row's height puts it.
                PositionedDirectional(
                  start: M3MiniPlayer._rowPadding.start -
                      (M3Badge.size - M3MiniPlayer._artSize) / 2,
                  top: 0,
                  bottom: M3MiniPlayer._foot,
                  width: M3Badge.size,
                  child: IgnorePointer(
                    child: Center(child: _ring(fold, colors)),
                  ),
                ),
              ],
            ),
          );

    final badge = _BadgeOutline(direction);
    final open = widget.onTap;
    final toggle = widget.onPlayPause;

    Widget body = Listener(
      onPointerCancel: (_) => _lost = true,
      child: GestureDetector(
        excludeFromSemantics: true,
        onHorizontalDragStart: swipes && !folded ? _onDragStart : null,
        onHorizontalDragUpdate: swipes && !folded ? _onDragUpdate : null,
        onHorizontalDragEnd: swipes && !folded ? _onDragEnd : null,
        onHorizontalDragCancel: swipes && !folded
            ? () {
                _pull = 0;
                _home();
              }
            : null,
        child: M3Press(
          onTap: !folded || open == null
              ? open
              : () {
                  M3Haptics.tap();
                  open();
                },
          onLongPress: !folded || toggle == null
              ? null
              : () {
                  M3Haptics.tap();
                  toggle();
                },
          haptic: folded ? null : M3Haptic.tap,
          stateLayerColor: colors.onPrimaryContainer,
          stateLayerShape: (_) => folded ? badge : shape,
          builder: (context, pressed, _) => Transform.scale(
              scale: 1 - 0.02 * pressed,
              // About the badge, which is at the start.
              alignment: folded
                  ? AlignmentDirectional.centerStart
                  : Alignment.center,
              child: content),
        ),
      ),
    );

    if (fold != null) {
      body = _FoldHit(
        fold: fold,
        direction: direction,
        child: Semantics(
          container: folded,
          excludeSemantics: folded,
          button: folded ? true : null,
          label: folded ? 'Now playing, ${widget.title}' : null,
          onTap: folded ? open : null,
          onLongPress: folded ? toggle : null,
          customSemanticsActions: folded && toggle != null
              ? {
                  CustomSemanticsAction(
                      label: widget.playing ? 'Pause' : 'Play'): toggle,
                }
              : null,
          child: body,
        ),
      );
    }

    return Padding(padding: M3MiniPlayer.margin, child: body);
  }

  Widget _ring(M3Fold fold, ColorScheme colors) => SizedBox.square(
        dimension: M3Badge.size,
        child: RepaintBoundary(
          child: CustomPaint(
            key: M3MiniPlayer.ringKey,
            painter: M3BadgeRing(
              progress: widget.progress,
              active: colors.primary,
              track: colors.onPrimaryContainer.withValues(alpha: 0.2),
              shown: () => fold.ring,
              moves: fold.t,
            ),
          ),
        ),
      );

  /// The names melt before the buttons instead of being cut mid-letter. Only
  /// for the copy that travels: this draws them apart from the rest.
  Widget _fadedEdge(Widget child, Color ink) => !widget.contentOnly
      ? child
      : ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            begin: AlignmentDirectional.centerStart,
            end: AlignmentDirectional.centerEnd,
            // Only how opaque they are counts.
            colors: [ink, ink.withValues(alpha: 0)],
            stops: [1 - (16 / rect.width).clamp(0.0, 1.0), 1],
          ).createShader(rect, textDirection: Directionality.of(context)),
          child: child,
        );

  Widget _art(M3Fold? fold, bool folded) => SizedBox.square(
        dimension: M3MiniPlayer._artSize,
        child: widget.contentOnly
            ? null
            : M3SpringBuilder(
                target: widget.playing ? 1 : 0,
                builder: (context, t, child) {
                  final shape =
                      widget.coverShape ?? M3MorphBorder(_toScallop, t);
                  final cover = ClipPath(
                    clipper: fold == null
                        ? ShapeBorderClipper(
                            shape: shape,
                            textDirection: Directionality.of(context),
                          )
                        : _CoverClip(fold, shape, t),
                    child: child,
                  );
                  if (widget.coverCopy == null) return cover;
                  return M3FlightAnchor(
                    end: M3FlightEnd.mini,
                    part: M3FlightPart.cover,
                    shape: folded ? M3MorphBorder(_toScallop, 1) : shape,
                    copy: widget.coverCopy,
                    child: cover,
                  );
                },
                child: widget.cover,
              ),
      );

  Widget _line(ColorScheme colors) => RepaintBoundary(
        child: CustomPaint(
          key: M3MiniPlayer.progressKey,
          size: const Size(double.infinity, M3MiniPlayer._lineHeight),
          painter: _Line(
            progress: widget.progress,
            active: colors.primary,
            track: colors.onPrimaryContainer.withValues(alpha: 0.2),
            textDirection: Directionality.of(context),
          ),
        ),
      );
}

/// Flat progress, rounded at both ends. Flat on purpose: this strip is on every
/// page, and a wave here would keep the screen drawing all day.
class _Line extends CustomPainter {
  _Line({
    required this.progress,
    required this.active,
    required this.track,
    required this.textDirection,
  }) : super(repaint: progress);

  final ValueListenable<double>? progress;
  final Color active;
  final Color track;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, radius),
        Paint()..color = track);
    final done = size.width * (progress?.value ?? 0).clamp(0.0, 1.0);
    if (done <= 0) return;
    final left = textDirection == TextDirection.ltr ? 0.0 : size.width - done;
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(left, 0, done, size.height), radius),
        Paint()..color = active);
  }

  @override
  bool shouldRepaint(_Line old) =>
      progress != old.progress ||
      active != old.active ||
      track != old.track ||
      textDirection != old.textDirection;
}

class _FoldContainer extends CustomPainter {
  _FoldContainer(this.fold, this.color, this.side, this.direction)
      : super(repaint: fold.t);

  final M3Fold fold;
  final Color color;
  final BorderSide side;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(M3MiniPlayer._outline(fold, size, direction),
        Paint()..color = color);
    if (side.style == BorderStyle.none) return;
    canvas.drawPath(
        M3MiniPlayer._outline(fold, size, direction, side.width / 2),
        side.toPaint());
  }

  @override
  bool shouldRepaint(_FoldContainer old) =>
      fold != old.fold ||
      color != old.color ||
      side != old.side ||
      direction != old.direction;
}

class _NamesClip extends CustomClipper<Rect> {
  _NamesClip(this.fold, this.direction) : super(reclip: fold.t);

  final M3Fold fold;
  final TextDirection direction;

  @override
  Rect getClip(Size size) {
    final left = math.max(0.0, size.width - M3MiniPlayer._closed(fold));
    return direction == TextDirection.ltr
        ? Rect.fromLTWH(0, 0, left, size.height)
        : Rect.fromLTWH(size.width - left, 0, left, size.height);
  }

  @override
  bool shouldReclip(_NamesClip old) =>
      fold != old.fold || direction != old.direction;
}

class _FoldClip extends CustomClipper<Path> {
  _FoldClip(this.fold, this.direction) : super(reclip: fold.t);

  final M3Fold fold;
  final TextDirection direction;

  @override
  Path getClip(Size size) => M3MiniPlayer._outline(fold, size, direction);

  @override
  bool shouldReclip(_FoldClip old) =>
      fold != old.fold || direction != old.direction;
}

/// The cover's outline, turning into the badge's scallop with the fold.
class _CoverClip extends CustomClipper<Path> {
  _CoverClip(this.fold, this.shape, this.playing) : super(reclip: fold.t);

  final M3Fold fold;

  /// As the strip shows it.
  final ShapeBorder shape;

  /// How far the playing song has grown its scallops.
  final double playing;

  @override
  Path getClip(Size size) {
    final scallop = fold.scallop;
    final border = scallop > 0
        ? M3MorphBorder(_toScallop, math.max(playing, scallop))
        : shape;
    return border.getOuterPath(Offset.zero & size);
  }

  @override
  bool shouldReclip(_CoverClip old) =>
      fold != old.fold || shape != old.shape || playing != old.playing;
}

/// The state layer of the badge: on it, not on the whole strip's box.
class _BadgeOutline extends ShapeBorder {
  const _BadgeOutline(this.direction);

  final TextDirection direction;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      M3Badge.shape.getOuterPath(
          M3MiniPlayer._badgeIn(rect.size, direction).shift(rect.topLeft));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}

/// Touches, and what is said, only where the container still is: the room the
/// strip has left belongs to the page again.
class _FoldHit extends SingleChildRenderObjectWidget {
  const _FoldHit({required this.fold, required this.direction, super.child});

  final M3Fold fold;
  final TextDirection direction;

  @override
  _RenderFoldHit createRenderObject(BuildContext context) =>
      _RenderFoldHit(fold, direction);

  @override
  void updateRenderObject(BuildContext context, _RenderFoldHit renderObject) {
    renderObject
      ..fold = fold
      ..direction = direction;
  }
}

class _RenderFoldHit extends RenderProxyBox {
  _RenderFoldHit(this._fold, this.direction);

  M3Fold _fold;
  set fold(M3Fold value) {
    if (value == _fold) return;
    if (attached) _fold.t.removeListener(markNeedsSemanticsUpdate);
    _fold = value;
    if (attached) _fold.t.addListener(markNeedsSemanticsUpdate);
    markNeedsSemanticsUpdate();
  }

  TextDirection direction;

  Rect get _outline => M3MiniPlayer._outlineRect(_fold, size, direction);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _fold.t.addListener(markNeedsSemanticsUpdate);
  }

  @override
  void detach() {
    _fold.t.removeListener(markNeedsSemanticsUpdate);
    super.detach();
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      _outline.contains(position) &&
      super.hitTest(result, position: position);

  @override
  Rect? describeSemanticsClip(RenderObject? child) => _outline;
}
