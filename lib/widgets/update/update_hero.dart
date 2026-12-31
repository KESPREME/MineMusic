// lib/widgets/update/update_hero.dart
//
// The picture at the top of Software Update: the app mark on a disc of glass,
// inside a slim ring that says what is happening without a word.
//
//   checking / verifying / installing   two soft lights go round the ring
//   downloading                         the ring fills with the real progress,
//                                       and a light runs along what is filled
//   connection lost                     the fill holds, the ring dims
//   available                           a quiet full ring, an arrow on the mark
//   ready                               a green ring, and a check draws itself
//   up to date                          a green ring and check
//   offline, failed                     a grey or amber ring and its sign
//
// It is one widget for the whole journey: every state eases into the next, and
// only the ring repaints while the numbers move. The disc is painted, not a
// live lens. Reduce Motion: nothing loops and every state is simply there.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design/motion/ambient_loop.dart';
import '../../design/tokens/motion.dart';
import '../../services/update/update_models.dart';
import 'update_copy.dart';
import 'update_view.dart';

/// Green for done, amber for trouble: the same two on the whole update screen.
const Color kUpdateGood = Color(0xFF63D68D);
const Color kUpdateWarn = Color(0xFFFFB347);

/// The colour of a state's ring, rail and badge.
Color updateTint(UpdateLook look, UpdateTone tone, Color accent) {
  if (look == UpdateLook.offline || look == UpdateLook.reconnecting) {
    return const Color(0xFFB9BCC4);
  }
  return switch (tone) {
    UpdateTone.good => kUpdateGood,
    UpdateTone.bad => kUpdateWarn,
    _ => accent,
  };
}

/// One turn of the lights: slow enough that they cross under 2 dp a step of the
/// ambient clock, and there are two, so one passes every three seconds.
const Duration _turn = Duration(seconds: 6);

class UpdateHero extends StatefulWidget {
  const UpdateHero({
    super.key,
    required this.status,
    required this.progress,
    required this.tone,
    this.size = 168,
    this.accent,
    this.look,
    this.live,
  });

  final UpdateStatus status;
  final double progress;
  final UpdateTone tone;
  final double size;
  final Color? accent;

  /// Says more than [status] does (offline, connection lost). From [status]
  /// when null.
  final UpdateLook? look;

  /// The progress as it moves. Takes the place of [progress], and only repaints.
  final ValueListenable<double>? live;

  @override
  State<UpdateHero> createState() => _UpdateHeroState();
}

/// How the ring stands: what one state eases into the next.
class _Ring {
  const _Ring(this.color, this.sweep, this.strength, this.sheen);

  final Color color;

  /// Null follows the progress.
  final double? sweep;
  final double strength;
  final double sheen;

  _Ring lerp(_Ring to, double t, double live) => _Ring(
        Color.lerp(color, to.color, t)!,
        lerpDouble(sweep ?? live, to.sweep ?? live, t)!,
        lerpDouble(strength, to.strength, t)!,
        lerpDouble(sheen, to.sheen, t)!,
      );
}

