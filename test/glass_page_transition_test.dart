import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:music_streaming_app/core/navigation/glass_page_transition.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';

// A Pixel-class logical width, so a fraction of the screen is a round number.
const double _w = 800;
const double _h = 600;

const _outKey = ValueKey('outgoing');
const _inKey = ValueKey('incoming');

Widget _page(Key key, Color color) => Scaffold(
      backgroundColor: Colors.transparent,
      body: DecoratedBox(
        key: key,
        decoration: BoxDecoration(color: color),
        child: const SizedBox.expand(),
      ),
    );

/// A MaterialApp whose theme is [theme], showing the outgoing page, with the
/// navigator reachable through [navKey].
Future<GlobalKey<NavigatorState>> _pumpApp(
  WidgetTester tester, {
  required ThemeData theme,
  Color outgoing = const Color(0xFFFF0000),
}) async {
  tester.view.physicalSize = const Size(_w, _h);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final navKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: navKey,
      theme: theme,
      // Above the navigator, so a screenshot includes every route.
      builder: (context, child) =>
          RepaintBoundary(key: const ValueKey('shot'), child: child),
      home: _page(_outKey, outgoing),
    ),
  );
  return navKey;
}

Future<void> _push(
  WidgetTester tester,
  GlobalKey<NavigatorState> navKey, {
  Color incoming = const Color(0xFF00FF00),
  RouteSettings? settings,
}) async {
  navKey.currentState!.push(
    MaterialPageRoute<void>(
      settings: settings,
      builder: (_) => _page(_inKey, incoming),
    ),
  );
  // First frame of the route: its ticker starts at elapsed 0.
  await tester.pump();
}

double _x(WidgetTester tester, Key key) =>
    tester.getTopLeft(find.byKey(key)).dx;

