import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../tokens/m3_haptics.dart';
import '../tokens/m3_loading.dart';
import '../tokens/m3_motion.dart';
import 'group_layout.dart';
import 'm3_loading_indicator.dart';
import 'm3_press.dart';
import 'm3_spring_value.dart';
import 'm3_tone.dart';

/// The play button: a circle when paused, a rounded square while playing, with
/// a glyph that shrinks, changes and grows back.
class M3PlayPause extends StatelessWidget {
  const M3PlayPause({
    super.key,
    required this.playing,
    this.loading = false,
    required this.onPressed,
    this.size = 96,
    this.tone = M3Tone.primary,
    this.press,
    this.outline,
  });

  final bool playing;

  /// The raw state of the player; the button itself waits before showing it.
  final bool loading;

  final VoidCallback? onPressed;
  final double size;
  final M3Tone tone;

  /// Given by a button group that holds this button: it then paints the
  /// container, into [outline], and moves with [press].
  final M3PressController? press;
  final M3GroupOutline? outline;

  RRect _shape(double playing, double pressed) {
    final full = size / 2;
    final rest = (full + (size * 28 / 96 - full) * playing).clamp(0.0, full);
    final radius = (rest + (size * 16 / 96 - rest) * pressed).clamp(0.0, full);
    return RRect.fromLTRBR(-full, -full, full, full, Radius.circular(radius));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final container =
        enabled ? tone.container(scheme) : m3DisabledContainer(scheme);
    final content = enabled ? tone.content(scheme) : m3DisabledContent(scheme);
    final button = M3SpringValue(
      target: playing ? 1 : 0,
      spring: (m) => m.spatialFast,
      builder: (context, play) => M3LoadingDelay(
        loading: loading,
        builder: (context, waiting) {
          final face = Center(
            child: M3PlayFace(
              playing: playing,
              waiting: waiting,
              color: content,
              size: size,
            ),
          );
          return M3Press(
            controller: press,
            onTap: onPressed,
            semanticLabel: waiting ? 'Loading' : (playing ? 'Pause' : 'Play'),
            haptic: playing ? M3Haptic.toggleOff : M3Haptic.toggleOn,
            stateLayerColor: content,
            stateLayerShape: (pressed) => (outline ??
                    (M3GroupOutline()..rrect = _shape(play.value, pressed)))
                .border,
            builder: (context, pressed, states) => SizedBox.square(
              dimension: size,
              child: outline != null
                  ? face
                  : CustomPaint(
                      painter: _Container(this, play, pressed, container),
                      child: face,
                    ),
            ),
          );
        },
      ),
    );
    // In a group it is painted with the group: its state layer follows the
    // container the group paints, whenever that moves.
    return outline != null ? button : RepaintBoundary(child: button);
  }
}

class _Container extends CustomPainter {
  _Container(this.button, this.play, this.pressed, this.color)
      : super(repaint: play);

  final M3PlayPause button;
  final ValueListenable<double> play;
  final double pressed;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
        button._shape(play.value, pressed).shift(size.center(Offset.zero)),
        Paint()..color = color,
      );

  @override
  bool shouldRepaint(_Container old) =>
      pressed != old.pressed ||
      color != old.color ||
      play != old.play ||
      button.size != old.button.size;
}

/// The middle of a play button of side [size]: the glyph, or the loader once
/// the wait has grown long. Its own size never changes.
class M3PlayFace extends StatelessWidget {
  const M3PlayFace({
    super.key,
    required this.playing,
    required this.waiting,
    required this.color,
    required this.size,
  });

  final bool playing;
  final bool waiting;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size * 0.5,
        child: Center(
          child: waiting
              ? M3LoadingIndicator(color: color, size: size * 0.5)
              : M3SpringValue(
                  target: playing ? 1 : 0,
                  // Reduced motion fades from one mark to the other, so there
                  // the value travels on an effects spring.
                  spring: (m) => m.reduced ? m.effectsDefault : m.spatialFast,
                  builder: (context, progress) => M3PlayPauseGlyph(
                    progress: progress,
                    color: color,
                    size: size * 0.44,
                    crossFade: M3Motion.of(context).reduced,
                  ),
                ),
        ),
      );
}

