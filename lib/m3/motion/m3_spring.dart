import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

/// A number on a spring.
///
/// Unlike an `AnimationController`, a new target mid-flight keeps both where the
/// value is and how fast it is going, so a reversed gesture never jerks. It
/// ticks only while moving and lands exactly on the target.
///
/// Colours have no spring of their own: run one of these from 0 to 1 and lerp.
class M3Spring extends ValueListenable<double> with ChangeNotifier {
  M3Spring({
    required TickerProvider vsync,
    double value = 0,
    this.tolerance = unit,
  })  : _value = value,
        _target = value {
    // The provider mutes the ticker with TickerMode.
    _ticker = vsync.createTicker(_tick);
  }

  /// When to call it rest, for values of about 0 to 1.
  static const Tolerance unit = Tolerance(distance: 0.001, velocity: 0.02);

  /// When to call it rest, for values in logical pixels.
  static const Tolerance pixels = Tolerance(distance: 0.25, velocity: 5);

  final Tolerance tolerance;

  late final Ticker _ticker;
  SpringSimulation? _simulation;

  double _value;
  double _velocity = 0;
  double _target;

  /// Ticker time of the last frame, and the one [_simulation] counts from.
  Duration _now = Duration.zero;
  Duration _origin = Duration.zero;

  @override
  double get value => _value;

  /// Units per second.
  double get velocity => _velocity;

  double get target => _target;

  bool get isAnimating => _simulation != null;

  /// Springs towards [target] from the current value and velocity, or with
  /// [velocity] if a gesture hands one over.
  ///
  /// Listeners hear of it from the next frame on, except when there is nothing
  /// to move and they are told at once.
  void animateTo(double target, SpringDescription spring, {double? velocity}) {
    _target = target;
    _velocity = velocity ?? _velocity;
    if ((target - _value).abs() <= tolerance.distance &&
        _velocity.abs() <= tolerance.velocity) {
      final moved = _value != target;
      _rest();
      if (moved) notifyListeners();
      return;
    }
    _simulation = SpringSimulation(spring, _value, target, _velocity,
        tolerance: tolerance);
    if (_ticker.isActive) {
      // Not restarted: that would hold the value for a frame on every
      // retarget, and a finger retargets on every frame.
      _origin = _now;
    } else {
      _now = _origin = Duration.zero;
      _ticker.start();
    }
  }

  /// Puts the value there, at rest.
  void jumpTo(double target) {
    final moved = _value != target;
    _target = target;
    _rest();
    if (moved) notifyListeners();
  }

  void _rest() {
    _simulation = null;
    _value = _target;
    _velocity = 0;
    _ticker.stop();
  }

  void _tick(Duration elapsed) {
    _now = elapsed;
    final simulation = _simulation!;
    final time =
        (elapsed - _origin).inMicroseconds / Duration.microsecondsPerSecond;
    if (simulation.isDone(time)) {
      _rest();
    } else {
      _value = simulation.x(time);
      _velocity = simulation.dx(time);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
