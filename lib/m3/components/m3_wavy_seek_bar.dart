import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/gestures/fine_scrub.dart';
import '../../design/motion/ambient_loop.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import 'm3_value_bubble.dart';

/// "1:06", or "1:02:03" past an hour.
String m3Clock(Duration d) {
  final s = d.inSeconds;
  final tail = (s % 60).toString().padLeft(2, '0');
  if (s < 3600) return '${s ~/ 60}:$tail';
  final minutes = (s ~/ 60 % 60).toString().padLeft(2, '0');
  return '${s ~/ 3600}:$minutes:$tail';
}

/// The player's seek bar: what has played is a travelling wave, what is left a
/// straight line with a dot at its end.
///
/// A drag that moves away from the bar, up or down, scrubs slower ([SeekSpeed]).
///
/// The wave lies down on pause, under a finger and close to either end (unless
/// a mix is [mixing] there), and while it lies down nothing runs: only a new
/// [position] repaints.
class M3WavySeekBar extends StatefulWidget {
  const M3WavySeekBar({
    super.key,
    required this.position,
    required this.duration,
    this.buffered,
    required this.playing,
    this.mixing = false,
    this.onSeekStart,
    this.onSeekEnd,
    this.onSeekCancel,
    this.onSpeedChanged,
    this.onScrub,
    this.markAt,
    this.handover,
    this.semanticLabel = 'Seek',
    this.held = false,
  });

  /// Where the player is. It may report seldom: the bar moves by itself in
  /// between while the wave runs.
  final ValueListenable<Duration> position;

  /// Zero while unknown, which disables the bar.
  final Duration duration;

  final ValueListenable<Duration>? buffered;
  final bool playing;

  /// Two songs are being mixed: the wave keeps moving, ends or no ends.
  final bool mixing;

  final VoidCallback? onSeekStart;

  /// The place asked for, to the millisecond. Null disables the bar.
  final ValueChanged<Duration>? onSeekEnd;

  /// A drag the system took away: nothing was asked for.
  final VoidCallback? onSeekCancel;

  /// The drag's speed, for the player to name. Back to full when it ends.
  final ValueChanged<SeekSpeed>? onSpeedChanged;

  /// Where a drag is, for times beside the bar. Null when it is over.
  final ValueChanged<Duration?>? onScrub;

  /// Where AutoMix will leave this song.
  final Duration? markAt;

  /// Give it a new value, in the same frame as [duration], when a transition
  /// moves on to the next song: the old fill then drains away instead of
  /// running back. Leave it alone for a skip; null never drains.
  final Object? handover;

  final String semanticLabel;

  /// Shows the touched look with no finger, for the gallery.
  final bool held;

  @override
  State<M3WavySeekBar> createState() => M3WavySeekBarState();
}

