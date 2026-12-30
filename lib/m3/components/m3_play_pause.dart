import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design/motion/ambient_loop.dart';
import '../tokens/m3_haptics.dart';
import 'group_layout.dart';
import 'm3_press.dart';
import 'm3_spring_value.dart';
import 'm3_tone.dart';

/// Draws what stands in for the glyph while the song loads.
typedef M3LoadingBuilder = Widget Function(BuildContext context, Color color);

/// The play button: a circle when paused, a rounded square while playing, with
/// a glyph that morphs between the two marks.
class M3PlayPause extends StatelessWidget {
  const M3PlayPause({
    super.key,
    required this.playing,
    this.loading = false,
    required this.onPressed,
    this.size = 96,
    this.tone = M3Tone.primary,
    this.loadingBuilder,
  });

  final bool playing;

  /// The raw state of the player; the button itself waits before showing it.
  final bool loading;

  final VoidCallback? onPressed;
  final double size;
  final M3Tone tone;

  /// Replaces the plain ring.
  final M3LoadingBuilder? loadingBuilder;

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
    return RepaintBoundary(
      child: M3SpringValue(
        target: playing ? 1 : 0,
        spring: (m) => m.spatialFast,
        builder: (context, play) => M3LoadingDelay(
          loading: loading,
          builder: (context, waiting) {
            final face = Center(
              child: M3PlayFace(
                progress: play,
                waiting: waiting,
                color: content,
                size: size,
                loadingBuilder: loadingBuilder,
              ),
            );
            return M3Press(
              onTap: onPressed,
              semanticLabel: waiting ? 'Loading' : (playing ? 'Pause' : 'Play'),
              haptic: playing ? M3Haptic.toggleOff : M3Haptic.toggleOn,
              stateLayerColor: content,
              stateLayerShape: (pressed) => (M3GroupOutline()
                    ..rrect = _shape(play.value, pressed))
                  .border,
              builder: (context, pressed, states) => SizedBox.square(
                dimension: size,
                child: CustomPaint(
                  painter: _Container(this, play, pressed, container),
                  child: face,
                ),
              ),
            );
          },
        ),
      ),
    );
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
    required this.progress,
    required this.waiting,
    required this.color,
    required this.size,
    this.loadingBuilder,
  });

  final ValueListenable<double> progress;
  final bool waiting;
  final Color color;
  final double size;
  final M3LoadingBuilder? loadingBuilder;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size * 0.5,
        child: Center(
          child: waiting
              ? loadingBuilder?.call(context, color) ??
                  M3LoadingRing(color: color, size: size * 0.4)
              : M3PlayPauseGlyph(
                  progress: progress,
                  color: color,
                  size: size * 0.44,
                ),
        ),
      );
}

/// A play triangle at 0, pause bars at 1. One path the whole way, so nothing
/// fades.
class M3PlayPauseGlyph extends StatelessWidget {
  const M3PlayPauseGlyph({
    super.key,
    required this.progress,
    required this.color,
    required this.size,
  });

  final ValueListenable<double> progress;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _Glyph(progress, color));
}

/// A corner of the glyph: where it is and how round, in the unit square.
typedef _Corner = (double x, double y, double radius);

class _Glyph extends CustomPainter {
  _Glyph(this.progress, this.color) : super(repaint: progress);

  final ValueListenable<double> progress;
  final Color color;

  // The triangle is two halves, each of which becomes one bar. The halves
  // overlap by a hair, and their shared corners stay sharp.
  static const List<List<_Corner>> _play = [
    [(.26, .16, .05), (.56, .3125, 0), (.56, .6875, 0), (.26, .84, .05)],
    [(.55, .3074, 0), (.86, .465, .05), (.86, .535, .05), (.55, .6926, 0)],
  ];
  static const List<List<_Corner>> _pause = [
    [(.24, .18, .04), (.42, .18, .04), (.42, .82, .04), (.24, .82, .04)],
    [(.58, .18, .04), (.76, .18, .04), (.76, .82, .04), (.58, .82, .04)],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    final path = Path();
    for (var half = 0; half < 2; half++) {
      final points = <Offset>[];
      final radii = <double>[];
      for (var i = 0; i < 4; i++) {
        final (ax, ay, ar) = _play[half][i];
        final (bx, by, br) = _pause[half][i];
        points.add(Offset(ax + (bx - ax) * t, ay + (by - ay) * t) * size.width);
        radii.add(math.max(0, ar + (br - ar) * t) * size.width);
      }
      _outline(path, points, radii);
    }
    canvas.drawPath(path, Paint()..color = color);
  }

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
      color != old.color || progress != old.progress;
}

/// Turns [loading] on only after it has lasted [delay], so that a wait nobody
/// would notice shows nothing. Turns it off at once.
class M3LoadingDelay extends StatefulWidget {
  const M3LoadingDelay({
    super.key,
    required this.loading,
    required this.builder,
  });

  static const Duration delay = Duration(milliseconds: 200);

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
      _timer ??= Timer(M3LoadingDelay.delay, () {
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

/// A turning arc on the ambient clock: the plain loader.
class M3LoadingRing extends StatefulWidget {
  const M3LoadingRing({super.key, required this.color, required this.size});

  final Color color;
  final double size;

  @override
  State<M3LoadingRing> createState() => _M3LoadingRingState();
}

class _M3LoadingRingState extends State<M3LoadingRing>
    with AmbientLoopStateMixin {
  static const Duration _turn = Duration(milliseconds: 1400);

  @override
  final AmbientLoop ambientLoop = AmbientLoop(period: _turn);

  @override
  bool get ambientWanted => true;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _Ring(ambientLoop, widget.color),
        ),
      );
}

class _Ring extends CustomPainter {
  _Ring(this.turn, this.color) : super(repaint: turn);

  final Animation<double> turn;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width * 0.11;
    final t = turn.value * 2 * math.pi;
    canvas.drawArc(
      (Offset.zero & size).deflate(width / 2),
      t - math.pi / 2,
      math.pi * (0.9 - 0.5 * math.cos(t)),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_Ring old) => color != old.color || turn != old.turn;
}
