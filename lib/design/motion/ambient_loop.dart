import 'package:flutter/widgets.dart';

import 'ambient_clock.dart';

/// Loop periods shared by more than one widget (or too slow to name inline).
abstract final class AmbientPeriod {
  /// [CollectionEqualizer]'s three bars. Its waves repeat exactly once per
  /// loop, so the loop wraps without a jump.
  static const Duration equalizer = Duration(milliseconds: 900);

  /// [AnimatedEqualizerIcon]'s three bars. Their sines run 1.6, 2.3 and 1.9
  /// cycles per 900 ms, so a 900 ms loop would snap at its wrap. Ten times that
  /// is 16, 23 and 19 whole cycles, so every bar is back at its start where the
  /// loop restarts. `EqualizerBarsPainter` rescales its phase by the same ten.
  static const Duration equalizerIcon = Duration(milliseconds: 9000);

  /// The Liquid Orb's idle float and breathing.
  static const Duration orbIdle = Duration(milliseconds: 3500);
}

/// One decorative loop's view of the [AmbientClock]: an `Animation<double>`
/// that runs `0 -> 1` every [period] while [active] and holds its value
/// otherwise.
///
/// It is a drop-in for a repeating `AnimationController` wherever only the
/// value and the notifications are used (`CustomPainter(repaint:)`,
/// `AnimatedBuilder`, `RotationTransition`), with two differences that matter:
///
/// * It notifies once per clock step (~40 Hz) and requests no frame between
///   them. A `Ticker` would request one per vsync.
/// * It counts only the time it was active, so it starts at 0 and resumes
///   where it stopped, whatever other loops did with the shared clock.
///
/// Status listeners are never called; [status] is `forward` while active and
/// `dismissed` otherwise.
class AmbientLoop extends Animation<double>
    with AnimationLocalListenersMixin, AnimationLocalStatusListenersMixin {
  AmbientLoop({required this.period, AmbientClock? clock})
      : assert(period > Duration.zero),
        _clock = clock ?? AmbientClock.instance;

  /// Time for [value] to go `0 -> 1`.
  final Duration period;

  final AmbientClock _clock;
  AmbientClockHandle? _handle;
  Duration _banked = Duration.zero;
  Duration _mark = Duration.zero;

  /// Whether the loop holds the clock, so is moving.
  bool get isActive => _handle != null;

  set active(bool value) {
    if (value == isActive) return;
    if (value) {
      _mark = _clock.elapsed;
      _handle = _clock.acquire();
      _clock.addListener(_onStep);
    } else {
      _banked = elapsed;
      _clock.removeListener(_onStep);
      _handle!.release();
      _handle = null;
    }
  }

  /// Time this loop has been active, summed over every run.
  Duration get elapsed =>
      isActive ? _banked + (_clock.elapsed - _mark) : _banked;

  void _onStep() => notifyListeners();

  // Required by the listener mixins; this loop is driven by [active], not by
  // whether anyone is listening.
  @override
  void didRegisterListener() {}

  @override
  void didUnregisterListener() {}

  @override
  double get value =>
      (elapsed.inMicroseconds % period.inMicroseconds) / period.inMicroseconds;

  @override
  AnimationStatus get status =>
      isActive ? AnimationStatus.forward : AnimationStatus.dismissed;

  /// Gives the clock back and drops every listener. The loop is inert after.
  void dispose() {
    active = false;
    clearListeners();
    clearStatusListeners();
  }
}

/// Wires an [AmbientLoop] to a `State`: the loop holds the clock only while
///
/// * the widget says it wants to animate ([ambientWanted], e.g. `isPlaying`),
/// * `TickerMode` is on here, which covers `CoveredGate` under the open player,
///   hidden `IndexedStack` tabs and offstage routes, and
/// * the platform is not asking for reduced motion.
///
/// Otherwise the loop is released and its painter keeps its last pose (a
/// loop that never ran stays at its start pose).
///
/// Mix it in, provide [ambientLoop] and [ambientWanted], and read the loop in
/// `build`. The loop is disposed with the state.
mixin AmbientLoopStateMixin<T extends StatefulWidget> on State<T> {
  /// The loop this state owns.
  AmbientLoop get ambientLoop;

  /// Whether the widget currently wants its loop to move. Read on every
  /// dependency or widget change; call [syncAmbientLoop] after changing it
  /// from anywhere else.
  bool get ambientWanted;

  /// Re-evaluates whether the loop should hold the clock.
  @protected
  void syncAmbientLoop() {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    ambientLoop.active = ambientWanted &&
        TickerMode.valuesOf(context).enabled &&
        !reduceMotion;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncAmbientLoop();
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    syncAmbientLoop();
  }

  @override
  void dispose() {
    ambientLoop.dispose();
    super.dispose();
  }
}