class _UpdateHeroState extends State<UpdateHero>
    with TickerProviderStateMixin, AmbientLoopStateMixin {
  @override
  final AmbientLoop ambientLoop = AmbientLoop(period: _turn);

  /// From the last state to this one.
  late final AnimationController _shift =
      AnimationController(vsync: this, duration: Motion.emphasized, value: 1);

  /// The check drawing itself.
  late final AnimationController _check =
      AnimationController(vsync: this, duration: Motion.sheet);

  late final ValueNotifier<double> _still = ValueNotifier(widget.progress);

  _Ring? _from;
  late _Ring _to;
  bool _drew = false;

  /// The badge keeps its sign while it shrinks away.
  IconData _sign = Icons.check_rounded;
  Color? _signColor;

  UpdateLook get _look =>
      widget.look ?? updateLook(UpdateState(status: widget.status));

  ValueListenable<double> get _progress => widget.live ?? _still;

  @override
  bool get ambientWanted => _look.busy;

  _Ring _ringFor(Color accent) {
    final look = _look;
    final color = updateTint(look, widget.tone, accent);
    final (double? sweep, double strength) = switch (look) {
      UpdateLook.idle || UpdateLook.checking => (0, 0),
      UpdateLook.available => (1, 0.4),
      UpdateLook.downloading => (null, 1),
      UpdateLook.reconnecting => (null, 0.4),
      UpdateLook.offline => (1, 0.45),
      _ => (1, 0.92),
    };
    return _Ring(color, sweep, strength, look.busy ? 1 : 0);
  }

  Color get _accent => widget.accent ?? Theme.of(context).colorScheme.primary;

  _Ring get _now => (_from ?? _to).lerp(
      _to, Motion.standard.transform(_shift.value), _progress.value);

  void _drawCheck() {
    if (_look != UpdateLook.ready) {
      _drew = false;
    } else if (!_drew) {
      _drew = true;
      _check.forward(from: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shift.duration = Motion.resolve(context, Motion.emphasized);
    _check.duration = Motion.resolve(context, Motion.sheet);
    _to = _ringFor(_accent);
    _drawCheck();
  }

  @override
  void didUpdateWidget(UpdateHero old) {
    super.didUpdateWidget(old);
    _still.value = widget.progress;
    final next = _ringFor(_accent);
    final was = old.look ?? updateLook(UpdateState(status: old.status));
    if (was != _look || next.color != _to.color) {
      _from = _now;
      _to = next;
      _shift.forward(from: 0);
    } else {
      _to = next;
    }
    _drawCheck();
  }

  @override
  void dispose() {
    _shift.dispose();
    _check.dispose();
    _still.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final look = _look;
    final icon = switch (look) {
      UpdateLook.upToDate || UpdateLook.ready => Icons.check_rounded,
      UpdateLook.available => Icons.arrow_downward_rounded,
      UpdateLook.failed => Icons.priority_high_rounded,
      UpdateLook.blocked => Icons.info_outline_rounded,
      UpdateLook.permission => Icons.lock_open_rounded,
      UpdateLook.offline || UpdateLook.reconnecting => Icons.wifi_off_rounded,
      _ => null,
    };
    if (icon != null) {
      _sign = icon;
      _signColor = updateTint(look, widget.tone, _accent);
    }
    final badge = math.max(28.0, s * 0.215);
    final mark = s * 0.48;
    final swap = Motion.resolve(context, Motion.normal);

    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: s,
        child: Stack(
          alignment: Alignment.center,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                size: Size.square(s),
                painter: _HeroPainter(this),
              ),
            ),
            Container(
              width: mark,
              height: mark,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(mark * 0.26),
                color: const Color(0xFF0C0C0E),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 16,
                    offset: const Offset(0, 8),
                  ),
                ],
                image: const DecorationImage(
                  image: AssetImage('assets/images/mine_music_mark.png'),
                  fit: BoxFit.cover,
                ),
              ),
            ),
            Positioned(
              right: s * 0.11,
              bottom: s * 0.11,
              child: AnimatedScale(
                duration: Motion.resolve(context, Motion.sheet),
                curve: Motion.standard,
                scale: icon == null ? 0 : 1,
                child: AnimatedContainer(
                  duration: swap,
                  curve: Motion.standard,
                  width: badge,
                  height: badge,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _signColor ?? kUpdateGood,
                    border: Border.all(color: Colors.black, width: 3),
                  ),
                  child: AnimatedSwitcher(
                    duration: swap,
                    child: look == UpdateLook.ready
                        ? CustomPaint(
                            key: const ValueKey('update_check'),
                            size: Size.square(badge - 6),
                            painter: _CheckPainter(_check),
                          )
                        : Icon(_sign,
                            key: ValueKey(_sign),
                            size: badge * 0.56,
                            color: Colors.black),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroPainter extends CustomPainter {
  _HeroPainter(this.hero)
      : super(
            repaint: Listenable.merge(
                [hero._progress, hero._shift, hero.ambientLoop]));

  final _UpdateHeroState hero;

  @override
  void paint(Canvas canvas, Size size) {
    final ring = hero._now;
    final color = ring.color;
    final c = size.center(Offset.zero);
    final half = size.width / 2;
    final r = half - 6;
    final rect = Rect.fromCircle(center: c, radius: r);
    final whole = Rect.fromCircle(center: c, radius: half);

    // A soft light behind everything, in the state's colour.
    canvas.drawCircle(
      c,
      half,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: 0.10 + 0.14 * ring.strength),
            color.withValues(alpha: 0.05 * ring.strength),
            color.withValues(alpha: 0),
          ],
          stops: const [0.4, 0.82, 1],
        ).createShader(whole),
    );

    // The disc of glass, painted: a fall-off and a rim lit from above.
    final disc = Rect.fromCircle(center: c, radius: half - 17);
    canvas.drawCircle(
      c,
      disc.width / 2,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x1FFFFFFF), Color(0x08FFFFFF)],
        ).createShader(disc),
    );
    canvas.drawCircle(
      c,
      disc.width / 2 - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x45FFFFFF), Color(0x0AFFFFFF)],
        ).createShader(disc),
    );

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r, stroke..color = Colors.white.withValues(alpha: 0.09));

    final sweep = (ring.sweep ?? 0).clamp(0.0, 1.0);
    if (sweep > 0 && ring.strength > 0) {
      final full = sweep >= 0.999;
      stroke
        ..color = Colors.white
        ..shader = SweepGradient(
          colors: [
            color.withValues(alpha: 0.55 * ring.strength),
            color.withValues(alpha: ring.strength),
            color.withValues(alpha: 0.55 * ring.strength),
          ],
          transform: const GradientRotation(-math.pi / 2),
        ).createShader(rect);
      if (full) {
        canvas.drawCircle(c, r, stroke);
      } else {
        canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * sweep, false, stroke);
      }
    }

    if (ring.sheen > 0 && hero.ambientLoop.isActive) {
      const length = math.pi / 3;
      // White over a lit ring, the state's colour over a bare one.
      final light = Color.lerp(color, Colors.white, ring.strength * 0.75)!;
      // On a ring that is still filling, a light beyond the fill would read as
      // progress: it is clipped to what is there.
      final filling = sweep > 0 && sweep < 0.999;
      for (var i = 0; i < 2; i++) {
        final at = hero.ambientLoop.value * 2 * math.pi + i * math.pi;
        final (double from, double span) =
            filling ? _within(at, length, sweep) : (at, length);
        if (span <= 0) continue;
        canvas.drawArc(
          rect,
          from,
          span,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..shader = SweepGradient(
              endAngle: length,
              colors: [
                light.withValues(alpha: 0),
                light.withValues(alpha: 0.85 * ring.sheen),
                light.withValues(alpha: 0),
              ],
              transform: GradientRotation(at),
            ).createShader(rect),
        );
      }
    }
  }

  /// The part of the arc [length] long from [at] that lies on a ring filled to
  /// [sweep] from the top.
  static (double, double) _within(double at, double length, double sweep) {
    const turn = 2 * math.pi, top = -math.pi / 2;
    final start = (at - top) % turn;
    final end = math.min(start + length, turn * sweep);
    return (top + start, end - start);
  }

  @override
  bool shouldRepaint(_HeroPainter old) => true;
}

class _CheckPainter extends CustomPainter {
  _CheckPainter(this.drawn) : super(repaint: drawn);

  final Animation<double> drawn;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(w * 0.24, h * 0.53)
      ..lineTo(w * 0.43, h * 0.71)
      ..lineTo(w * 0.77, h * 0.33);
    final metric = path.computeMetrics().first;
    final t = Motion.standard.transform(drawn.value);
    if (t <= 0) return;
    canvas.drawPath(
      metric.extractPath(0, metric.length * t),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(2.5, w * 0.11)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.black,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => old.drawn != drawn;
}
