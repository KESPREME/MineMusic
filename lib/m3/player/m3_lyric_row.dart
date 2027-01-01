import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/lyrics_entry.dart';
import '../../services/lyrics/lyric_clock.dart';
import '../../widgets/lyric_line/lyric_gap_dots.dart';
import '../../widgets/lyric_line/lyric_line.dart';
import '../../widgets/lyric_line/lyric_line_geometry.dart'
    show readsFromRight;
import '../components/m3_press.dart';
import '../components/m3_spring_value.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_motion.dart';
import '../tokens/m3_type.dart';

/// How strong a line is, by how many lines from the sung one. The faintest
/// still reads at 3:1 on `surface`, light and dark.
const List<double> _ladder = [1, .76, .68, .62];

/// Every line alike while the reader looks around.
const double _browsing = .86;

/// Rest size of a line that is not being sung.
const double _small = .96;

/// Alpha of the part not yet sung.
const double _unsung = .55;

/// One line of the lyric, or the dots of a break.
class M3LyricRow extends StatefulWidget {
  const M3LyricRow({
    super.key,
    required this.index,
    required this.entry,
    required this.direction,
    required this.endMs,
    required this.clock,
    required this.synced,
    required this.active,
    required this.distance,
    required this.browsing,
    required this.ticking,
    required this.sub,
    required this.subFade,
    required this.trail,
    required this.trailSteps,
    required this.onSeek,
    this.onShare,
    required this.onMount,
    required this.onUnmount,
  });

  final int index;
  final LyricsEntry entry;

  /// The way the line is read, and so the side it is set against, whatever the
  /// language of the app.
  final TextDirection direction;

  /// Where a break ends.
  final int endMs;

  final LyricClock clock;
  final bool synced;
  final bool active;

  /// Lines from the sung one.
  final int distance;

  final bool browsing;

  /// False while the view is hidden.
  final bool ticking;

  /// The translation or romanization under the line.
  final String? sub;
  final ValueListenable<double> subFade;

  /// How far a following row hangs behind the list, per step.
  final ValueListenable<double> trail;
  final int trailSteps;

  /// Null for a line with no time to go to.
  final VoidCallback? onSeek;

  /// Held down: the line as a picture.
  final VoidCallback? onShare;

  /// The view measures rows through these.
  final void Function(int index, BuildContext context) onMount;
  final void Function(int index, BuildContext context) onUnmount;

  @override
  State<M3LyricRow> createState() => _M3LyricRowState();
}

class _M3LyricRowState extends State<M3LyricRow> with TickerProviderStateMixin {
  late final M3Spring _scale = M3Spring(vsync: this, value: _scaleTarget);
  late final M3Spring _lit = M3Spring(vsync: this, value: _litTarget);
  late final M3Spring _alpha = M3Spring(vsync: this, value: _alphaTarget);
  LyricsEntry? _subEntry;

  double get _scaleTarget => !widget.synced || widget.active ? 1 : _small;
  double get _litTarget => widget.synced && widget.active ? 1 : 0;
  double get _alphaTarget {
    if (!widget.synced || widget.active) return 1;
    if (widget.browsing) return _browsing;
    return _ladder[math.min(widget.distance, _ladder.length - 1)];
  }

  @override
  void initState() {
    super.initState();
    widget.onMount(widget.index, context);
  }

  @override
  void didUpdateWidget(M3LyricRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final motion = M3Motion.of(context);
    _scale.drive(_scaleTarget, motion.spatialDefault, motion);
    _lit.drive(_litTarget, motion.effectsDefault, motion);
    _alpha.drive(_alphaTarget, motion.effectsDefault, motion);
  }

  @override
  void dispose() {
    widget.onUnmount(widget.index, context);
    _scale.dispose();
    _lit.dispose();
    _alpha.dispose();
    super.dispose();
  }

  static TextDirection _directionOf(String text) =>
      readsFromRight(text) ? TextDirection.rtl : TextDirection.ltr;

  Color _color(ColorScheme scheme) {
    if (!widget.synced) return scheme.onSurface;
    final t = _lit.value.clamp(0.0, 1.0);
    final base = Color.lerp(scheme.onSurfaceVariant, scheme.onSurface, t)!;
    return base.withValues(alpha: _alpha.value.clamp(0.0, 1.0));
  }