/// A play triangle at 0, pause bars at 1. On the way the mark shrinks to
/// [smallest] of its size, changes there and grows back; [progress] may spring
/// past either end. With [crossFade] it keeps its size and fades instead.
class M3PlayPauseGlyph extends StatelessWidget {
  const M3PlayPauseGlyph({
    super.key,
    required this.progress,
    required this.color,
    required this.size,
    this.crossFade = false,
  });

  static const double smallest = 0.46;

  final ValueListenable<double> progress;
  final Color color;
  final double size;
  final bool crossFade;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _Glyph(progress, color, crossFade),
      );
}

/// A corner of the glyph: where it is and how round, in the unit square.
typedef _Corner = (double x, double y, double radius);

class _Glyph extends CustomPainter {
  _Glyph(this.progress, this.color, this.crossFade) : super(repaint: progress);

  final ValueListenable<double> progress;
  final Color color;
  final bool crossFade;

  static const List<List<_Corner>> _play = [
    [(.26, .16, .05), (.86, .465, .05), (.86, .535, .05), (.26, .84, .05)],
  ];
  static const List<List<_Corner>> _pause = [
    [(.24, .18, .04), (.42, .18, .04), (.42, .82, .04), (.24, .82, .04)],
    [(.58, .18, .04), (.76, .18, .04), (.76, .82, .04), (.58, .82, .04)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    void mark(List<List<_Corner>> shape, double scale, double opacity) {
      final path = Path();
      final middle = size.center(Offset.zero);
      for (final part in shape) {
        _outline(
          path,
          [
            for (final (x, y, _) in part)
              middle + (Offset(x, y) * size.width - middle) * scale,
          ],
          [for (final (_, _, r) in part) r * size.width * scale],
        );
      }
      canvas.drawPath(
          path, Paint()..color = color.withValues(alpha: color.a * opacity));
    }

    if (crossFade) {
      final fade = t.clamp(0.0, 1.0);
      if (fade < 1) mark(_play, 1, 1 - fade);
      if (fade > 0) mark(_pause, 1, fade);
      return;
    }
    // Full size at both ends, smallest half way, a little over past an end.
    final scale =
        math.max(M3PlayPauseGlyph.smallest, _at((2 * t - 1).abs()));
    mark(t < .5 ? _play : _pause, scale, 1);
  }

  static double _at(double fromMiddle) =>
      M3PlayPauseGlyph.smallest +
      (1 - M3PlayPauseGlyph.smallest) * fromMiddle;

  static void _outline(Path path, List<Offset> points, List<double> radii) {
    final n = points.length;
    for (var i = 0; i < n; i++) {
      final at = points[i];
      final before = points[(i + n - 1) % n] - at;
      final after = points[(i + 1) % n] - at;
      final cut = math.min(
        radii[i],
        math.min(before.distance, after.distance) / 2,
      );
      final from = cut > 0 ? at + before / before.distance * cut : at;
      i == 0 ? path.moveTo(from.dx, from.dy) : path.lineTo(from.dx, from.dy);
      if (cut > 0) {
        final to = at + after / after.distance * cut;
        path.quadraticBezierTo(at.dx, at.dy, to.dx, to.dy);
      }
    }
    path.close();
  }

  @override
  bool shouldRepaint(_Glyph old) =>
      color != old.color ||
      crossFade != old.crossFade ||
      progress != old.progress;
}

/// Turns [loading] on only after it has lasted [M3Loading.delay], so that a wait nobody
/// would notice shows nothing. Turns it off at once.
class M3LoadingDelay extends StatefulWidget {
  const M3LoadingDelay({
    super.key,
    required this.loading,
    required this.builder,
  });

  final bool loading;
  final Widget Function(BuildContext context, bool waiting) builder;

  @override
  State<M3LoadingDelay> createState() => _M3LoadingDelayState();
}

class _M3LoadingDelayState extends State<M3LoadingDelay> {
  Timer? _timer;
  bool _waiting = false;

  void _sync() {
    if (widget.loading) {
      _timer ??= Timer(M3Loading.delay, () {
        setState(() => _waiting = true);
      });
    } else {
      _timer?.cancel();
      _timer = null;
      _waiting = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(M3LoadingDelay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _waiting);
}
