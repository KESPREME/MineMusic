import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../motion/m3_spring.dart';
import '../motion/m3_spring_builder.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';
import 'm3_press.dart';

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
    required this.cover,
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

  final String title;
  final String artist;
  final bool playing;

  /// The image, clipped to the cover's shape.
  final Widget cover;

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

  static final M3Morph _cover =
      M3Morph(M3Shapes.circle, M3Shapes.cookie9Sided);

  late final M3Spring _offset =
      M3Spring(vsync: this, tolerance: M3Spring.pixels);

  /// How far the finger has gone, before resistance.
  double _pull = 0;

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
    final commit = _pull.abs() >= _commitDistance ||
        (_pull.abs() >= _flickDistance &&
            velocity.abs() >= _flickVelocity &&
            velocity.sign == _pull.sign);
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
                  style: type.baseline.bodySmall!
                      .copyWith(color: colors.onPrimaryContainer),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final content = DecoratedBox(
      decoration:
          ShapeDecoration(color: colors.primaryContainer, shape: shape),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: ClipRect(
                    child: AnimatedBuilder(
                      animation: _offset,
                      builder: (context, child) => Transform.translate(
                          offset: Offset(_offset.value, 0), child: child),
                      child: song,
                    ),
                  ),
                ),
                widget.playButton ?? _play(colors),
                M3Press(
                  onTap: widget.onNext,
                  semanticLabel: 'Next track',
                  stateLayerColor: colors.onPrimaryContainer,
                  builder: (context, pressed, _) => SizedBox.square(
                    dimension: 48,
                    child: Transform.scale(
                      scale: 1 - 0.1 * pressed,
                      child: Icon(Icons.skip_next_rounded,
                          color: colors.onPrimaryContainer),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: widget.progressBar ?? _line(colors),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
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
          builder: (context, pressed, _) => Transform.scale(
              scale: 1 - 0.02 * pressed, child: content),
        ),
      ),
    );
  }

  Widget _art() => SizedBox.square(
        dimension: 48,
        child: M3SpringBuilder(
          target: widget.playing ? 1 : 0,
          builder: (context, t, child) => ClipPath(
            clipper: ShapeBorderClipper(
              shape: widget.coverShape ?? M3MorphBorder(_cover, t),
              textDirection: Directionality.of(context),
            ),
            child: child,
          ),
          child: widget.cover,
        ),
      );

  /// Round while paused, squarer while playing.
  Widget _play(ColorScheme colors) => M3Press(
        onTap: widget.onPlayPause,
        semanticLabel: widget.playing ? 'Pause' : 'Play',
        haptic: widget.playing ? M3Haptic.toggleOff : M3Haptic.toggleOn,
        stateLayerColor: colors.onPrimary,
        builder: (context, pressed, _) => M3SpringBuilder(
          target: widget.playing ? 1 : 0,
          spring: (m) => m.spatialFast,
          builder: (context, t, _) => DecoratedBox(
            decoration: BoxDecoration(
              color: colors.primary,
              borderRadius: BorderRadius.circular(
                  (20 - 8 * t - 4 * pressed).clamp(4.0, 20.0)),
            ),
            child: SizedBox.square(
              dimension: 40,
              child: Icon(
                widget.playing
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                color: colors.onPrimary,
              ),
            ),
          ),
        ),
      );

  Widget _line(ColorScheme colors) => RepaintBoundary(
        child: CustomPaint(
          key: M3MiniPlayer.progressKey,
          size: const Size(double.infinity, 3),
          painter: _Line(
            progress: widget.progress,
            active: colors.primary,
            track: colors.onPrimaryContainer.withValues(alpha: 0.2),
            textDirection: Directionality.of(context),
          ),
        ),
      );
}

/// Flat progress, rounded at both ends. A stand-in for the wavy bar.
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
