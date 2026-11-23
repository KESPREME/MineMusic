import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/presentation/explore/explore_tokens.dart';
import 'package:music_streaming_app/presentation/explore/explore_vinyl.dart';

import 'support/frame_budget.dart';

/// The two loops on the Explore wheel's active row: the spinning vinyl and the
/// micro equalizer in its Play pill.
///
/// Each moves at the ambient rate (~40 Hz) only because its fastest-moving
/// point travels no more than ~2 logical px per step at its rendered size (the
/// numbers are asserted below, so a larger disc or a faster spin fails here and
/// has to go back to the display rate on purpose). Both used to repeat() an
/// AnimationController, which on Impeller submits a whole-scene frame on every
/// vsync for as long as the row plays.

const double _maxPxPerStep = 2.0;
final double _stepSeconds =
    Motion.ambientFrame.inMicroseconds / Duration.microsecondsPerSecond;
final int _perSecond = 1000 ~/ Motion.ambientFrame.inMilliseconds;

Widget _app(Widget child) => MaterialApp(
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  group('the 2 px per step rule', () {
    test('the 76 dp vinyl rim moves under 2 px per step', () {
      const radius = ExploreTokens.pillDiscSize / 2;
      final rimSpeed =
          2 * pi * radius / (ExploreTokens.spinDuration.inMilliseconds / 1000);
      expect(rimSpeed * _stepSeconds, lessThanOrEqualTo(_maxPxPerStep));
    });

    test('the micro equalizer bar tip moves under 2 px per step', () {
      // Height = 6 + 10 * |sin(pi * (v + i/n))|; fastest where |cos| = 1.
      const amplitude = 10.0;
      final tipSpeed =
          amplitude * pi / (ExploreTokens.eqLoop.inMilliseconds / 1000);
      expect(tipSpeed * _stepSeconds, lessThanOrEqualTo(_maxPxPerStep));
    });
  });

  group('VinylDisc', () {
    testWidgets('spinning asks for frames at the ambient rate, not 120',
        (tester) async {
      await tester.pumpWidget(_app(const VinylDisc(
          imageUrl: '', size: ExploreTokens.pillDiscSize, spinning: true)));
      await tester.pump();

      final frames =
          await framesRequestedOver(tester, const Duration(seconds: 1));
      expect(frames, inInclusiveRange(_perSecond - 2, _perSecond + 1));
    });

    testWidgets('turns on the 8 s period it always had', (tester) async {
      await tester.pumpWidget(_app(const VinylDisc(
          imageUrl: '', size: ExploreTokens.pillDiscSize, spinning: true)));
      final spin = tester.widget<RotationTransition>(
          find.byKey(const ValueKey('vinyl_spin')));
      expect(spin.turns.value, 0, reason: 'starts upright, as it did');

      final turned = Motion.ambientFrame * 10;
      await tester.pump(turned);
      final period = ExploreTokens.spinDuration.inMilliseconds;
      expect(spin.turns.value, closeTo(turned.inMilliseconds / period, 1e-9));
    });

    testWidgets('a disc that is not spinning is static and asks for nothing',
        (tester) async {
      await tester.pumpWidget(_app(const VinylDisc(
          imageUrl: '', size: ExploreTokens.vinylSize, spinning: false)));
      await tester.pump();

      expect(find.byKey(const ValueKey('vinyl_spin')), findsNothing);
      expect(AmbientClock.instance.isRunning, isFalse);
      expect(await framesRequestedOver(tester, const Duration(seconds: 1)), 0);
    });

    testWidgets('pausing lets the clock go; resuming turns on from there',
        (tester) async {
      Widget tree(bool spinning) => _app(VinylDisc(
          imageUrl: '', size: ExploreTokens.pillDiscSize, spinning: spinning));

      await tester.pumpWidget(tree(true));
      await tester.pump(Motion.ambientFrame * 6);
      await tester.pumpWidget(tree(false));
      expect(AmbientClock.instance.isRunning, isFalse);

      await tester.pumpWidget(tree(true));
      final spin = tester.widget<RotationTransition>(
          find.byKey(const ValueKey('vinyl_spin')));
      expect(
          spin.turns.value,
          closeTo(
              (Motion.ambientFrame * 6).inMilliseconds /
                  ExploreTokens.spinDuration.inMilliseconds,
              1e-9),
          reason: 'the time already turned is kept, as the controller did');
    });

    testWidgets('under the open player (tickers off) it stops',
        (tester) async {
      await tester.pumpWidget(_app(const TickerMode(
        enabled: false,
        child: VinylDisc(
            imageUrl: '', size: ExploreTokens.pillDiscSize, spinning: true),
      )));
      await tester.pump();

      expect(AmbientClock.instance.isRunning, isFalse);
      expect(await framesRequestedOver(tester, const Duration(seconds: 1)), 0);
    });
  });

  group('MicroEqualizer', () {
    double barHeight(WidgetTester tester, int i) =>
        tester.getSize(find.byKey(ValueKey('eq_bar_$i'))).height;

    testWidgets('asks for frames at the ambient rate, not 120', (tester) async {
      await tester.pumpWidget(_app(const MicroEqualizer(color: Colors.white)));
      await tester.pump();

      final frames =
          await framesRequestedOver(tester, const Duration(seconds: 1));
      expect(frames, inInclusiveRange(_perSecond - 2, _perSecond + 1));
    });

    testWidgets('bars follow the same 700 ms curve', (tester) async {
      await tester.pumpWidget(_app(const MicroEqualizer(color: Colors.white)));
      expect(barHeight(tester, 0), closeTo(6, 1e-9));
      expect(barHeight(tester, 1), closeTo(6 + 10 * sin(pi / 4), 1e-9));

      final elapsed = Motion.ambientFrame * 7;
      await tester.pump(elapsed);
      final v = elapsed.inMilliseconds / 700;
      for (var i = 0; i < 4; i++) {
        expect(barHeight(tester, i),
            closeTo(6 + 10 * sin(pi * (v + i / 4)).abs(), 1e-9),
            reason: 'bar $i');
      }
    });

    testWidgets('stops when its subtree is covered', (tester) async {
      await tester.pumpWidget(_app(const TickerMode(
        enabled: false,
        child: MicroEqualizer(color: Colors.white),
      )));
      await tester.pump();

      expect(AmbientClock.instance.isRunning, isFalse);
      expect(await framesRequestedOver(tester, const Duration(seconds: 1)), 0);
    });
  });
}
