import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../../../services/explore/explore_engine.dart';
import '../../../services/explore/explore_policy.dart';
import '../../../services/recommendation/candidate.dart';
import '../../../utils/app_image_cache.dart';
import '../../components/m3_button_group.dart';
import '../../components/m3_press.dart';
import '../../components/m3_tone.dart';
import '../../motion/m3_spring_builder.dart';
import '../../shapes/m3_shapes.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../m3_art.dart';

/// One song of the feed: its cover over a soft shape, and under it (beside it
/// on a wide screen) who it is and why it is here.
///
/// The cover and the shape drift with [pages], in paint alone.
class M3DiscoverCard extends StatelessWidget {
  const M3DiscoverCard({
    super.key,
    required this.item,
    required this.pages,
    required this.index,
    required this.playing,
    required this.current,
    required this.wide,
    required this.reserved,
    required this.onTogglePlay,
    required this.onOptions,
    required this.onOpenPlayer,
    required this.onOpenArtist,
    required this.onNext,
    required this.onPrevious,
  });

  final ExploreItem item;
  final PageController pages;
  final int index;

  /// This song is the one sounding.
  final bool playing;

  /// This song is the one the player has, sounding or not.
  final bool current;
  final bool wide;

  /// Height at the foot of the words' half that the buttons take, when [wide].
  final double reserved;

  final VoidCallback onTogglePlay;
  final VoidCallback onOptions;
  final VoidCallback onOpenPlayer;
  final VoidCallback onOpenArtist;

  /// Null at an end of the feed.
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;

  /// A card is never without a name.
  String get _name => item.track.trackName.trim().isEmpty
      ? 'Unknown song'
      : item.track.trackName;

  @override
  Widget build(BuildContext context) {
    final track = item.track;
    final art = _art(context);
    // Shrinks rather than overflows: two lines of large text on a low screen.
    Widget fitted(Widget words) => LayoutBuilder(
          builder: (context, box) => FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(width: box.maxWidth, child: words),
          ),
        );

    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '$_name, ${track.artistName}',
      onTap: onTogglePlay,
      onLongPress: onOptions,
      onScrollUp: onNext,
      onScrollDown: onPrevious,
      customSemanticsActions: {
        if (onNext case final next?)
          const CustomSemanticsAction(label: 'Next song'): next,
        if (onPrevious case final previous?)
          const CustomSemanticsAction(label: 'Previous song'): previous,
        const CustomSemanticsAction(label: 'Go to artist'): onOpenArtist,
        const CustomSemanticsAction(label: 'Open player'): onOpenPlayer,
      },
      child: LayoutBuilder(
        builder: (context, box) => wide
            ? Row(
                children: [
                  Expanded(child: art),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: reserved),
                      child: Center(child: fitted(_words(context))),
                    ),
                  ),
                ],
              )
            : Column(
                children: [
                  Expanded(child: art),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: box.maxHeight * 0.55,
                    ),
                    child: fitted(_words(context)),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _art(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final still = M3Motion.of(context).reduced;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTogglePlay,
      onLongPress: onOptions,
      child: LayoutBuilder(
        builder: (context, box) {
          final room = math.max(
            0.0,
            math.min(
              480.0,
              math.min(box.maxWidth - 24, box.maxHeight - 8).toDouble(),
            ),
          );
          final side = room * 0.76;
          return Flow(
            delegate: _Drift(pages, index, still: still),
            children: [
              Center(
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: scheme.primaryContainer,
                    shape: M3ShapeBorder(M3Shapes.cookie9Sided),
                  ),
                  child: SizedBox.square(dimension: room),
                ),
              ),
              Center(child: _cover(side, still)),
            ],
          );
        },
      ),
    );
  }

  /// As the player's cover: rounder and a little larger while it sounds.
  Widget _cover(double side, bool still) => M3SpringBuilder(
        target: playing && !still ? 1 : 0,
        child: SizedBox.square(
          dimension: side,
          child: RepaintBoundary(
            child: M3Art(item.track.albumArtUrl,
                initial: _name, width: AppImageCache.heroMemCache),
          ),
        ),
        builder: (context, t, child) => Transform.scale(
          scale: 0.92 + 0.08 * t,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(
              lerpDouble(M3Corners.extraLarge, side * 0.3, t)!
                  .clamp(0.0, side / 2),
            ),
            child: child,
          ),
        ),
      );

  Widget _words(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    // Exploration is what is left when there is no reason to give.
    final reason = item.reason == CandidateReason.exploration
        ? null
        : ExplorePolicy.reasonLabel(item.reason);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOpenPlayer,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              child: Center(
                heightFactor: 1,
                child: Text(
                  m3NoOrphan(_name),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: type.emphasized.headlineMedium!.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
          M3Press(
            onTap: onOpenArtist,
            builder: (context, pressed, states) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  item.track.artistName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type.baseline.titleMedium!.copyWith(
                    color: scheme.primary,
                  ),
                ),
              ),
            ),
          ),
          if (reason != null)
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(M3Corners.small),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Text(
                  reason,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type.baseline.labelMedium!.copyWith(
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          _Heard(
            id: item.id,
            length: item.track.duration,
            current: current,
          ),
        ],
      ),
    );
  }
}

