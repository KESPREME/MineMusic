import 'm3_motion.dart';

/// The numbers of the loading indicator and of the gate in front of it. The
/// motion ones are AndroidX's `LoadingIndicator`, which names no scheme spring.
abstract final class M3Loading {
  /// One shape turning into the next.
  static final M3SpatialSpring morph = M3SpatialSpring(0.6, 200);
  static const Duration morphEvery = Duration(milliseconds: 650);
  static const Duration turnEvery = Duration(milliseconds: 4666);

  /// How long the loader draws on every vsync before it drops to the ambient
  /// clock. A wait this long is not worth a full frame rate.
  static const Duration fullRate = Duration(seconds: 10);

  /// Reduced motion: one fade out and back.
  static const Duration pulseEvery = Duration(milliseconds: 1800);

  /// A wait shorter than this shows no loader at all.
  static const Duration delay = Duration(milliseconds: 200);

  /// A loader that did show stays at least this long.
  static const Duration minShow = Duration(milliseconds: 400);
}
