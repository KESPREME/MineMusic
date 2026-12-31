import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_loop.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/widgets/library/library_hero_artwork.dart';

/// The Liquid Orb's idle loop has no seam where it wraps (value 1 -> 0).
///
/// The equalizer icon had one (8eeda60): its sines ran 1.6, 2.3 and 1.9 cycles
/// per loop, so the bars snapped when the loop restarted. The orb derives three
/// things from its idle loop, and none of them can:
///
/// * float, `sin(2 pi v) * 2.2` px: exactly one cycle per loop, 0 at both ends.
/// * breathing, `1 + cos(2 pi v) * 0.014`: exactly one cycle per loop, 1 at
///   both ends.
/// * the shader's flow time: not a function of the loop value at all. It sums
///   the loop's elapsed time, which never wraps, so it has no seam to find.
///
/// Measured at the wrap, for the hero's 160 x 150 dp orb (1 uv = 75 dp), the
/// pose at the end of a loop differs from the pose at its start by:
/// float 5.4e-16 px, breathing 0 (cos 2 pi = 1 in doubles), shader time 0
/// beyond its ordinary 25 ms step (<= ~0.18 dp of flow at idle, the same as any
/// other step). All far under the 0.5 px / 0.5 % the plan allows.
///
/// If a formula changes to a non-whole number of cycles per [_period] (a
/// `sin(2 pi v * 1.6)`, say) these fail; lengthen the loop to a whole-cycle
/// multiple the way [AmbientPeriod.equalizerIcon] does.

const Size _orb = Size(160, 150);
const Duration _step = Motion.ambientFrame;
const Duration _period = AmbientPeriod.orbIdle;
final int _stepsPerPeriod = _period.inMicroseconds ~/ _step.inMicroseconds;

/// Most the float can move in one step: the sine's steepest slope, 2.2 px *
/// 2 pi per loop, over [_stepsPerPeriod] steps.
final double _maxFloatPerStep = 2.2 * 2 * math.pi / _stepsPerPeriod;

/// Same for the breathing scale (+-1.4 %).
final double _maxScalePerStep = 0.014 * 2 * math.pi / _stepsPerPeriod;

/// What the shader's uTime gains per step: the step, in seconds. (The shader
/// scales it by its own 0.27 idle speed.)
final double _shaderTimePerStep = _step.inMicroseconds / 1e6;

class _Pose {
  const _Pose(this.floatY, this.scale, this.shaderTime);
  final double floatY;
  final double scale;
  final double shaderTime;
}

/// The idle pose the orb is currently built with.
_Pose _poseNow(WidgetTester tester) {
  final transforms = tester
      .widgetList<Transform>(find.descendant(
          of: find.byType(LiquidOrb), matching: find.byType(Transform)))
      .toList();
  // Outermost first: Transform.translate (float), then Transform.scale.
  final floatY = transforms[0].transform.getTranslation().y;
  final scale = transforms[1].transform.entry(0, 0);

  final painter = tester
      .widgetList<CustomPaint>(find.descendant(
          of: find.byType(LiquidOrb), matching: find.byType(CustomPaint)))
      .map((paint) => paint.painter)
      .firstWhere((p) => p.runtimeType.toString() == '_LiquidOrbPainter');
  final time = (painter! as dynamic).time as double;
  return _Pose(floatY, scale, time);
}

Future<void> _pumpOrb(WidgetTester tester) async {
  await tester.pumpWidget(const MaterialApp(
    home: Center(child: LiquidOrb(size: _orb)),
  ));
}

void main() {
  test('the loop is whole steps long, so a wrap lands on a step', () {
    expect(_period.inMicroseconds % _step.inMicroseconds, 0);
  });

  testWidgets('the pose at the end of a loop is the pose at its start',
      (tester) async {
    await _pumpOrb(tester);
    final start = _poseNow(tester);

    await tester.pump(_period);
    final end = _poseNow(tester);

    expect((end.floatY - start.floatY).abs(), lessThan(0.01));
    expect((end.scale - start.scale).abs(), lessThan(0.005));
    expect(end.shaderTime - start.shaderTime,
        closeTo(_period.inMicroseconds / 1e6, 1e-9),
        reason: 'the flow runs on elapsed time: it carries on through a wrap');
  });

  testWidgets('the poses either side of a wrap are mirror images',
      (tester) async {
    await _pumpOrb(tester);

    await tester.pump(_period - _step);
    final before = _poseNow(tester);
    await tester.pump(_step);
    final atWrap = _poseNow(tester);
    await tester.pump(_step);
    final after = _poseNow(tester);

    // sin is odd and cos is even about the wrap: a seam would break either.
    expect(before.floatY, closeTo(-after.floatY, 1e-9));
    expect(before.scale, closeTo(after.scale, 1e-9));
    expect(atWrap.floatY, closeTo(0, 1e-9));
    expect(atWrap.scale, closeTo(1.014, 1e-9), reason: 'the breathing peaks at the wrap');
  });

  testWidgets(
      'no step of three loops, wraps included, moves more than a step may',
      (tester) async {
    await _pumpOrb(tester);

    var previous = _poseNow(tester);
    var largestFloat = 0.0;
    var largestScale = 0.0;
    var wrapFloat = 0.0;
    var wrapScale = 0.0;
    for (var i = 1; i <= _stepsPerPeriod * 3; i++) {
      await tester.pump(_step);
      final pose = _poseNow(tester);

      final dFloat = (pose.floatY - previous.floatY).abs();
      final dScale = (pose.scale - previous.scale).abs();
      expect(dFloat, lessThanOrEqualTo(_maxFloatPerStep + 1e-9),
          reason: 'float, step $i');
      expect(dScale, lessThanOrEqualTo(_maxScalePerStep + 1e-9),
          reason: 'breathing, step $i');
      expect(pose.shaderTime - previous.shaderTime,
          closeTo(_shaderTimePerStep, 1e-9),
          reason: 'shader time, step $i');

      largestFloat = math.max(largestFloat, dFloat);
      largestScale = math.max(largestScale, dScale);
      if (i % _stepsPerPeriod == 0) {
        wrapFloat = math.max(wrapFloat, dFloat);
        wrapScale = math.max(wrapScale, dScale);
      }
      previous = pose;
    }

    // The ordinary steps are as large as the ones that cross a wrap: the wrap
    // is not special. (And both are far under 0.5 px / 0.5 %.)
    expect(wrapFloat, lessThanOrEqualTo(largestFloat));
    expect(wrapScale, lessThanOrEqualTo(largestScale));
    expect(largestFloat, lessThan(0.5));
    expect(largestScale, lessThan(0.005));
  });

  testWidgets('over every step of a loop the pose is the one the orb always had',
      (tester) async {
    await _pumpOrb(tester);

    for (var i = 0; i <= _stepsPerPeriod * 2; i++) {
      final value =
          (_step * i).inMicroseconds % _period.inMicroseconds / _period.inMicroseconds;
      final pose = _poseNow(tester);
      expect(pose.floatY, closeTo(math.sin(value * 2 * math.pi) * 2.2, 1e-9),
          reason: 'float, step $i');
      expect(pose.scale, closeTo(1 + math.cos(value * 2 * math.pi) * 0.014, 1e-9),
          reason: 'breathing, step $i');
      await tester.pump(_step);
    }
  });
}
