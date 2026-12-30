import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/material.dart' show Theme;
import 'package:flutter/semantics.dart';

import '../../design/motion/ambient_clock.dart';
import '../motion/m3_spring_builder.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_loading.dart';

/// The Material 3 Expressive loader: seven shapes that turn into each other.
///
/// Indeterminate without a [progress]. It is the one thing in the theme that
/// draws on every vsync, so it is for short waits: after
/// [M3Loading.fullRate] it drops to the [AmbientClock]. With reduced motion it
/// stays still and fades in and out instead.
class M3LoadingIndicator extends StatefulWidget {
  const M3LoadingIndicator({
    super.key,
    this.progress,
    this.contained = false,
    this.size = 48,
    this.color,
    this.semanticLabel = 'Loading',
  });

  /// 0 to 1: the shape follows it and nothing moves by itself.
  final double? progress;

  /// On a primary container disc, for use over content.
  final bool contained;

  /// Of the whole indicator. The shape takes 38 of every 48.
  final double size;

  /// Of the shape, for a loader on a coloured control. From the scheme if null.
  final Color? color;

  final String semanticLabel;

  /// Where the indeterminate loader is after [time]: which shape it leaves,
  /// how far to the next one (past 1 while the spring overshoots) and the
  /// turn in radians.
  @visibleForTesting
  static ({int shape, double morph, double rotation}) poseAt(Duration time) {
    final every = M3Loading.morphEvery.inMicroseconds;
    final count = time.inMicroseconds ~/ every;
    final within =
        (time.inMicroseconds % every) / Duration.microsecondsPerSecond;
    final morph = _step.x(within);
    final turns = count / 4 +
        morph / 4 +
        time.inMicroseconds / M3Loading.turnEvery.inMicroseconds;
    return (
      shape: count % _sequence.length,
      morph: morph,
      rotation: (turns % 1) * 2 * math.pi,
    );
  }

  static final SpringSimulation _step =
      SpringSimulation(M3Loading.morph, 0, 1, 0);

  static final List<M3Polygon> _sequence = [
    M3Shapes.softBurst,
    M3Shapes.cookie9Sided,
    M3Shapes.pentagon,
    M3Shapes.pill,
    M3Shapes.sunny,
    M3Shapes.cookie4Sided,
    M3Shapes.oval,
  ];

  static final List<M3Morph> _morphs = [
    for (var i = 0; i < _sequence.length; i++)
      M3Morph(_sequence[i], _sequence[(i + 1) % _sequence.length]),
  ];

  static final M3Morph _determinate =
      M3Morph(M3Shapes.circle, M3Shapes.softBurst);

  @override
  State<M3LoadingIndicator> createState() => _M3LoadingIndicatorState();
}

enum _Drive { none, ticker, ambient }

class _M3LoadingIndicatorState extends State<M3LoadingIndicator>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// Time spent moving. A pose is a pure function of it, so changing what
  /// drives it never makes the shape jump.
  final ValueNotifier<Duration> _time = ValueNotifier(Duration.zero);

  late final Ticker _ticker;
  AmbientClockHandle? _handle;
  _Drive _drive = _Drive.none;

  /// [_time] and the clock's reading when the current drive started.
  Duration _base = Duration.zero;
  Duration _mark = Duration.zero;

  bool _visible = true;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    WidgetsBinding.instance.addObserver(this);
    _visible = _shows(WidgetsBinding.instance.lifecycleState);
  }

  static bool _shows(AppLifecycleState? state) =>
      state != AppLifecycleState.paused &&
      state != AppLifecycleState.hidden &&
      state != AppLifecycleState.detached;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = _shows(state);
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sync();
  }

  @override
  void didUpdateWidget(M3LoadingIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final moving = widget.progress == null &&
        _visible &&
        TickerMode.valuesOf(context).enabled;
    final next = !moving
        ? _Drive.none
        : _reduced || _time.value >= M3Loading.fullRate
            ? _Drive.ambient
            : _Drive.ticker;
    if (next == _drive) return;
    _stop();
    _drive = next;
    _base = _time.value;
    switch (next) {
      case _Drive.none:
        break;
      case _Drive.ticker:
        _ticker.start();
      case _Drive.ambient:
        _mark = AmbientClock.instance.elapsed;
        _handle = AmbientClock.instance.acquire();
        AmbientClock.instance.addListener(_onClock);
    }
  }

  void _stop() {
    if (_ticker.isActive) _ticker.stop();
    if (_handle case final handle?) {
      AmbientClock.instance.removeListener(_onClock);
      handle.release();
      _handle = null;
    }
  }

  void _onTick(Duration elapsed) {
    _time.value = _base + elapsed;
    if (_time.value >= M3Loading.fullRate) _sync();
  }

  void _onClock() =>
      _time.value = _base + (AmbientClock.instance.elapsed - _mark);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = widget.color ??
        (widget.contained ? scheme.onPrimaryContainer : scheme.primary);
    final disc = widget.contained ? scheme.primaryContainer : null;
    final progress = widget.progress?.clamp(0.0, 1.0);
    final size = Size.square(widget.size);

    Widget paint(CustomPainter painter) =>
        RepaintBoundary(child: CustomPaint(size: size, painter: painter));

    final percent = progress == null ? null : '${(progress * 100).round()}';
    return Semantics(
      container: true,
      label: widget.semanticLabel,
      role: progress == null
          ? SemanticsRole.loadingSpinner
          : SemanticsRole.progressBar,
      value: percent,
      minValue: progress == null ? null : '0',
      maxValue: progress == null ? null : '100',
      child: SizedBox.fromSize(
        size: size,
        child: progress == null
            ? paint(_LoadingPainter(_time, color, disc, _reduced))
            : M3SpringBuilder(
                target: progress,
                builder: (context, value, _) =>
                    paint(_ProgressPainter(value, color, disc)),
              ),
      ),
    );
  }
}