/// How far the song has played, as a line. Only its paint follows the player.
class _Heard extends StatefulWidget {
  const _Heard({
    required this.id,
    required this.length,
    required this.current,
  });

  final String id;

  /// The song's own length, for before the player knows it.
  final Duration? length;
  final bool current;

  @override
  State<_Heard> createState() => _HeardState();
}

class _HeardState extends State<_Heard> {
  final ValueNotifier<double> _part = ValueNotifier(0);
  StreamSubscription<Duration>? _ticks;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(_Heard old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) _follow();
  }

  @override
  void dispose() {
    _ticks?.cancel();
    _part.dispose();
    super.dispose();
  }

  void _follow() {
    _ticks?.cancel();
    _ticks = null;
    _part.value = 0;
    if (!widget.current) return;
    final music = context.read<MusicProvider>();
    void read(Duration at) {
      final length = music.duration > Duration.zero
          ? music.duration
          : widget.length ?? Duration.zero;
      _part.value = length > Duration.zero
          ? (at.inMilliseconds / length.inMilliseconds).clamp(0.0, 1.0)
          : 0;
    }

    read(music.position);
    _ticks = music.positionStream.listen(read);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: CustomPaint(
        key: ValueKey('discover_heard_${widget.id}'),
        size: const Size(240, 4),
        painter: _Line(
          _part,
          scheme.surfaceContainerHighest,
          scheme.primary,
          Directionality.of(context),
        ),
      ),
    );
  }
}

class _Line extends CustomPainter {
  _Line(this.part, this.ground, this.fill, this.direction)
      : super(repaint: part);

  final ValueNotifier<double> part;
  final Color ground;
  final Color fill;
  final TextDirection direction;

  @override
  void paint(Canvas canvas, Size size) {
    const radius = Radius.circular(2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, radius),
        Paint()..color = ground);
    final wide = size.width * part.value;
    if (wide <= 0) return;
    final left = direction == TextDirection.ltr ? 0.0 : size.width - wide;
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(left, 0, wide, size.height), radius),
        Paint()..color = fill);
  }

  @override
  bool shouldRepaint(_Line old) =>
      old.ground != ground ||
      old.fill != fill ||
      old.direction != direction;
}

/// Like, play and more for the song the feed is on.
class M3DiscoverActions extends StatelessWidget {
  const M3DiscoverActions({
    super.key,
    required this.height,
    required this.playing,
    required this.liked,
    required this.onLike,
    required this.onTogglePlay,
    required this.onMore,
  });

  final double height;
  final bool playing;
  final bool liked;
  final VoidCallback onLike;
  final VoidCallback onTogglePlay;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) => M3ButtonGroup(
        height: height,
        buttons: [
          M3GroupButton(
            icon:
                liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            semanticLabel: liked ? 'Remove from liked songs' : 'Like',
            tone: liked ? M3Tone.tertiaryContainer : M3Tone.secondaryContainer,
            width: height * 5 / 6,
            onPressed: onLike,
          ),
          M3GroupButton(
            icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            semanticLabel: playing ? 'Pause' : 'Play',
            tone: M3Tone.primary,
            width: height * 17 / 12,
            onPressed: onTogglePlay,
          ),
          M3GroupButton(
            icon: Icons.more_horiz_rounded,
            semanticLabel: 'More options',
            width: height * 5 / 6,
            onPressed: onMore,
          ),
        ],
      );
}

/// The shape (first) and the cover (second) lag the page by their own amounts
/// and shrink as it leaves. Paint only: nothing is rebuilt while dragging.
class _Drift extends FlowDelegate {
  _Drift(this.pages, this.index, {required this.still}) : super(repaint: pages);

  final PageController pages;
  final int index;
  final bool still;

  @override
  void paintChildren(FlowPaintingContext context) {
    var away = 0.0;
    if (!still &&
        pages.hasClients &&
        pages.position.hasPixels &&
        pages.position.hasContentDimensions) {
      away = (pages.page! - index).clamp(-1.0, 1.0);
    }
    final centre = context.size.center(Offset.zero);
    for (var i = 0; i < context.childCount; i++) {
      final lag = i == 0 ? 0.08 : 0.2;
      final scale = 1 - (i == 0 ? 0.3 : 0.14) * away.abs();
      context.paintChild(
        i,
        transform: Matrix4.translationValues(
          centre.dx,
          centre.dy + away * context.size.height * lag,
          0,
        )
          ..scaleByDouble(scale, scale, 1, 1)
          ..translateByDouble(-centre.dx, -centre.dy, 0, 1),
      );
    }
  }

  @override
  bool shouldRepaint(_Drift old) =>
      pages != old.pages || index != old.index || still != old.still;
}
