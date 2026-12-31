// The picture of Software update: an expressive shape that turns into another
// for every state, inside a ring that is the progress.
//
// The ring waves while the file comes down and lies flat once it is here. The
// shape moves on the spatial springs and its colour on the effects springs;
// all of it is paint, and only the icon in the middle is a widget.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../design/motion/ambient_loop.dart';
import '../../../widgets/update/update_view.dart' show UpdateLook;
import '../../components/m3_loading_indicator.dart';
import '../../motion/m3_spring.dart';
import '../../shapes/m3_shapes.dart';
import '../../tokens/m3_motion.dart';

/// One wavelength of the ring a second, as the seek bar runs.
const Duration _wave = Duration(seconds: 1);

class M3UpdateHero extends StatefulWidget {
  const M3UpdateHero({
    super.key,
    required this.look,
    required this.progress,
    this.size = 184,
  });

  final UpdateLook look;

  /// 0 to 1, moving. Only repaints.
  final ValueListenable<double> progress;
  final double size;

  @override
  State<M3UpdateHero> createState() => M3UpdateHeroState();
}

typedef _Dress = ({Color fill, Color ink, Color ring});

M3Polygon _shapeOf(UpdateLook look) => switch (look) {
      UpdateLook.idle => M3Shapes.circle,
      UpdateLook.checking => M3Shapes.cookie9Sided,
      UpdateLook.upToDate => M3Shapes.cookie12Sided,
      UpdateLook.available => M3Shapes.sunny,
      UpdateLook.downloading ||
      UpdateLook.reconnecting =>
        M3Shapes.cookie7Sided,
      UpdateLook.verifying => M3Shapes.pentagon,
      UpdateLook.ready => M3Shapes.softBurst,
      UpdateLook.installing => M3Shapes.cookie4Sided,
      UpdateLook.blocked || UpdateLook.permission => M3Shapes.square,
      UpdateLook.failed => M3Shapes.slanted,
      UpdateLook.offline => M3Shapes.pill,
    };

_Dress _dressOf(UpdateLook look, ColorScheme s) => switch (look) {
      UpdateLook.available || UpdateLook.downloading => (
          fill: s.primaryContainer,
          ink: s.onPrimaryContainer,
          ring: s.primary,
        ),
      UpdateLook.upToDate || UpdateLook.ready => (
          fill: s.tertiaryContainer,
          ink: s.onTertiaryContainer,
          ring: s.tertiary,
        ),
      UpdateLook.failed => (
          fill: s.errorContainer,
          ink: s.onErrorContainer,
          ring: s.error,
        ),
      UpdateLook.offline || UpdateLook.reconnecting => (
          fill: s.surfaceContainerHighest,
          ink: s.onSurfaceVariant,
          ring: s.outline,
        ),
      _ => (
          fill: s.secondaryContainer,
          ink: s.onSecondaryContainer,
          ring: s.primary,
        ),
    };

IconData _iconOf(UpdateLook look) => switch (look) {
      UpdateLook.upToDate || UpdateLook.ready => Icons.check_rounded,
      UpdateLook.available || UpdateLook.downloading =>
        Icons.arrow_downward_rounded,
      UpdateLook.reconnecting || UpdateLook.offline => Icons.wifi_off_rounded,
      UpdateLook.permission => Icons.lock_open_rounded,
      UpdateLook.blocked => Icons.info_outline_rounded,
      UpdateLook.failed => Icons.priority_high_rounded,
      _ => Icons.system_update_alt_rounded,
    };

/// The corners of the squarer shapes reach further than the round ones, so
/// those are drawn smaller: the same air inside the ring for all.
double _fitOf(UpdateLook look) => switch (look) {
      UpdateLook.blocked || UpdateLook.permission || UpdateLook.failed => 0.84,
      _ => 1,
    };

/// The states where a loader stands for the icon: waits that end by themselves.
bool _waits(UpdateLook look) =>
    look == UpdateLook.checking ||
    look == UpdateLook.verifying ||
    look == UpdateLook.installing;

/// How much of the ring is drawn. Null follows the progress.
double? _sweepOf(UpdateLook look) => switch (look) {
      UpdateLook.idle || UpdateLook.checking || UpdateLook.available => 0,
      UpdateLook.downloading || UpdateLook.reconnecting => null,
      _ => 1,
    };

