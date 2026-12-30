import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/motion/m3_spring.dart';
import 'package:music_streaming_app/m3/tokens/m3_motion.dart';

import 'm3_motion_test.dart' show springTable;

/// Value and velocity of a unit spring from 0 towards 1, start velocity [v0],
/// worked out here so the class under test is not its own oracle.
(double, double) _closedForm(
    double ratio, double stiffness, double v0, double t) {
  final w = math.sqrt(stiffness);
  const d0 = -1.0;
  if (ratio >= 1) {
    final c = v0 + w * d0;
    final e = math.exp(-w * t);
    return (1 + (d0 + c * t) * e, (v0 - w * c * t) * e);
  }
  final a = ratio * w;
  final wd = w * math.sqrt(1 - ratio * ratio);
  final e = math.exp(-a * t);
  final cos = math.cos(wd * t);
  final sin = math.sin(wd * t);
  return (
    1 + e * (d0 * cos + (v0 + a * d0) / wd * sin),
    e * (v0 * cos - (a * v0 + stiffness * d0) / wd * sin),
  );
}

/// Never early: keeps the spring moving through every sample.
const _exact = Tolerance(distance: 1e-10, velocity: 1e-10);

M3Spring _spring(WidgetTester tester,
    {double value = 0, Tolerance tolerance = M3Spring.unit}) {
  final spring =
      M3Spring(vsync: const TestVSync(), value: value, tolerance: tolerance);
  addTearDown(spring.dispose);
  return spring;
}

/// Pumps [step] frames until the spring rests, returning every value seen.
Future<List<double>> _run(WidgetTester tester, M3Spring spring,
    {Duration step = const Duration(milliseconds: 4)}) async {
  final seen = <double>[];
  for (var i = 0; i < 2000 && spring.isAnimating; i++) {
    await tester.pump(step);
    seen.add(spring.value);
  }
  expect(spring.isAnimating, isFalse, reason: 'never settled');
  return seen;
}

void main() {
  testWidgets('value and velocity follow the closed form for all nine springs',
      (tester) async {
    for (final MapEntry(:key, :value) in springTable().entries) {
      final (description, ratio, stiffness) = value;
      for (final v0 in [0.0, 6.0]) {
        final spring = _spring(tester, tolerance: _exact);
        spring.animateTo(1, description, velocity: v0);
        await tester.pump();
        for (var i = 1; i <= 20; i++) {
          await tester.pump(const Duration(milliseconds: 7));
          final (x, v) = _closedForm(ratio, stiffness, v0, i * 0.007);
          expect(spring.value, closeTo(x, 1e-6), reason: '$key v0=$v0 #$i');
          expect(spring.velocity, closeTo(v, 1e-5), reason: '$key v0=$v0 #$i');
        }
        spring.jumpTo(0);
      }
    }
  });

  testWidgets('effects springs never pass the target from rest',
      (tester) async {
    final m = M3Motion.expressive;
    for (final description in [
      m.effectsFast,
      m.effectsDefault,
      m.effectsSlow,
    ]) {
      final up = _spring(tester);
      up.animateTo(1, description);
      expect((await _run(tester, up)).reduce(math.max), lessThanOrEqualTo(1));
      final down = _spring(tester, value: 1);
      down.animateTo(0, description);
      expect(
          (await _run(tester, down)).reduce(math.min), greaterThanOrEqualTo(0));
    }
  });

  testWidgets('expressive fast overshoots by 5 to 12 percent', (tester) async {
    final spring = _spring(tester);
    spring.animateTo(1, M3Motion.expressive.spatialFast);
    final peak = (await _run(tester, spring)).reduce(math.max);
    expect(peak - 1, inInclusiveRange(0.05, 0.12));
  });

  testWidgets('retarget mid-flight keeps position and velocity',
      (tester) async {
    const h = Duration(microseconds: 100);
    final spring = _spring(tester);
    spring.animateTo(1, M3Motion.expressive.spatialDefault);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60) - h);
    final before = spring.value;
    await tester.pump(h);
    final at = spring.value;
    final velocity = spring.velocity;

    spring.animateTo(0, M3Motion.expressive.spatialSlow);
    expect(spring.value, at);
    expect(spring.velocity, velocity);
    expect(spring.target, 0);

    await tester.pump(h);
    final left = (at - before) / 1e-4;
    final right = (spring.value - at) / 1e-4;
    expect(left, greaterThan(2), reason: 'the retarget must be mid-flight');
    expect(right, closeTo(left, 0.3));
    await _run(tester, spring);
    expect(spring.value, 0);
  });

  testWidgets('retargeting on every frame still moves', (tester) async {
    final spring = _spring(tester);
    spring.animateTo(1, M3Motion.expressive.spatialDefault);
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      spring.animateTo(1, M3Motion.expressive.spatialDefault);
    }
    expect(spring.value, greaterThan(0.8));
    spring.jumpTo(0);
  });

  testWidgets('lands exactly on the target and then stops ticking',
      (tester) async {
    final spring = _spring(tester);
    var ticks = 0;
    spring.addListener(() => ticks++);
    spring.animateTo(1, M3Motion.expressive.spatialDefault);
    expect(spring.isAnimating, isTrue);
    await _run(tester, spring);
    expect(spring.value, 1);
    expect(spring.velocity, 0);

    final settled = ticks;
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(ticks, settled);
  });

  testWidgets('animating to where it already rests does not tick',
      (tester) async {
    final spring = _spring(tester, value: 0.4);
    spring.animateTo(0.4, M3Motion.expressive.spatialDefault);
    expect(spring.isAnimating, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a fling leaves with its start velocity and comes back',
      (tester) async {
    final spring = _spring(tester);
    spring.animateTo(0, M3Motion.expressive.spatialDefault, velocity: -8);
    expect(spring.velocity, -8);
    final seen = await _run(tester, spring);
    expect(seen.reduce(math.min), lessThan(-0.1));
    expect(spring.value, 0);
  });

  testWidgets('a pixel tolerance stops a long travel sooner', (tester) async {
    Future<int> frames(Tolerance tolerance) async {
      final spring = _spring(tester, tolerance: tolerance);
      spring.animateTo(300, M3Motion.expressive.spatialDefault);
      final seen = await _run(tester, spring);
      expect(spring.value, 300);
      return seen.length;
    }

    expect(
        await frames(M3Spring.pixels), lessThan(await frames(M3Spring.unit)));
  });

  testWidgets('jumpTo stops and reports the new value', (tester) async {
    final spring = _spring(tester);
    spring.animateTo(1, M3Motion.expressive.spatialDefault);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    var told = 0;
    spring.addListener(() => told++);
    spring.jumpTo(0.25);
    expect(spring.value, 0.25);
    expect(spring.target, 0.25);
    expect(spring.velocity, 0);
    expect(spring.isAnimating, isFalse);
    expect(told, 1);
  });

  testWidgets('a muted TickerMode holds it still', (tester) async {
    final key = GlobalKey<_HostState>();
    Widget app(bool enabled) =>
        TickerMode(enabled: enabled, child: _Host(key: key));
    await tester.pumpWidget(app(false));
    final spring = key.currentState!.spring;
    spring.animateTo(1, M3Motion.expressive.spatialDefault);
    await tester.pump(const Duration(milliseconds: 100));
    expect(spring.value, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    expect(spring.value, 1);
  });
}

class _Host extends StatefulWidget {
  const _Host({super.key});

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with SingleTickerProviderStateMixin {
  late final M3Spring spring = M3Spring(vsync: this);

  @override
  void dispose() {
    spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
