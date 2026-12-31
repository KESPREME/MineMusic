import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../motion/m3_spring.dart';
import '../motion/m3_spring_builder.dart';
import '../player/m3_flight.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_play_pause.dart';
import 'm3_press.dart';
import 'm3_tone.dart';

/// The playing song in one strip: cover, names, play, next and a thin line of
/// progress. Looks only; put it in an `M3AlbumTheme` to tint it by the cover.
///
/// A swipe towards the start is the next song, towards the end the previous
/// one, with a finger that meets resistance.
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

  /// Around the container.
  static const EdgeInsets margin = EdgeInsets.fromLTRB(8, 0, 8, 8);

  static const double _artSize = 48;
  static const double _nextSize = 48;
  static const double _lineHeight = 3;
  static const EdgeInsetsDirectional _rowPadding =
      EdgeInsetsDirectional.fromSTEB(8, 8, 4, 8);
  static const EdgeInsets _linePadding = EdgeInsets.fromLTRB(16, 0, 16, 8);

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

class _M3MiniPlayerState extends State<M3MiniPlayer>
    with SingleTickerProviderStateMixin {
  /// A swipe this long commits; a shorter one only if it was flicked.
  static const double _commitDistance = 72;
  static const double _flickDistance = 16;
  static const double _flickVelocity = 700;

  static final M3Morph _cover = M3Morph(M3Shapes.circle, M3Shapes.cookie9Sided);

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
    final colors = Theme.of(context).colorScheme;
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
          ExcludeSemantics(child: _art()),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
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
                      color: m3QuietOn(
                          colors.primaryContainer, colors.onPrimaryContainer)),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final content = DecoratedBox(
      decoration: ShapeDecoration(
          color: widget.contentOnly ? null : colors.primaryContainer,
          shape: widget.contentOnly
              ? shape
              : shape.copyWith(side: m3FloatingEdge(colors))),
      child: Column(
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
                widget.playButton ??
                    M3PlayPause(
                      playing: widget.playing,
                      loading: widget.loading,
                      onPressed: widget.onPlayPause,
                      size: 40,
                    ),
                M3Press(
                  onTap: widget.onNext,
                  semanticLabel: 'Next track',
                  stateLayerColor: colors.onPrimaryContainer,
                  builder: (context, pressed, _) => SizedBox.square(
                    dimension: M3MiniPlayer._nextSize,
                    child: Transform.scale(
                      scale: 1 - 0.1 * pressed,
                      child: Icon(Icons.skip_next_rounded,
                          color: widget.onNext == null
                              ? colors.onPrimaryContainer
                                  .withValues(alpha: 0.38)
                              : colors.onPrimaryContainer),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: M3MiniPlayer._linePadding,
            child: widget.progressBar ?? _line(colors),
          ),
        ],
      ),
    );

    return Padding(
      padding: M3MiniPlayer.margin,
      child: Listener(
        onPointerCancel: (_) => _lost = true,
        child: GestureDetector(
          excludeFromSemantics: true,
          onHorizontalDragStart: swipes ? _onDragStart : null,
          onHorizontalDragUpdate: swipes ? _onDragUpdate : null,
          onHorizontalDragEnd: swipes ? _onDragEnd : null,
          onHorizontalDragCancel: swipes
              ? () {
                  _pull = 0;
                  _home();
                }
              : null,
          child: M3Press(
            onTap: widget.onTap,
            stateLayerColor: colors.onPrimaryContainer,
            stateLayerShape: (_) => shape,
            builder: (context, pressed, _) =>
                Transform.scale(scale: 1 - 0.02 * pressed, child: content),
          ),
        ),
      ),
    );
  }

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

  Widget _art() => SizedBox.square(
        dimension: M3MiniPlayer._artSize,
        child: widget.contentOnly
            ? null
            : M3SpringBuilder(
                target: widget.playing ? 1 : 0,
                builder: (context, t, child) {
                  final shape = widget.coverShape ?? M3MorphBorder(_cover, t);
                  final cover = ClipPath(
                    clipper: ShapeBorderClipper(
                      shape: shape,
                      textDirection: Directionality.of(context),
                    ),
                    child: child,
                  );
                  if (widget.coverCopy == null) return cover;
                  return M3FlightAnchor(
                    end: M3FlightEnd.mini,
                    part: M3FlightPart.cover,
                    shape: shape,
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