@visibleForTesting
class M3UpdateHeroState extends State<M3UpdateHero>
    with TickerProviderStateMixin, AmbientLoopStateMixin {
  @override
  final AmbientLoop ambientLoop = AmbientLoop(period: _wave);

  @override
  bool get ambientWanted => widget.look == UpdateLook.downloading;

  late final M3Spring _morph = M3Spring(vsync: this, value: 1);
  late final M3Spring _tint = M3Spring(vsync: this, value: 1);
  late final M3Spring _arc = M3Spring(vsync: this, value: 1);
  late final M3Spring _amp =
      M3Spring(vsync: this, value: ambientWanted ? 1 : 0);
  late final M3Spring _pop = M3Spring(vsync: this, value: 1);
  late final M3Spring _swap = M3Spring(vsync: this, value: 1);

  late UpdateLook _from = widget.look;

  /// The colours the current tint left from, when it was cut short.
  _Dress? _fromDress;
  double _sweepFrom = 0;
  late double _fitFrom = _fitOf(widget.look);
  M3Morph? _shape;
  late M3Motion _motion;

  @visibleForTesting
  double get debugAmplitude => _amp.value;

  @visibleForTesting
  double get debugSweep => _sweep(widget.look);

  /// The ring as it stands, on its way to what [look] shows.
  double _sweep(UpdateLook look) {
    final to = _sweepOf(look) ?? widget.progress.value;
    return _sweepFrom + (to - _sweepFrom) * _arc.value.clamp(0.0, 1.0);
  }

  double _fit(UpdateLook look) =>
      _fitFrom + (_fitOf(look) - _fitFrom) * _morph.value;

  @override
  void initState() {
    super.initState();
    _sweepFrom = _sweepOf(widget.look) ?? widget.progress.value;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    if (_motion.reduced) {
      for (final s in [_morph, _tint, _arc, _pop, _swap]) {
        s.jumpTo(1);
      }
      _amp.jumpTo(0);
    }
  }

  @override
  void didUpdateWidget(M3UpdateHero oldWidget) {
    super.didUpdateWidget(oldWidget);
    final look = widget.look;
    if (look == oldWidget.look) return;

    _sweepFrom = _sweep(oldWidget.look);
    _fitFrom = _fit(oldWidget.look);
    // Whatever is still on its way carries on from where it stands.
    final scheme = Theme.of(context).colorScheme;
    final left = _fromDress ?? _dressOf(_from, scheme);
    final bound = _dressOf(oldWidget.look, scheme);
    final t = _tint.value.clamp(0.0, 1.0);
    _fromDress = (
      fill: Color.lerp(left.fill, bound.fill, t)!,
      ink: Color.lerp(left.ink, bound.ink, t)!,
      ring: Color.lerp(left.ring, bound.ring, t)!,
    );
    final from = _morph.isAnimating && _shape != null
        ? _shape!.at(_morph.value)
        : _shapeOf(oldWidget.look);
    _from = oldWidget.look;
    final to = _shapeOf(look);
    _shape = identical(from, to) ? null : M3Morph(from, to);

    final wave = look == UpdateLook.downloading && !_motion.reduced ? 1.0 : 0.0;
    if (_motion.reduced) {
      for (final s in [_morph, _tint, _arc, _pop, _swap]) {
        s.jumpTo(1);
      }
      _amp.jumpTo(wave);
      return;
    }
    _morph
      ..jumpTo(0)
      ..animateTo(1, _motion.spatialDefault);
    _tint
      ..jumpTo(0)
      ..animateTo(1, _motion.effectsDefault);
    _arc
      ..jumpTo(0)
      ..animateTo(1, _motion.effectsSlow);
    _swap
      ..jumpTo(0)
      ..animateTo(1, _motion.spatialFast);
    _amp.animateTo(wave, _motion.effectsSlow);
    // A small pop as it becomes ready: a push, so nothing jumps.
    if (look == UpdateLook.ready) {
      _pop.animateTo(1, _motion.spatialFast, velocity: -5);
    }
  }

  @override
  void dispose() {
    _morph.dispose();
    _tint.dispose();
    _arc.dispose();
    _amp.dispose();
    _pop.dispose();
    _swap.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final look = widget.look;
    final size = widget.size;
    final dress = _dressOf(look, scheme);

    Widget middle(UpdateLook of, Color ink) => _waits(of)
        ? M3LoadingIndicator(size: size * 0.42, color: ink)
        : Icon(_iconOf(of), size: size * 0.27, color: ink);

    // The same face before and after is left alone.
    final same = _from == look ||
        (_waits(_from) && _waits(look)) ||
        (!_waits(_from) && !_waits(look) && _iconOf(_from) == _iconOf(look));

    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(
            painter: _Painter(
              this,
              from: _fromDress ?? _dressOf(_from, scheme),
              to: dress,
              track: scheme.secondaryContainer,
            ),
            child: ValueListenableBuilder<double>(
              valueListenable: _swap,
              builder: (context, t, _) => Stack(
                alignment: Alignment.center,
                children: [
                  if (!same && t < 0.6)
                    Transform.scale(
                      key: const ValueKey('from'),
                      scale: (1 - t / 0.6).clamp(0.0, 1.0),
                      child: middle(_from, dress.ink),
                    ),
                  Transform.scale(
                    key: const ValueKey('now'),
                    scale: same ? 1 : t.clamp(0.0, 1.2),
                    child: middle(look, dress.ink),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Painter extends CustomPainter {
  _Painter(
    this.hero, {
    required this.from,
    required this.to,
    required this.track,
  }) : super(
            repaint: Listenable.merge([
          hero.widget.progress,
          hero._morph,
          hero._tint,
          hero._arc,
          hero._amp,
          hero._pop,
          hero.ambientLoop,
        ]));

  final M3UpdateHeroState hero;
  final _Dress from;
  final _Dress to;
  final Color track;

  static const double _stroke = 6;
  static const double _amplitude = 3;
  static const double _wavelength = 32;

  @override
  void paint(Canvas canvas, Size size) {
    final t = hero._tint.value.clamp(0.0, 1.0);
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - _stroke / 2 - _amplitude;
    final look = hero.widget.look;

    // The shape, turning a little as the file comes in.
    final side =
        (radius - _amplitude - 12) * 2 * hero._pop.value * hero._fit(look);
    final box =
        Rect.fromCircle(center: center, radius: math.max(0, side / 2));
    final turn = hero.widget.progress.value * math.pi / 2;
    final path = Path();
    final shape = hero._shape;
    if (shape != null) {
      shape.writePath(hero._morph.value, path, box, rotation: turn);
    } else {
      final still = _shapeOf(look);
      M3Morph(still, still).writePath(0, path, box, rotation: turn);
    }
    canvas.drawPath(path, Paint()..color = Color.lerp(from.fill, to.fill, t)!);

    final color = Color.lerp(from.ring, to.ring, t)!;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final sweep = hero._sweep(look).clamp(0.0, 1.0);
    final full = 2 * math.pi;
    const top = -math.pi / 2;

    if (sweep <= 0) {
      canvas.drawCircle(center, radius, paint..color = track);
      return;
    }
    // What is still to come, with a gap at both ends of what has arrived.
    final gap = (_stroke + 4) / radius;
    final rest = full * (1 - sweep) - gap * 2;
    if (sweep < 0.999 && rest > 0) {
      canvas.drawArc(
          rect, top + full * sweep + gap, rest, false, paint..color = track);
    }

    final wave = hero._amp.value.clamp(0.0, 1.0) * _amplitude;
    paint.color = color;
    if (wave <= 0.01) {
      sweep >= 0.999
          ? canvas.drawCircle(center, radius, paint)
          : canvas.drawArc(rect, top, full * sweep, false, paint);
      return;
    }
    // A whole number of waves, so the ring joins up with itself.
    final waves = (full * radius / _wavelength).round();
    final phase = hero.ambientLoop.value * full;
    final steps = math.max(2, (full * sweep * radius / 2.5).ceil());
    final line = Path();
    for (var i = 0; i <= steps; i++) {
      final along = full * sweep * i / steps;
      final r = radius + wave * math.sin(waves * along - phase);
      final at = center +
          Offset(math.cos(top + along), math.sin(top + along)) * r;
      i == 0 ? line.moveTo(at.dx, at.dy) : line.lineTo(at.dx, at.dy);
    }
    canvas.drawPath(line, paint);
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}
