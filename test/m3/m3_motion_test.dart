import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/tokens/m3_motion.dart';

/// Damping ratio and stiffness of the nine springs, from the M3 spec. Mass 1.
Map<String, (SpringDescription, double, double)> springTable() {
  final e = M3Motion.expressive;
  final s = M3Motion.standard;
  return {
    'expressive spatial fast': (e.spatialFast, 0.6, 800),
    'expressive spatial default': (e.spatialDefault, 0.8, 380),
    'expressive spatial slow': (e.spatialSlow, 0.8, 200),
    'standard spatial fast': (s.spatialFast, 0.9, 1400),
    'standard spatial default': (s.spatialDefault, 0.9, 700),
    'standard spatial slow': (s.spatialSlow, 0.9, 300),
    'effects fast': (e.effectsFast, 1, 3800),
    'effects default': (e.effectsDefault, 1, 1600),
    'effects slow': (e.effectsSlow, 1, 800),
  };
}

Future<M3Motion> _motionIn(
    WidgetTester tester, Widget Function(Widget) wrap) async {
  late M3Motion seen;
  await tester.pumpWidget(wrap(Builder(builder: (context) {
    seen = M3Motion.of(context);
    return const SizedBox();
  })));
  return seen;
}

void main() {
  test('springs carry the spec damping and stiffness', () {
    for (final MapEntry(:key, :value) in springTable().entries) {
      final (spring, ratio, stiffness) = value;
      final want = SpringDescription.withDampingRatio(
          mass: 1, stiffness: stiffness, ratio: ratio);
      expect(spring.mass, 1, reason: key);
      expect(spring.stiffness, stiffness, reason: key);
      expect(spring.damping, closeTo(want.damping, 1e-9), reason: key);
    }
  });

  test('both schemes share the effects springs, and the types differ', () {
    final e = M3Motion.expressive;
    final s = M3Motion.standard;
    expect(s.effectsFast, same(e.effectsFast));
    expect(s.effectsDefault, same(e.effectsDefault));
    expect(s.effectsSlow, same(e.effectsSlow));
    expect(e.spatialFast, isNot(isA<M3EffectsSpring>()));
    expect(e.effectsFast, isNot(isA<M3SpatialSpring>()));
  });

  testWidgets('of() is expressive, not reduced, without a scope',
      (tester) async {
    final motion = await _motionIn(tester, (child) => child);
    expect(motion, same(M3Motion.expressive));
    expect(motion.reduced, isFalse);
  });

  testWidgets('a scope picks the scheme', (tester) async {
    final motion = await _motionIn(tester,
        (child) => M3MotionScope(motion: M3Motion.standard, child: child));
    expect(motion, same(M3Motion.standard));
  });

  testWidgets(
      'reduced motion is flagged, and spatial springs stop overshooting',
      (tester) async {
    final motion = await _motionIn(
        tester,
        (child) => MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: M3MotionScope(motion: M3Motion.standard, child: child),
            ));
    expect(motion.reduced, isTrue);
    for (final spring in [
      motion.spatialFast,
      motion.spatialDefault,
      motion.spatialSlow,
    ]) {
      expect(spring.damping * spring.damping,
          greaterThanOrEqualTo(4 * spring.mass * spring.stiffness - 1e-6));
    }
    expect(motion.effectsSlow, same(M3Motion.standard.effectsSlow));
  });
}
