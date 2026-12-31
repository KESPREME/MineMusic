import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';

/// The motion vocabulary is the one place durations and springs are decided, so
/// the approved values are pinned: a change here moves every screen at once.
void main() {
  group('Motion existing tokens', () {
    test('keep their approved values', () {
      expect(Motion.fast, const Duration(milliseconds: 140));
      expect(Motion.normal, const Duration(milliseconds: 220));
      expect(Motion.emphasized, const Duration(milliseconds: 320));
      expect(Motion.sheet, const Duration(milliseconds: 380));
      expect(Motion.page, const Duration(milliseconds: 420));
      expect(Motion.ambient, const Duration(milliseconds: 900));
      expect(Motion.enter, Curves.easeOutCubic);
      expect(Motion.exit, Curves.easeInCubic);
      expect(Motion.standard, Curves.easeOutCubic);
      expect(Motion.springCurve, Curves.easeOutBack);
      expect(Motion.settle, Curves.easeOutBack);
    });

    test('springs keep their stiffness and damping ratio', () {
      double ratio(SpringDescription s) =>
          s.damping / (2 * math.sqrt(s.mass * s.stiffness));
      expect(Motion.spring.stiffness, 520.0);
      expect(ratio(Motion.spring), closeTo(0.78, 1e-9));
      expect(Motion.springSoft.stiffness, 340.0);
      expect(ratio(Motion.springSoft), closeTo(0.85, 1e-9));
      expect(Motion.springSnappy.mass, 0.8);
      expect(Motion.springSnappy.stiffness, 760.0);
      expect(ratio(Motion.springSnappy), closeTo(0.72, 1e-9));
    });
  });

  group('Motion new tokens', () {
    test('durations', () {
      expect(Motion.colour, const Duration(milliseconds: 600));
      expect(Motion.pageExit, const Duration(milliseconds: 300));
      expect(Motion.ambientFrame, const Duration(milliseconds: 25));
    });

    test('a page leaves faster than it arrives', () {
      expect(Motion.pageExit, lessThan(Motion.page));
    });

    test('pageCurve is the emphasized cubic', () {
      expect(Motion.pageCurve, Curves.easeInOutCubicEmphasized);
    });

    test('panelSpring is the overlay panel spring: k195, critically damped', () {
      // global_music_overlay.dart builds it as
      // SpringDescription(mass: 1, stiffness: 195, damping: 2 * sqrt(195)).
      expect(Motion.panelSpring.mass, 1);
      expect(Motion.panelSpring.stiffness, 195);
      expect(Motion.panelSpring.damping, 2 * math.sqrt(195));
      // Critical damping: c^2 == 4 * m * k.
      expect(
        Motion.panelSpring.damping * Motion.panelSpring.damping,
        closeTo(4 * Motion.panelSpring.mass * Motion.panelSpring.stiffness, 1e-9),
      );
    });
  });

  group('Motion.resolve', () {
    Future<Duration> resolved(
      WidgetTester tester, {
      required Duration duration,
      MediaQueryData? media,
    }) async {
      late Duration out;
      final probe = Builder(builder: (context) {
        out = Motion.resolve(context, duration);
        return const SizedBox.shrink();
      });
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: media == null ? probe : MediaQuery(data: media, child: probe),
        ),
      );
      return out;
    }

    testWidgets('collapses to zero when the platform disables animations',
        (tester) async {
      final d = await resolved(
        tester,
        duration: Motion.page,
        media: const MediaQueryData(disableAnimations: true),
      );
      expect(d, Duration.zero);
    });

    testWidgets('keeps the duration when animations are on', (tester) async {
      final d = await resolved(
        tester,
        duration: Motion.page,
        media: const MediaQueryData(),
      );
      expect(d, Motion.page);
    });

    testWidgets('keeps the duration when there is no MediaQuery',
        (tester) async {
      final d = await resolved(tester, duration: Motion.fast);
      expect(d, Motion.fast);
    });
  });
}