@visibleForTesting
class M3WavySeekBarState extends State<M3WavySeekBar>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const double _height = 48;
  static const double _stroke = 4;
  static const double _wavelength = 40;
  static const double _amplitude = 3;
  static const double _gap = 4;
  static const Size _handle = Size(4, 16);
  static const Size _handleTouched = Size(6, 28);

  /// The handle's middle stays this far inside the ends.
  static const double _inset = 2;

  /// The wave lies down this close to either end.
  static const double _calm = _wavelength / 2;

  /// One wavelength a second: a speed, not a transition.
  static const Duration _period = Duration(seconds: 1);

  /// How far ahead of the last report the bar may run, so that a stalled
  /// player is not shown playing on.
  static const Duration _lead = Duration(seconds: 1);

  static const Duration _nudgeBy = Duration(seconds: 5);
  static const int _hapticSeconds = 10;

  /// Ticks without a paint that mean the bar is out of sight. More than one, so
  /// that a slow frame is not taken for that.
  static const int _unseenTicks = 8;

  final AmbientLoop _loop = AmbientLoop(period: _period);
  final _Poke _repaint = _Poke();
  final M3ValueBubble _bubble = M3ValueBubble();
  final ValueNotifier<int> _seconds = ValueNotifier<int>(0);

  late final M3Spring _wave;
  late final M3Spring _grow;

  /// The handover: the fills move on [_pass], the old one fades on [_fade].
  late final M3Spring _pass;
  late final M3Spring _fade;
  double _drainFrom = 0;

  late M3Motion _motion;
  bool _ticking = true;
  bool _shownApp = true;

  /// The last report and the loop's time when it came.
  Duration _anchor = Duration.zero;
  Duration _anchorAt = Duration.zero;

  Duration? _scrub;
  FineScrub? _fine;
  int _bucket = 0;
  bool _touched = false;
  bool _focused = false;

  double? _width;
  bool _placed = false;
  bool _painted = true;
  int _missed = 0;
  bool _unseen = false;
  double _paintedFraction = 0;

  @visibleForTesting
  double get debugAmplitude => _wave.value;

  @visibleForTesting
  double get debugPhase => _loop.value;

  @visibleForTesting
  double get debugFraction => _fraction;

  @visibleForTesting
  double get debugPass => _pass.value.clamp(0, 1);

  @visibleForTesting
  double get debugDrainFrom => _drainFrom;

  bool get _enabled =>
      widget.onSeekEnd != null && widget.duration > Duration.zero;

  bool get _pressed => _touched || _scrub != null || widget.held;

  Duration _clamp(Duration d) => d < Duration.zero
      ? Duration.zero
      : d > widget.duration
          ? widget.duration
          : d;

  /// Where the bar stands now.
  Duration get _now {
    if (_scrub case final scrub?) return scrub;
    var ahead = _loop.elapsed - _anchorAt;
    if (ahead > _lead) ahead = _lead;
    return _clamp(_anchor + ahead);
  }

  double _fractionOf(Duration d) => widget.duration <= Duration.zero
      ? 0
      : (d.inMicroseconds / widget.duration.inMicroseconds).clamp(0.0, 1.0);

  double get _fraction => _fractionOf(_now);

  @override
  void initState() {
    super.initState();
    _wave = M3Spring(vsync: this)..addListener(_onWave);
    _grow = M3Spring(vsync: this)..addListener(_repaint.poke);
    _pass = M3Spring(vsync: this, value: 1)..addListener(_repaint.poke);
    _fade = M3Spring(vsync: this)..addListener(_repaint.poke);
    _loop.addListener(_onStep);
    widget.position.addListener(_onPosition);
    widget.buffered?.addListener(_repaint.poke);
    final binding = WidgetsBinding.instance..addObserver(this);
    _shownApp = _draws(binding.lifecycleState);
    _anchor = widget.position.value;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    _ticking = TickerMode.valuesOf(context).enabled;
    _seconds.value = _now.inSeconds;
    _sync();
  }

  @override
  void didUpdateWidget(M3WavySeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.position != oldWidget.position) {
      oldWidget.position.removeListener(_onPosition);
      widget.position.addListener(_onPosition);
      _take(widget.position.value);
    }
    if (widget.buffered != oldWidget.buffered) {
      oldWidget.buffered?.removeListener(_repaint.poke);
      widget.buffered?.addListener(_repaint.poke);
    }
    if (widget.handover != null && widget.handover != oldWidget.handover) {
      _startPass();
    }
    // Another song than the one the mix left it on.
    if (widget.duration != oldWidget.duration && !widget.mixing) {
      _carried = false;
    }
    if (!_enabled) {
      if (_scrub != null) {
        final say = widget.onScrub;
        WidgetsBinding.instance.addPostFrameCallback((_) => say?.call(null));
      }
      _scrub = null;
      _touched = false;
      // Not from inside a build: the listener may rebuild a neighbour.
      if (_fine case final fine? when fine.speed != SeekSpeed.full) {
        final say = widget.onSpeedChanged;
        WidgetsBinding.instance
            .addPostFrameCallback((_) => say?.call(SeekSpeed.full));
      }
      _fine = null;
    }
    _seconds.value = _now.inSeconds;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _shownApp = _draws(state);
    _sync();
  }

  static bool _draws(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.position.removeListener(_onPosition);
    widget.buffered?.removeListener(_repaint.poke);
    _loop.dispose();
    _wave.dispose();
    _grow.dispose();
    _pass.dispose();
    _fade.dispose();
    _bubble.dispose();
    _seconds.dispose();
    _repaint.dispose();
    super.dispose();
  }

  void _take(Duration position) {
    _anchor = position;
    _anchorAt = _loop.elapsed;
  }

  void _onPosition() {
    _take(widget.position.value);
    _seconds.value = _now.inSeconds;
    _sync();
    _repaint.poke();
  }

  void _startPass() {
    if (_motion.reduced || !_placed || _scrub != null) return;
    _drainFrom = _paintedFraction;
    _take(widget.position.value);
    _pass
      ..jumpTo(0)
      ..animateTo(1, _motion.spatialSlow);
    _fade
      ..jumpTo(1)
      ..animateTo(0, _motion.effectsSlow);
  }

  void _endPass() {
    _pass.jumpTo(1);
    _fade.jumpTo(0);
  }

  /// A mix kept the wave up and the playhead has not been clear of both ends
  /// since: it does not lie down only to rise again a few seconds later.
  bool _carried = false;

  double get _waveTarget {
    final width = _width;
    if (width == null || !widget.playing || _motion.reduced || _pressed) {
      _carried = false;
      return 0;
    }
    final run = (width - _inset * 2) * _fraction;
    final clear = run >= _calm && width - _inset * 2 - run >= _calm;
    // A mix plays in the last of one song and the first of the next, which is
    // where the ends are: it moves all the same.
    if (widget.mixing) {
      _carried = true;
    } else if (clear) {
      _carried = false;
    }
    return clear || _carried ? 1 : 0;
  }

  /// Sends the springs where they belong and holds the clock only while the
  /// wave has something to do.
  void _sync() {
    final target = _waveTarget;
    if (_motion.reduced || !_placed) {
      _wave.jumpTo(target);
      _placed = _width != null;
    } else if (target != _wave.target) {
      _wave.animateTo(target, _motion.effectsSlow);
    }
    final grown = _pressed || _focused ? 1.0 : 0.0;
    if (_motion.reduced) {
      _grow.jumpTo(grown);
    } else if (grown != _grow.target) {
      _grow.animateTo(grown, _motion.spatialFast);
    }
    final run = widget.playing &&
        _ticking &&
        _shownApp &&
        !_unseen &&
        !_motion.reduced &&
        _scrub == null &&
        (target > 0 || _wave.value > 0);
    if (run && !_loop.isActive) _missed = 0;
    _loop.active = run;
  }

  void _onWave() {
    // Lets the clock go once the wave has lain down.
    if (_wave.value == 0 && _wave.target == 0) _loop.active = false;
    _repaint.poke();
  }

  void _onStep() {
    if (_painted) {
      _missed = 0;
    } else if (++_missed >= _unseenTicks) {
      _unseen = true;
      _sync();
      return;
    }
    _painted = false;
    // The interpolated position may have crossed into or out of an end.
    _seconds.value = _now.inSeconds;
    if (_waveTarget != _wave.target) _sync();
    _repaint.poke();
  }

  /// Called by the painter. Anything that has to change state waits for the
  /// frame to end.
  void _seen(double width) {
    _painted = true;
    if (width == _width && !_unseen) return;
    _width = width;
    _unseen = false;
    _missed = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  double get _trackWidth =>
      (context.findRenderObject()! as RenderBox).size.width;

  /// The handle's travel.
  double get _run => _trackWidth - _inset * 2;

  /// How far along that travel [dx] is, the way the song goes.
  double _along(double dx) =>
      (Directionality.of(context) == TextDirection.rtl
          ? _trackWidth - dx
          : dx) -
      _inset;

  Duration _at(double f) {
    if (f <= 0) return Duration.zero;
    if (f >= 1) return widget.duration;
    return widget.duration * f;
  }

  Duration _timeAt(double dx) => _at(_along(dx) / _run);

  void _touch(bool down) {
    if (_touched == down) return;
    _touched = down;
    _sync();
  }

  void _startScrub(DragStartDetails details) {
    _endPass();
    final fine = _fine = FineScrub(_along(details.localPosition.dx), _run);
    _scrub = _at(fine.fraction);
    _bucket = _scrub!.inSeconds ~/ _hapticSeconds;
    widget.onSeekStart?.call();
    _scrubbed();
  }

  void _updateScrub(DragUpdateDetails details) {
    final fine = _fine;
    if (_scrub == null || fine == null) return;
    final zoned = fine.move(_along(details.localPosition.dx),
        details.localPosition.dy - _height / 2, _run);
    if (zoned) widget.onSpeedChanged?.call(fine.speed);
    final to = _at(fine.fraction);
    final bucket = to.inSeconds ~/ _hapticSeconds;
    if (zoned || bucket != _bucket) M3Haptics.step();
    _bucket = bucket;
    _scrub = to;
    _scrubbed();
  }

  void _scrubbed() {
    widget.onScrub?.call(_scrub);
    _seconds.value = _now.inSeconds;
    _sync();
    _repaint.poke();
  }

  void _dropFine() {
    final slowed = _fine != null && _fine!.speed != SeekSpeed.full;
    _fine = null;
    if (slowed) widget.onSpeedChanged?.call(SeekSpeed.full);
  }

  void _endScrub() {
    final to = _scrub;
    if (to == null) return;
    _dropFine();
    _scrub = null;
    _touched = false;
    // Stands where it was let go until the player reports.
    _take(to);
    widget.onSeekEnd?.call(to);
    _scrubbed();
  }

  void _cancelScrub() {
    if (_scrub == null) return;
    _dropFine();
    _scrub = null;
    _touched = false;
    widget.onSeekCancel?.call();
    _scrubbed();
  }

  void _seek(Duration to) {
    _endPass();
    widget.onSeekStart?.call();
    _take(to);
    widget.onSeekEnd?.call(to);
    _scrubbed();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || !_enabled) return KeyEventResult.ignored;
    final forward = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowRight => forward,
      LogicalKeyboardKey.arrowLeft => -forward,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    _seek(_clamp(_now + _nudgeBy * step));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = _enabled;
    final of = ' of ${m3Clock(widget.duration)}';
    String say(Duration d) => '${m3Clock(_clamp(d))}$of';

    final bar = Focus(
      canRequestFocus: enabled,
      onKeyEvent: _onKey,
      onFocusChange: (focused) {
        _focused = focused;
        _sync();
      },
      // A cancel reaches the drag recogniser as an ordinary end, so it is
      // caught here first.
      child: Listener(
        onPointerCancel: (_) => _cancelScrub(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onHorizontalDragDown: enabled ? (_) => _touch(true) : null,
          onHorizontalDragCancel: enabled ? () => _touch(false) : null,
          onHorizontalDragStart: enabled ? _startScrub : null,
          onHorizontalDragUpdate: enabled ? _updateScrub : null,
          onHorizontalDragEnd: enabled ? (_) => _endScrub() : null,
          onTapUp: enabled
              ? (details) => _seek(_timeAt(details.localPosition.dx))
              : null,
          child: SizedBox(
            height: _height,
            width: double.infinity,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _SeekPainter(
                  this,
                  colors: theme.colorScheme,
                  style: theme.textTheme.labelLarge!,
                  textScaler: MediaQuery.textScalerOf(context),
                  rtl: Directionality.of(context) == TextDirection.rtl,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return ValueListenableBuilder<int>(
      valueListenable: _seconds,
      child: bar,
      builder: (context, _, child) {
        final now = _now;
        return Semantics(
          container: true,
          slider: true,
          enabled: enabled,
          label: widget.semanticLabel,
          hint: widget.markAt == null
              ? null
              : 'AutoMix at ${m3Clock(widget.markAt!)}',
          value: say(now),
          increasedValue: say(now + _nudgeBy),
          decreasedValue: say(now - _nudgeBy),
          onIncrease: enabled ? () => _seek(_clamp(_now + _nudgeBy)) : null,
          onDecrease: enabled ? () => _seek(_clamp(_now - _nudgeBy)) : null,
          child: child,
        );
      },
    );
  }
}

class _Poke extends ChangeNotifier {
  void poke() => notifyListeners();
}

class _SeekPainter extends CustomPainter {
  _SeekPainter(
    this.bar, {
    required this.colors,
    required this.style,
    required this.textScaler,
    required this.rtl,
  }) : super(repaint: bar._repaint);

  final M3WavySeekBarState bar;
  final ColorScheme colors;
  final TextStyle style;
  final TextScaler textScaler;
  final bool rtl;

  final Paint _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = M3WavySeekBarState._stroke;
  final Paint _fill = Paint();

  /// The wave, rebuilt only when its height or length changes: a step of the
  /// clock only slides it under a clip.
  final Path _path = Path();
  double _pathAmplitude = 0;
  double _pathLength = 0;

  static const double _radius = M3WavySeekBarState._stroke / 2;
  static const double _wavelength = M3WavySeekBarState._wavelength;

  /// Control points of a cubic that lies on half a sine.
  static const double _handleX = 0.364212;
  static const double _handleY = 4 / 3;

  void _build(double amplitude, double length) {
    if (amplitude == _pathAmplitude && length == _pathLength) return;
    _pathAmplitude = amplitude;
    _pathLength = length;
    const half = _wavelength / 2;
    var x = -_wavelength;
    var up = -amplitude * _handleY;
    _path
      ..reset()
      ..moveTo(x, 0);
    while (x < length) {
      _path.cubicTo(
          x + half * _handleX, up, x + half * (1 - _handleX), up, x + half, 0);
      x += half;
      up = -up;
    }
  }

  /// A rounded line whose ends are at [from] and [to].
  void _straight(Canvas canvas, double from, double to, double y, Color color,
      [double thickness = M3WavySeekBarState._stroke]) {
    final length = to - from;
    // Shorter than its round ends it would be a speck, not a line.
    if (length <= thickness) return;
    final r = thickness / 2;
    canvas.drawLine(
        Offset(from + r, y),
        Offset(to - r, y),
        _line
          ..color = color
          ..strokeWidth = thickness);
  }

  void _waved(Canvas canvas, double to, double y, Size size, Color color) {
    final amplitude = M3WavySeekBarState._amplitude * bar._wave.value;
    if (amplitude <= 0 || to <= M3WavySeekBarState._stroke) {
      _straight(canvas, 0, to, y, color);
      return;
    }
    _build(amplitude, size.width);
    final shift = bar._loop.value * _wavelength;
    const first = _radius;
    final last = to - _radius;
    double rise(double x) =>
        y - amplitude * math.sin((x - shift) / _wavelength * 2 * math.pi);
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(first, 0, last, size.height))
      ..translate(shift, y)
      ..drawPath(
          _path,
          _line
            ..color = color
            ..strokeWidth = M3WavySeekBarState._stroke)
      ..restore()
      ..drawCircle(Offset(first, rise(first)), _radius, _fill..color = color)
      ..drawCircle(Offset(last, rise(last)), _radius, _fill);
  }

  @override
  void paint(Canvas canvas, Size size) {
    bar._seen(size.width);
    const inset = M3WavySeekBarState._inset;
    const gap = M3WavySeekBarState._gap;
    final width = size.width;
    final y = size.height / 2;
    final run = width - inset * 2;
    final enabled = bar._enabled;
    final active =
        enabled ? colors.primary : colors.onSurface.withValues(alpha: 0.38);
    final rest = enabled
        ? colors.secondaryContainer
        : colors.onSurface.withValues(alpha: 0.12);

    final live = bar._fraction;
    bar._paintedFraction = live;
    final pass = bar._pass.value.clamp(0.0, 1.0);
    final x = inset + run * live * pass;

    final grown = bar._grow.value;
    final handle = Size(
      lerpDouble(M3WavySeekBarState._handle.width,
          M3WavySeekBarState._handleTouched.width, grown)!,
      lerpDouble(M3WavySeekBarState._handle.height,
          M3WavySeekBarState._handleTouched.height, grown)!,
    );
    final activeEnd = x - handle.width / 2 - gap;
    final restStart = x + handle.width / 2 + gap;

    canvas.save();
    if (rtl) {
      canvas
        ..translate(width, 0)
        ..scale(-1, 1);
    }

    _straight(canvas, restStart, width, y, rest);
    if (bar.widget.buffered case final buffered?) {
      _straight(
          canvas,
          restStart,
          inset + run * bar._fractionOf(buffered.value),
          y,
          Color.alphaBlend(active.withValues(alpha: 0.35), rest));
    }
    if (width - restStart >= M3WavySeekBarState._stroke) {
      canvas.drawCircle(
          Offset(width - _radius, y), _radius, _fill..color = active);
    }

    // The fill of the song that left, emptying towards its right end.
    final fade = bar._fade.value;
    if (fade > 0) {
      final right = inset + run * bar._drainFrom;
      _straight(
          canvas,
          math.max(right * pass, restStart),
          right,
          y,
          active.withValues(alpha: active.a * fade),
          M3WavySeekBarState._stroke * (1 - 0.6 * pass));
    }

    _waved(canvas, activeEnd, y, size, active);

    if (bar.widget.markAt case final mark? when enabled) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: Offset(inset + run * bar._fractionOf(mark), y),
                  width: 4,
                  height: 10),
              const Radius.circular(2)),
          _fill..color = colors.tertiary);
    }

    canvas
      ..drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: Offset(x, y),
                  width: handle.width,
                  height: handle.height),
              Radius.circular(handle.width / 2)),
          _fill..color = active)
      ..restore();

    if (bar._scrub != null || bar.widget.held) {
      bar._bubble.paint(
        canvas,
        anchor: Offset(rtl ? width - x : x, y - handle.height / 2 - 8),
        scale: grown,
        label: m3Clock(bar._now),
        width: width,
        colors: colors,
        style: style,
        textScaler: textScaler,
      );
    }
  }

  @override
  bool shouldRepaint(_SeekPainter oldDelegate) => true;
}
