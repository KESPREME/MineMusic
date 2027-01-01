import 'package:flutter/material.dart';

import '../../design/motion/ambient_clock.dart';
import '../../design/motion/ambient_loop.dart';
import '../../m3/tokens/m3_motion.dart';
import 'mood_art_painter.dart';
import 'mood_art_spec.dart';

/// Animated album-cover-style canvas for a mood or genre card.
///
/// Motion contract:
/// - Rides ONE shared clock ([AmbientClock.instance] via [AmbientLoop]).
/// - Isolated in its own [RepaintBoundary] so drift repaints only the card.
/// - Watches every ancestor [Scrollable] (both horizontal rail and vertical
///   page) so only cards currently on screen hold the clock and move.
/// - Stops automatically when hidden (`TickerMode` off), scrolled away, in the
///   background ([AmbientClock] lifecycle observer), or under reduced motion
///   (`MediaQuery.disableAnimations` or `M3Motion.reduced`).
class MoodCoverArt extends StatefulWidget {
  const MoodCoverArt({
    super.key,
    required this.spec,
    this.brightness,
    this.labelProtectionScale = 1.0,
    this.clock,
    this.animate = true,
  });

  /// Gentle 24-second full-cycle drift.
  static const Duration driftPeriod = Duration(seconds: 24);

  final MoodArtSpec spec;
  final Brightness? brightness;
  final double labelProtectionScale;
  final AmbientClock? clock;
  final bool animate;

  @override
  State<MoodCoverArt> createState() => MoodCoverArtState();
}

class MoodCoverArtState extends State<MoodCoverArt>
    with AmbientLoopStateMixin<MoodCoverArt> {
  late final AmbientLoop _loop = AmbientLoop(
    period: MoodCoverArt.driftPeriod,
    clock: widget.clock,
  );

  final List<ScrollableState> _scrollables = [];
  final List<ScrollPosition> _positions = [];
  bool _inViewport = true;
  bool _viewportCheckQueued = false;
  bool _m3Reduced = false;

  /// Exposed for widget tests verifying motion gating.
  @visibleForTesting
  bool get isAnimating => _loop.isActive;

  @override
  AmbientLoop get ambientLoop => _loop;

  @override
  bool get ambientWanted => widget.animate && _inViewport && !_m3Reduced;

  @override
  void didChangeDependencies() {
    _m3Reduced = M3Motion.of(context).reduced;
    super.didChangeDependencies();
    _watchScrollables();
  }

  @override
  void didUpdateWidget(covariant MoodCoverArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    _queueViewportCheck();
  }

  void _watchScrollables() {
    final found = <ScrollableState>[];
    context.visitAncestorElements((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        found.add(element.state as ScrollableState);
      }
      return true;
    });
    final nextPositions = [for (final s in found) s.position];
    var same = nextPositions.length == _positions.length;
    if (same) {
      for (var i = 0; i < nextPositions.length; i++) {
        if (!identical(nextPositions[i], _positions[i])) {
          same = false;
          break;
        }
      }
    }
    if (same) return;
    _unwatchScrollables();
    _scrollables.addAll(found);
    _positions.addAll(nextPositions);
    for (final pos in _positions) {
      pos.addListener(_queueViewportCheck);
    }
    _queueViewportCheck();
  }

  void _unwatchScrollables() {
    for (final pos in _positions) {
      pos.removeListener(_queueViewportCheck);
    }
    _positions.clear();
    _scrollables.clear();
  }

  void _queueViewportCheck() {
    if (_viewportCheckQueued) return;
    _viewportCheckQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _viewportCheckQueued = false;
      if (mounted) _checkViewport();
    });
  }

  void _checkViewport() {
    if (_scrollables.isEmpty) {
      if (!_inViewport) {
        _inViewport = true;
        syncAmbientLoop();
      }
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;

    var visible = true;
    for (final scrollable in _scrollables) {
      final viewport = scrollable.context.findRenderObject();
      if (viewport is! RenderBox || !viewport.attached || !viewport.hasSize) {
        continue;
      }
      final bounds =
          box.localToGlobal(Offset.zero, ancestor: viewport) & box.size;
      if (!bounds.overlaps(Offset.zero & viewport.size)) {
        visible = false;
        break;
      }
    }
    if (visible == _inViewport) return;
    _inViewport = visible;
    syncAmbientLoop();
  }

  @override
  void dispose() {
    _unwatchScrollables();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = widget.brightness ?? Theme.of(context).brightness;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.8);
    final effectiveScale =
        widget.labelProtectionScale * (1.0 + (textScale - 1.0) * 0.55);
    return RepaintBoundary(
      child: CustomPaint(
        isComplex: true,
        painter: MoodArtPainter(
          spec: widget.spec,
          brightness: brightness,
          phase: _loop,
          labelProtectionScale: effectiveScale,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}