  /// The shared painter draws white; this makes it [color].
  static Widget _tinted(Color color, Widget child) => ColorFiltered(
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final text = widget.entry.text.trim();
    if (text.isEmpty) return const SizedBox(height: M3Corners.large);
    if (widget.entry.isMusicalBreak) return _break(context);

    final onSeek = widget.onSeek;
    final onShare = widget.onShare;
    final sub = widget.sub;

    final words = AnimatedBuilder(
      animation: Listenable.merge([_scale, widget.trail]),
      builder: (context, child) => Transform.translate(
        offset: Offset(0, widget.trail.value * widget.trailSteps),
        child: Transform.scale(
          scale: _scale.value,
          alignment: AlignmentDirectional.centerStart
              .resolve(widget.direction),
          child: child,
        ),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([_lit, _alpha, widget.subFade]),
        builder: (context, _) => _words(context),
      ),
    );

    final body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: Directionality(textDirection: widget.direction, child: words),
    );

    return Semantics(
      container: true,
      button: onSeek != null,
      selected: widget.synced && widget.active,
      label: sub == null ? text : '$text\n$sub',
      onTap: onSeek,
      onTapHint: onSeek == null ? null : 'seek to this line',
      onLongPress: onShare,
      onLongPressHint: onShare == null ? null : 'share this line',
      excludeSemantics: true,
      child: onSeek == null && onShare == null
          ? body
          : M3Press(
              onTap: onSeek,
              onLongPress: onShare,
              stateLayerShape: (_) => const RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.all(Radius.circular(M3Corners.large)),
              ),
              builder: (context, _, __) =>
                  SizedBox(width: double.infinity, child: body),
            ),
    );
  }

  Widget _words(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final entry = widget.entry;
    final color = _color(scheme);
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final style = entry.text.length > 70
        ? type.emphasized.headlineSmall!
        : wide
            ? type.emphasized.headlineLarge!
            : type.emphasized.headlineMedium!;
    final subStyle = type.baseline.titleLarge!;
    // Only the line being sung, or just left, needs the sweeping painter.
    final sweeps =
        widget.synced && entry.isWordSynced && (widget.active || _lit.value > 0);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final scaler = MediaQuery.textScalerOf(context);

    Widget plain(String text, TextStyle style, Color color) => RichText(
          textDirection: _directionOf(text),
          textScaler: scaler,
          text: TextSpan(text: text, style: style.copyWith(color: color)),
        );

    final sub = widget.sub;
    final fade = widget.subFade.value.clamp(0.0, 1.0);
    final subColor = color.withValues(alpha: color.a * fade);
    // Stepped, so the unsung pass is not laid out again on every frame.
    final tail =
        1 - (1 - _unsung) * (_lit.value.clamp(0.0, 1.0) * 20).round() / 20;

    Widget? under;
    if (sub != null) {
      if (sweeps) {
        if (_subEntry?.text != sub) {
          _subEntry = LyricsEntry(timeMs: entry.timeMs, text: sub);
        }
        final direction = _directionOf(sub);
        under = _tinted(
          subColor,
          LyricLine(
            entry: _subEntry!,
            textDirection: direction,
            timingSource: entry,
            clock: widget.clock,
            style: subStyle,
            tailAlpha: tail,
            feather: widget.active,
            rise: false,
          ),
        );
        // A translation read the other way still sits under its line.
        if (direction != widget.direction) under = IntrinsicWidth(child: under);
      } else {
        under = plain(sub, subStyle, subColor);
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (sweeps)
          _tinted(
            color,
            RepaintBoundary(
              child: LyricLine(
                entry: entry,
                textDirection: widget.direction,
                clock: widget.clock,
                style: style,
                tailAlpha: tail,
                feather: widget.active,
                glow: widget.active && !widget.browsing,
                rise: !reduced,
              ),
            ),
          )
        else
          plain(entry.text, style, color),
        if (under != null)
          Padding(padding: const EdgeInsets.only(top: 4), child: under),
      ],
    );
  }

  Widget _break(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final active = widget.active && widget.ticking;
    return Semantics(
      label: widget.active ? 'Instrumental break' : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Directionality(
          textDirection: widget.direction,
          child: _tinted(
            scheme.onSurface,
            LyricGapDots(
              // With reduced motion a new one, so it stands open or shut.
              key: ValueKey((reduced && active, widget.ticking)),
              clock: widget.clock,
              startMs: widget.entry.timeMs,
              endMs: widget.endMs,
              active: active,
            ),
          ),
        ),
      ),
    );
  }
}
