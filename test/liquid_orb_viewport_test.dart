import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/widgets/library/library_hero_artwork.dart';

import 'support/frame_budget.dart';

/// The Library hero orb sits in a SliverToBoxAdapter, so it is never disposed
/// and, before this change, it kept a repeating AnimationController (a frame per
/// vsync, whole scene) running whenever the Library tab was active, scrolled
/// out of view or not.
///
/// Its idle drift (a 2.2 px float, a +-1.4 % breathing, and the shader's slow
/// fluid flow) now rides the ~40 Hz ambient clock, and only while the orb is at
/// least partly inside the Scrollable that holds it. The drift is slow enough
/// for that rate: bounded at ~0.18 px per 25 ms step at idle and ~0.75 px per
/// step in the "thinking" state, against a ~2 px threshold. Touch, squish, tilt
/// and the idle <-> thinking transition are separate controllers and stay at the
/// display rate.

const Size _orb = Size(80, 80);
const Duration _step = Motion.ambientFrame;
final int _perSecond = 1000 ~/ _step.inMilliseconds;

/// The float offset the orb builds for [steps] clock steps of idle time.
double _floatAfter(int steps) {
  final phase = ((_step * steps).inMicroseconds %
          const Duration(milliseconds: 3500).inMicroseconds) /
      const Duration(milliseconds: 3500).inMicroseconds;
  return math.sin(phase * 2 * math.pi) * 2.2;
}

/// The Y translation the orb is currently built with.
double _floatNow(WidgetTester tester) {
  final transform = tester.widget<Transform>(find
      .descendant(
          of: find.byType(LiquidOrb, skipOffstage: false),
          matching: find.byType(Transform, skipOffstage: false))
      .first);
  return transform.transform.getTranslation().y;
}

Widget _scrolling(ScrollController controller, {bool active = true}) =>
    MaterialApp(
      home: Scaffold(
        body: CustomScrollView(
          controller: controller,
          slivers: [
            SliverToBoxAdapter(
              child: Center(child: LiquidOrb(size: _orb, isActive: active)),
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 3000)),
          ],
        ),
      ),
    );

void main() {
  group('LiquidOrbShaderManager', () {
    testWidgets('issues the one-off pipeline warm-up when the program loads',
        (tester) async {
      await tester.runAsync(LiquidOrbShaderManager.ensureLoaded);

      // Headless runs that cannot compile the shader have nothing to warm; the
      // load still completes, which is the point of the best-effort guard.
      if (LiquidOrbShaderManager.program == null) return;
      expect(LiquidOrbShaderManager.pipelineWarmed, isTrue);
    });
  });

  group('LiquidOrb in a scroll view', () {
    testWidgets('in view: frames at the ambient rate, not 120', (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_scrolling(controller));
      await tester.pump();

      final frames =
          await framesRequestedOver(tester, const Duration(seconds: 1));
      expect(frames, inInclusiveRange(_perSecond - 2, _perSecond + 1));
    });

    testWidgets('scrolled out of view: no frames and no clock',
        (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_scrolling(controller));
      await tester.pump();
      expect(AmbientClock.instance.isRunning, isTrue);

      controller.jumpTo(2000);
      await tester.pump();
      await tester.pump(); // the scroll view's own settling frame

      expect(AmbientClock.instance.isRunning, isFalse);
      expect(await framesRequestedOver(tester, const Duration(seconds: 2)), 0);
    });

    testWidgets('back in view it resumes from the phase it left',
        (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_scrolling(controller));
      expect(_floatNow(tester), closeTo(_floatAfter(0), 1e-9));

      await tester.pump(_step * 20);
      expect(_floatNow(tester), closeTo(_floatAfter(20), 1e-9));

      controller.jumpTo(2000);
      await tester.pump();
      await tester.binding.delayed(const Duration(seconds: 5));
      expect(_floatNow(tester), closeTo(_floatAfter(20), 1e-9),
          reason: 'nothing moves while it is out of view');

      controller.jumpTo(0);
      await tester.pump();
      expect(AmbientClock.instance.isRunning, isTrue);
      await tester.pump(_step);
      expect(_floatNow(tester), closeTo(_floatAfter(21), 1e-9),
          reason: 'one step on from where it stopped, not wall-clock time');
    });

    testWidgets('partly in view still counts; fully out does not',
        (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_scrolling(controller));

      controller.jumpTo(70); // 10 of its 80 px are still on screen
      await tester.pump();
      expect(AmbientClock.instance.isRunning, isTrue);

      controller.jumpTo(90); // 10 px past the top edge
      await tester.pump();
      expect(AmbientClock.instance.isRunning, isFalse);
    });

    testWidgets('an inactive tab holds nothing even when in view',
        (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_scrolling(controller, active: false));
      await tester.pump();

      expect(AmbientClock.instance.isRunning, isFalse);
      expect(await framesRequestedOver(tester, const Duration(seconds: 1)), 0);
    });

    testWidgets('touch physics stay at the display rate while pressed',
        (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(_scrolling(controller));
      await tester.pump();

      final press = await tester.startGesture(tester.getCenter(find.byType(LiquidOrb)));
      // The squish spring (380 ms) and the thinking transition (220 ms) are
      // real controllers: a frame per vsync, as before.
      final frames =
          await framesRequestedOver(tester, const Duration(milliseconds: 300));
      expect(frames, greaterThan(30));

      await press.up();
      await tester.pumpAndSettle();
      expect(await framesRequestedOver(tester, const Duration(seconds: 1)),
          inInclusiveRange(_perSecond - 2, _perSecond + 1),
          reason: 'back to the ambient-rate idle once the springs settle');
    });
  });
}
