import 'dart:async';

import 'package:flutter/widgets.dart';

import '../tokens/motion.dart';

/// A shared ~30 Hz heartbeat for decorative loops (equalizer bars, a slow
/// vinyl, an idle orb), driven by a [Timer] and not a `Ticker`.
///
/// Why not a ticker: on Impeller there is no raster cache, so an active
/// `Ticker` submits a whole-scene frame on every vsync, glass lenses included,
/// even when the thing it animates is a 16 dp icon. A painter that listens to
/// this clock repaints once per step instead, so a loop costs one frame per
/// 33 ms and no frame at all while nobody holds the clock.
///
/// * Reference counted: [acquire] a [AmbientClockHandle], `release` it when
///   done. The timer exists only while at least one handle is held.
/// * [elapsed] accumulates only while the timer runs, so a loop resumes where
///   it stopped. Each tick adds one nominal [step]: a tick the event loop
///   delays slows the loop a little instead of making it jump.
/// * A timer is not muted by the scheduler or by `TickerMode`, so the clock
///   stops itself while the app draws no frames (`paused`, `hidden`,
///   `detached`). `inactive` keeps ticking: frames are still produced then (a
///   pulled shade, an unfocused desktop window).
///
/// Widgets should not hold the clock directly. [AmbientLoop] and
/// `AmbientLoopStateMixin` (ambient_loop.dart) tie the hold to `TickerMode`,
/// reduced motion and the widget's own "am I active" flag.
class AmbientClock extends ChangeNotifier with WidgetsBindingObserver {
  /// A clock stepping every [step]. Use [instance]; a separate clock exists for
  /// tests.
  AmbientClock({this.step = Motion.ambientFrame})
      : assert(step > Duration.zero);

  /// The app-wide clock.
  static final AmbientClock instance = AmbientClock();

  /// How far [elapsed] advances per tick, and the interval between ticks.
  final Duration step;

  int _holders = 0;
  Duration _elapsed = Duration.zero;
  Timer? _timer;
  bool _framesRun = true;
  bool _observing = false;

  /// Total time the clock has run, summed over every period it was held.
  Duration get elapsed => _elapsed;

  /// Whether the timer is currently live (held and the app is drawing).
  bool get isRunning => _timer != null;

  /// How many handles are outstanding.
  int get holders => _holders;

  /// Where [elapsed] sits in a repeating [period], in `[0, 1)`.
  double phase(Duration period) =>
      (_elapsed.inMicroseconds % period.inMicroseconds) /
      period.inMicroseconds;

  /// Starts (or keeps) the clock running until the returned handle is released.
  AmbientClockHandle acquire() {
    _holders++;
    if (_holders == 1) _attach();
    return AmbientClockHandle._(this);
  }

  void _release() {
    if (_holders == 0) return; // the clock was disposed under a live handle
    _holders--;
    if (_holders == 0) _detach();
  }

  void _attach() {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    _observing = true;
    _framesRun = _drawsFrames(binding.lifecycleState);
    _syncTimer();
  }

  void _detach() {
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
    _syncTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final runs = _drawsFrames(state);
    if (runs == _framesRun) return;
    _framesRun = runs;
    _syncTimer();
  }

  /// Mirrors `SchedulerBinding.framesEnabled`: frames are produced while
  /// resumed or inactive. A null state (before the first lifecycle message)
  /// counts as running.
  static bool _drawsFrames(AppLifecycleState? state) =>
      state != AppLifecycleState.paused &&
      state != AppLifecycleState.hidden &&
      state != AppLifecycleState.detached;

  void _syncTimer() {
    final shouldRun = _holders > 0 && _framesRun;
    if (shouldRun) {
      _timer ??= Timer.periodic(step, _tick);
    } else if (_timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  void _tick(Timer _) {
    _elapsed += step;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
    _holders = 0;
    super.dispose();
  }
}

/// One hold on an [AmbientClock]. Releasing twice is harmless.
class AmbientClockHandle {
  AmbientClockHandle._(this._clock);

  AmbientClock? _clock;

  bool get isReleased => _clock == null;

  void release() {
    final clock = _clock;
    if (clock == null) return;
    _clock = null;
    clock._release();
  }
}
