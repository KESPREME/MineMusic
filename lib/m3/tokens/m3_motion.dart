import 'package:flutter/widgets.dart';

import '../../design/tokens/motion.dart';

/// A spring for position, size, shape and rotation. May overshoot.
///
/// A type of its own, so that a parameter asking for one cannot be handed an
/// effects spring.
class M3SpatialSpring extends SpringDescription {
  M3SpatialSpring(double dampingRatio, double stiffness)
      : super.withDampingRatio(
            mass: 1, stiffness: stiffness, ratio: dampingRatio);
}

/// A spring for colour, opacity and tint. Critically damped, so it never passes
/// its target: an overshooting colour flickers.
class M3EffectsSpring extends SpringDescription {
  M3EffectsSpring(double stiffness)
      : super.withDampingRatio(mass: 1, stiffness: stiffness);
}

/// The Material 3 Expressive motion scheme: the springs everything moves on.
class M3Motion {
  /// A picture fading in over its placeholder.
  static const Duration pictureIn = Duration(milliseconds: 120);

  /// How long lyrics moved by a finger stay put before they follow the song.
  static const Duration wordsRest = Duration(milliseconds: 3500);

  /// The cover of the song that leaves in a mix fades with the colours, not
  /// after them: at once, and slower only towards its end.
  static const int mixCoverMs = 1200;
  static const Curve mixCover = Motion.mixCoverShort;

  /// Typing has stopped for long enough to search.
  static const Duration typingRest = Duration(milliseconds: 420);

  /// A button group's squeeze, measured from the reference: in within 217 ms
  /// without a bounce, out within 333 ms with a small one.
  static final M3SpatialSpring squeezeIn = M3SpatialSpring(1, 720);
  static final M3SpatialSpring squeezeOut = M3SpatialSpring(0.7, 340);

  M3Motion({
    required this.spatialFast,
    required this.spatialDefault,
    required this.spatialSlow,
    required this.effectsFast,
    required this.effectsDefault,
    required this.effectsSlow,
    this.reduced = false,
  });

  final M3SpatialSpring spatialFast;
  final M3SpatialSpring spatialDefault;
  final M3SpatialSpring spatialSlow;
  final M3EffectsSpring effectsFast;
  final M3EffectsSpring effectsDefault;
  final M3EffectsSpring effectsSlow;

  /// The phone asks for no animations. Loops stand still and movement is made
  /// instant where the caller can; the spatial springs here are already short
  /// and free of overshoot for the callers that cannot.
  final bool reduced;

  static final M3EffectsSpring _effectsFast = M3EffectsSpring(3800);
  static final M3EffectsSpring _effectsDefault = M3EffectsSpring(1600);
  static final M3EffectsSpring _effectsSlow = M3EffectsSpring(800);

  /// Bouncy: the default of this theme.
  static final M3Motion expressive = M3Motion(
    spatialFast: M3SpatialSpring(0.6, 800),
    spatialDefault: M3SpatialSpring(0.8, 380),
    spatialSlow: M3SpatialSpring(0.8, 200),
    effectsFast: _effectsFast,
    effectsDefault: _effectsDefault,
    effectsSlow: _effectsSlow,
  );

  /// Calm: a hint of overshoot only.
  static final M3Motion standard = M3Motion(
    spatialFast: M3SpatialSpring(0.9, 1400),
    spatialDefault: M3SpatialSpring(0.9, 700),
    spatialSlow: M3SpatialSpring(0.9, 300),
    effectsFast: _effectsFast,
    effectsDefault: _effectsDefault,
    effectsSlow: _effectsSlow,
  );

  late final M3Motion _calmed = _calm();

  M3Motion _calm() {
    final short = M3SpatialSpring(1, effectsFast.stiffness);
    return M3Motion(
      spatialFast: short,
      spatialDefault: short,
      spatialSlow: short,
      effectsFast: effectsFast,
      effectsDefault: effectsDefault,
      effectsSlow: effectsSlow,
      reduced: true,
    );
  }

  /// The scheme of the nearest [M3MotionScope] ([expressive] without one),
  /// adjusted for the phone's animation setting.
  static M3Motion of(BuildContext context) {
    final motion =
        context.dependOnInheritedWidgetOfExactType<M3MotionScope>()?.motion ??
            expressive;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return reduced && !motion.reduced ? motion._calmed : motion;
  }
}

/// Picks the motion scheme for a subtree.
class M3MotionScope extends InheritedWidget {
  const M3MotionScope({super.key, required this.motion, required super.child});

  final M3Motion motion;

  @override
  bool updateShouldNotify(M3MotionScope oldWidget) =>
      motion != oldWidget.motion;
}
