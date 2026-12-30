import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../design/tokens/motion.dart';
import '../../theme/app_font.dart';
import '../../models/track.dart';
import '../../providers/music_provider.dart' show MusicProvider;
import '../../utils/artwork_palette_resolver.dart';
import '../glass_snackbar.dart';

/// Swipeable track row matching BitChord DetailScreen onSwipeToQueue.
///
/// Swiping right plays the song next, swiping left adds it to the queue. The
/// icon grows as the threshold nears, one tick marks crossing it, and letting go
/// past it acts; the row then slides back, it is never dismissed. A screen
/// reader gets both as actions on the row.
///
/// A row at rest holds no animation: the controller is made at the first drag,
/// and the swipe moves and clips paint only.
class BitchordSwipeableTrackRow extends StatefulWidget {
  final Track track;
  final Widget child;
  final ArtworkPalette? palette;

  const BitchordSwipeableTrackRow({
    super.key,
    required this.track,
    required this.child,
    this.palette,
  });

  /// How far a swipe goes before letting go acts: a share of the row, but never
  /// further than a thumb travels.
  static double thresholdFor(double width) => math.min(width * 0.35, 150);

  @override
  State<BitchordSwipeableTrackRow> createState() => _BitchordSwipeableTrackRowState();
}

class _BitchordSwipeableTrackRowState extends State<BitchordSwipeableTrackRow>
    with SingleTickerProviderStateMixin {
  /// Where the row is, in logical px. Null until it is first dragged.
  AnimationController? _offset;

  /// Where the finger would have it: past the threshold the row follows at half
  /// speed.
  double _pull = 0;
  double _threshold = 1;

  /// This touch has already had its tick.
  bool _ticked = false;

  @override
  void didUpdateWidget(BitchordSwipeableTrackRow old) {
    super.didUpdateWidget(old);
    // The list was reordered under this row: the swipe was another song's.
    if (!identical(old.track, widget.track)) {
      _offset?.value = 0;
      _pull = 0;
    }
  }

  @override
  void dispose() {
    _offset?.dispose();
    super.dispose();
  }

  void _start(DragStartDetails details) {
    if (_offset == null) {
      setState(() => _offset = AnimationController.unbounded(vsync: this));
    }
    _offset!.stop();
    _threshold = BitchordSwipeableTrackRow.thresholdFor(context.size?.width ?? 0);
    final x = _offset!.value;
    _pull = x.abs() <= _threshold ? x : x.sign * (_threshold + (x.abs() - _threshold) * 2);
    _ticked = false;
  }

  void _update(DragUpdateDetails details) {
    _pull += details.primaryDelta ?? 0;
    final far = _pull.abs();
    _offset?.value = far <= _threshold ? _pull : _pull.sign * (_threshold + (far - _threshold) / 2);
    if (!_ticked && far >= _threshold) {
      _ticked = true;
      HapticFeedback.lightImpact();
    }
  }

  void _end([DragEndDetails? details]) {
    if (_pull.abs() >= _threshold) {
      _pull > 0 ? _playNext() : _addToQueue();
    }
    _settle();
  }

  void _settle() {
    _pull = 0;
    final offset = _offset;
    if (offset == null) return;
    final duration = Motion.resolve(context, Motion.emphasized);
    if (duration == Duration.zero) {
      offset.value = 0;
    } else {
      offset.animateTo(0, duration: duration, curve: Motion.standard);
    }
  }

  void _playNext() {
    context.read<MusicProvider>().playNext(widget.track);
    showGlassSnackBar(context, 'Playing next: ${widget.track.trackName}');
  }

  void _addToQueue() {
    context.read<MusicProvider>().addToQueue(widget.track);
    showGlassSnackBar(context, 'Added to queue: ${widget.track.trackName}');
  }

  @override
  Widget build(BuildContext context) {
    final Animation<double> offset = _offset ?? kAlwaysDismissedAnimation;

    return Semantics(
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Play next'): _playNext,
        const CustomSemanticsAction(label: 'Add to queue'): _addToQueue,
      },
      child: GestureDetector(
        // Sideways only: an up or down drag stays the list's.
        onHorizontalDragStart: _start,
        onHorizontalDragUpdate: _update,
        onHorizontalDragEnd: _end,
        onHorizontalDragCancel: _settle,
        // The actions above are the accessible way; not a synthetic drag.
        excludeFromSemantics: true,
        child: Stack(
          children: [
            Positioned.fill(
              child: AnimatedBuilder(
                animation: offset,
                builder: (context, _) => _behind(offset.value),
              ),
            ),
            AnimatedBuilder(
              animation: offset,
              child: RepaintBoundary(child: widget.child),
              builder: (context, row) =>
                  Transform.translate(offset: Offset(offset.value, 0), child: row),
            ),
          ],
        ),
      ),
    );
  }

  /// What the row uncovers: only the strip it has left, since the row itself may
  /// be see-through.
  Widget _behind(double x) {
    if (x == 0) return const SizedBox.shrink();
    final palette = widget.palette ?? ArtworkPalette.defaultDark;
    final next = x > 0;
    final near = (x.abs() / _threshold).clamp(0.0, 1.0);
    final ink = Colors.white.withValues(alpha: 0.55 + 0.45 * near);
    final children = [
      Transform.scale(
        scale: 0.6 + 0.4 * near,
        child: Icon(
          next ? Icons.queue_play_next_rounded : Icons.playlist_add_rounded,
          color: ink,
          size: 26,
        ),
      ),
      const SizedBox(width: 10),
      Text(
        next ? 'Play next' : 'Add to queue',
        style: AppFont.style(
          color: ink,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    ];
    return ClipRect(
      clipper: _Uncovered(x),
      child: ColoredBox(
        color: Color.alphaBlend(
          next
              ? palette.accent.withValues(alpha: 0.38)
              : palette.accent.withValues(alpha: 0.16),
          palette.elevated,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Align(
            alignment: next ? Alignment.centerLeft : Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: next ? children : children.reversed.toList(),
            ),
          ),
        ),
      ),
    );
  }
}

class _Uncovered extends CustomClipper<Rect> {
  const _Uncovered(this.x);

  final double x;

  @override
  Rect getClip(Size size) => x > 0
      ? Rect.fromLTWH(0, 0, math.min(x, size.width), size.height)
      : Rect.fromLTRB(math.max(size.width + x, 0), 0, size.width, size.height);

  @override
  bool shouldReclip(_Uncovered old) => old.x != x;
}
