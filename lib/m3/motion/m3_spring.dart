// Minimal stand-in per the API contract, so A1 compiles alone. The motion
// worker's file (A2) replaces this one at merge.

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';

class M3Spring extends ChangeNotifier implements ValueListenable<double> {
  M3Spring({required TickerProvider vsync, double value = 0})
      : _value = value,
        _target = value {
    _ticker = vsync.createTicker(_tick);
  }

  late final Ticker _ticker;
  SpringSimulation? _sim;
  double _value;
  double _target;
  double _velocity = 0;

  @override
  double get value => _value;
  double get velocity => _velocity;
  double get target => _target;
  bool get isAnimating => _ticker.isActive;

  void animateTo(double target, SpringDescription spring, {double? velocity}) {
    _target = target;
    _sim = SpringSimulation(spring, _value, target, velocity ?? _velocity);
    _ticker.stop();
    _ticker.start();
  }

  void jumpTo(double value) {
    _ticker.stop();
    _value = _target = value;
    _velocity = 0;
    notifyListeners();
  }

  void _tick(Duration elapsed) {
    final t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final sim = _sim!;
    if (sim.isDone(t)) {
      _ticker.stop();
      _value = _target;
      _velocity = 0;
    } else {
      _value = sim.x(t);
      _velocity = sim.dx(t);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}