/// The disc, and the box the shape is drawn in.
Rect _frame(Canvas canvas, Size size, Color? disc) {
  final center = size.center(Offset.zero);
  if (disc != null) {
    canvas.drawCircle(center, size.shortestSide / 2, Paint()..color = disc);
  }
  return Rect.fromCircle(
      center: center, radius: size.shortestSide * 38 / 48 / 2);
}

class _LoadingPainter extends CustomPainter {
  _LoadingPainter(this.time, this.color, this.disc, this.reduced)
      : super(repaint: time);

  final ValueNotifier<Duration> time;
  final Color color;
  final Color? disc;
  final bool reduced;

  final Path _path = Path();

  @override
  void paint(Canvas canvas, Size size) {
    final box = _frame(canvas, size, disc);
    var alpha = 1.0;
    if (reduced) {
      M3LoadingIndicator._morphs.first.writePath(0, _path, box);
      final phase =
          time.value.inMicroseconds / M3Loading.pulseEvery.inMicroseconds;
      alpha = 0.7 + 0.3 * math.cos(phase * 2 * math.pi);
    } else {
      final pose = M3LoadingIndicator.poseAt(time.value);
      M3LoadingIndicator._morphs[pose.shape]
          .writePath(pose.morph, _path, box, rotation: pose.rotation);
    }
    canvas.drawPath(
        _path, Paint()..color = color.withValues(alpha: color.a * alpha));
  }

  @override
  bool shouldRepaint(_LoadingPainter old) =>
      color != old.color || disc != old.disc || reduced != old.reduced;
}

class _ProgressPainter extends CustomPainter {
  _ProgressPainter(this.value, this.color, this.disc);

  final double value;
  final Color color;
  final Color? disc;

  final Path _path = Path();

  @override
  void paint(Canvas canvas, Size size) {
    final box = _frame(canvas, size, disc);
    M3LoadingIndicator._determinate
        .writePath(value, _path, box, rotation: -value * math.pi);
    canvas.drawPath(_path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ProgressPainter old) =>
      value != old.value || color != old.color || disc != old.disc;
}

/// Shows [child], with the loader in its place only for waits worth showing:
/// nothing before [M3Loading.delay], and once shown it stays
/// [M3Loading.minShow]. So a fast load never flashes.
class M3LoadingGate extends StatefulWidget {
  const M3LoadingGate({
    super.key,
    required this.loading,
    required this.child,
    this.delay = M3Loading.delay,
    this.minShow = M3Loading.minShow,
    this.indicator = const M3LoadingIndicator(),
  });

  final bool loading;
  final Widget child;
  final Duration delay;
  final Duration minShow;
  final Widget indicator;

  @override
  State<M3LoadingGate> createState() => _M3LoadingGateState();
}

class _M3LoadingGateState extends State<M3LoadingGate> {
  Timer? _delay;
  Timer? _minShow;
  bool _showing = false;

  /// Whether [M3LoadingGate.child] has been on screen. Until it has, there is
  /// nothing worth keeping up during the delay.
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _shown = !widget.loading;
    if (widget.loading) _wait();
  }

  @override
  void didUpdateWidget(M3LoadingGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.loading == oldWidget.loading) return;
    if (widget.loading) {
      if (!_showing) _wait();
    } else {
      _delay?.cancel();
      // Still up for its minimum: its timer takes it down.
      if (!(_minShow?.isActive ?? false)) _showing = false;
      if (!_showing) _shown = true;
    }
  }

  void _wait() {
    _delay?.cancel();
    _delay = Timer(widget.delay, () {
      setState(() => _showing = true);
      _minShow = Timer(widget.minShow, () {
        if (widget.loading) return;
        setState(() {
          _showing = false;
          _shown = true;
        });
      });
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _minShow?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_showing) return Center(child: widget.indicator);
    return !widget.loading || _shown ? widget.child : const SizedBox.shrink();
  }
}