Future<Uint8List> _shot(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('shot')),
  );
  final bytes = await tester.runAsync(() async {
    final ui.Image image = await boundary.toImage();
    final data = await image.toByteData();
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

Color _pixel(Uint8List rgba, int x, int y) {
  final i = (y * _w.toInt() + x) * 4;
  return Color.fromARGB(rgba[i + 3], rgba[i], rgba[i + 1], rgba[i + 2]);
}

void main() {
  final glass = GlassTheme.build(AccentColors.peach);

  group('push', () {
    testWidgets('incoming page slides in from the right on Motion.pageCurve',
        (tester) async {
      final navKey = await _pumpApp(tester, theme: glass);
      await _push(tester, navKey);

      var elapsed = 0;
      for (final fraction in [0.0, 0.25, 0.5, 0.75]) {
        final target = (Motion.page.inMilliseconds * fraction).round();
        await tester.pump(Duration(milliseconds: target - elapsed));
        elapsed = target;
        final expected = _w * (1 - Motion.pageCurve.transform(fraction));
        expect(_x(tester, _inKey), closeTo(expected, 0.5),
            reason: 'incoming x at ${fraction * 100}% of ${Motion.page}');
      }
      await tester.pump(Motion.page - Duration(milliseconds: elapsed));
      expect(_x(tester, _inKey), 0.0);
    });

    testWidgets('outgoing page drifts to -25% of the width, same curve',
        (tester) async {
      final navKey = await _pumpApp(tester, theme: glass);
      await _push(tester, navKey);

      await tester.pump(const Duration(milliseconds: 210));
      expect(_x(tester, _outKey),
          closeTo(-0.25 * _w * Motion.pageCurve.transform(0.5), 0.5));

      // One frame before the route completes (once it has, the page below goes
      // off stage and is no longer laid out).
      await tester.pump(const Duration(milliseconds: 209));
      expect(_x(tester, _outKey), closeTo(-0.25 * _w, 1.0));
    });

    testWidgets('no fade, opacity or colour box wraps either page',
        (tester) async {
      final navKey = await _pumpApp(tester, theme: glass);
      await _push(tester, navKey);
      await tester.pump(const Duration(milliseconds: 210));

      for (final key in [_inKey, _outKey]) {
        for (final type in [FadeTransition, Opacity, AnimatedOpacity]) {
          expect(
            find.ancestor(of: find.byKey(key), matching: find.byType(type)),
            findsNothing,
            reason: '$type must not sit above $key (glass lenses go flat)',
          );
        }
        expect(
          find.ancestor(of: find.byKey(key), matching: find.byType(ColoredBox)),
          findsNothing,
          reason: 'no full-screen colour box behind $key',
        );
      }
    });

    testWidgets('the default Android transition fails the same check',
        (tester) async {
      // Guards the test above: it must be able to see what it forbids.
      final navKey = await _pumpApp(tester, theme: ThemeData.dark());
      await _push(tester, navKey);
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.ancestor(
            of: find.byKey(_inKey), matching: find.byType(FadeTransition)),
        findsWidgets,
      );
    });

    testWidgets('settles to rest with nothing left behind', (tester) async {
      // Settled, the pushed page is what it always was: no layer stays behind.
      final navKey = await _pumpApp(tester, theme: glass);
      await _push(tester, navKey);
      await tester.pumpAndSettle();
      expect(_x(tester, _inKey), 0.0);
      expect(find.byType(FadeTransition), findsNothing);
      expect(navKey.currentState!.canPop(), isTrue);
    });
  });

  group('pop', () {
    testWidgets('mirrors the push in Motion.pageExit', (tester) async {
      final navKey = await _pumpApp(tester, theme: glass);
      await _push(tester, navKey);
      await tester.pumpAndSettle();

      navKey.currentState!.pop();
      await tester.pump();

      var elapsed = 0;
      for (final fraction in [0.0, 0.25, 0.5, 0.75]) {
        final target = (Motion.pageExit.inMilliseconds * fraction).round();
        await tester.pump(Duration(milliseconds: target - elapsed));
        elapsed = target;
        final curve = Motion.pageCurve.transform(fraction);
        // The leaving page follows the push path backwards: the same curve
        // read the other way, so it leaves the way it arrived.
        expect(_x(tester, _inKey), closeTo(_w * curve, 0.5),
            reason: 'leaving x at ${fraction * 100}%');
        // The page below returns from -25% on the same curve.
        expect(_x(tester, _outKey), closeTo(-0.25 * _w * (1 - curve), 0.5),
            reason: 'returning x at ${fraction * 100}%');
      }

      await tester.pump(Motion.pageExit - Duration(milliseconds: elapsed));
      // The route is removed a frame or two after its animation ends.
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byKey(_inKey), findsNothing,
          reason: 'gone after 300 ms, not the 420 ms of a push');
      expect(_x(tester, _outKey), 0.0);
    });

    testWidgets('is shorter than the push', (tester) async {
      expect(Motion.pageExit, lessThan(Motion.page));
      const builder = GlassPageTransitionsBuilder();
      expect(builder.transitionDuration, Motion.page);
      expect(builder.reverseTransitionDuration, Motion.pageExit);
    });
  });

  group('transparent shell page', () {
    const backdropColor = Color(0xFF0000FF);
    final themed = glass.copyWith(
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          TargetPlatform.android: GlassPageTransitionsBuilder(
            backdropBuilder: (_) => const ColoredBox(color: backdropColor),
          ),
        },
      ),
    );

    Future<Color> overlapPixel(
      WidgetTester tester, {
      required RouteSettings? settings,
    }) async {
      final navKey = await _pumpApp(tester, theme: themed);
      // The incoming page paints nothing of its own: transparent at rest.
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => const Scaffold(
            key: _inKey,
            backgroundColor: Colors.transparent,
            body: SizedBox.expand(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 210));

      final c = Motion.pageCurve.transform(0.5);
      final incomingLeft = _w * (1 - c);
      final outgoingRight = _w * (1 - 0.25 * c);
      final x = ((incomingLeft + outgoingRight) / 2).round();
      expect(incomingLeft, lessThan(outgoingRight),
          reason: 'sample is in the overlap');
      final shot = await _shot(tester);
      return _pixel(shot, x, 300);
    }

    testWidgets('shows the backdrop, not the outgoing page, where they overlap',
        (tester) async {
      final pixel = await overlapPixel(
        tester,
        settings: const RouteSettings(arguments: TransparentAtRest()),
      );
      expect(pixel, backdropColor);
    });

    testWidgets('an unmarked page paints nothing extra (opaque pages pay no cost)',
        (tester) async {
      final pixel = await overlapPixel(tester, settings: null);
      expect(pixel, const Color(0xFFFF0000),
          reason: 'the outgoing page shows through a transparent unmarked page');
    });

    testWidgets('the backdrop leaves once the route has settled',
        (tester) async {
      final navKey = await _pumpApp(tester, theme: themed);
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(arguments: TransparentAtRest()),
          builder: (_) => _page(_inKey, const Color(0x00000000)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == backdropColor),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == backdropColor),
        findsNothing,
        reason: 'at rest the shell draws its own backdrop, not a second one',
      );
    });
  });

  group('reduce motion', () {
    testWidgets('pushes and pops with no slide at all', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      final navKey = await _pumpApp(tester, theme: glass);
      await _push(tester, navKey);
      // The very first frame already shows the end state.
      expect(_x(tester, _inKey), 0.0);
      expect(find.byType(FadeTransition), findsNothing);

      navKey.currentState!.pop();
      await tester.pump();
      expect(find.byKey(_inKey), findsNothing);
      expect(_x(tester, _outKey), 0.0);
    });

    testWidgets('durations collapse to zero', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      const builder = GlassPageTransitionsBuilder();
      expect(builder.transitionDuration, Duration.zero);
      expect(builder.reverseTransitionDuration, Duration.zero);
    });
  });

  group('theme wiring', () {
    test('glass: Android gets the slide, every other platform keeps its own', () {
      final builders = glass.pageTransitionsTheme.builders;
      final defaults = const PageTransitionsTheme().builders;
      expect(builders[TargetPlatform.android], isA<GlassPageTransitionsBuilder>());
      for (final p in TargetPlatform.values) {
        if (p == TargetPlatform.android) continue;
        expect(builders[p]?.runtimeType, defaults[p]?.runtimeType,
            reason: '$p must be what it was before');
      }
    });

    test('Material You: the transition theme is exactly the default', () {
      final myTheme =
          GlassTheme.build(AccentColors.peach, glassPageTransitions: false);
      expect(myTheme.pageTransitionsTheme, ThemeData().pageTransitionsTheme);
      expect(
        myTheme.pageTransitionsTheme.builders[TargetPlatform.android],
        isNot(isA<GlassPageTransitionsBuilder>()),
      );
    });
  });
}
