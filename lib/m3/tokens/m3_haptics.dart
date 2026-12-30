import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The few things a touch can feel like.
enum M3Haptic { tap, toggleOn, toggleOff, step, commit }

/// The theme's haptics, in one place so that they agree.
///
/// All of them go through [HapticFeedback], which is silent when the phone's
/// touch feedback setting is off. A `Vibration` call would ignore it.
abstract final class M3Haptics {
  /// A control was pressed.
  static void tap() => feel(M3Haptic.tap);

  /// Something was switched; on feels firmer than off.
  static void toggle(bool on) =>
      feel(on ? M3Haptic.toggleOn : M3Haptic.toggleOff);

  /// One notch of a slider or a picker. A fast drag crosses many, so no more
  /// than one per 40 ms: beyond that they blur into a buzz.
  static void step() => feel(M3Haptic.step);

  /// A gesture took effect: a long press, a swipe past its line.
  static void commit() => feel(M3Haptic.commit);

  static void feel(M3Haptic haptic) {
    if (haptic == M3Haptic.step) {
      final now = clock();
      final last = _lastStep;
      if (last != null && now - last < _stepGap) return;
      _lastStep = now;
    }
    perform(haptic);
  }

  static const Duration _stepGap = Duration(milliseconds: 40);
  static Duration? _lastStep;
  static final Stopwatch _uptime = Stopwatch()..start();

  /// Where a feeling goes. Tests replace it.
  @visibleForTesting
  static void Function(M3Haptic) perform = _system;

  /// What the step limit reads. Tests replace it.
  @visibleForTesting
  static Duration Function() clock = _elapsed;

  @visibleForTesting
  static void debugReset() {
    perform = _system;
    clock = _elapsed;
    _lastStep = null;
  }

  static Duration _elapsed() => _uptime.elapsed;

  // The strongest of these exist from Android 6; the newer confirm and toggle
  // constants are silent on older phones, so they are not used.
  static void _system(M3Haptic haptic) {
    switch (haptic) {
      case M3Haptic.tap:
        HapticFeedback.lightImpact(); // VIRTUAL_KEY
      case M3Haptic.toggleOn:
        HapticFeedback.mediumImpact(); // KEYBOARD_TAP
      case M3Haptic.toggleOff:
      case M3Haptic.step:
        HapticFeedback.selectionClick(); // CLOCK_TICK
      case M3Haptic.commit:
        HapticFeedback.heavyImpact(); // CONTEXT_CLICK
    }
  }
}
