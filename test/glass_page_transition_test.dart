import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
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

  group('system back gesture (Android predictive back)', () {
    // The platform side of the gesture: what MainActivity sends over
    // `flutter/backgesture`. Returns what the framework answered to the start
    // message (true: a route took the gesture), null for the other messages.
    Future<bool?> send(
      WidgetTester tester,
      String method, [
      Map<String, Object?>? arguments,
    ]) async {
      bool? answer;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/backgesture',
        const StandardMethodCodec()
            .encodeMethodCall(MethodCall(method, arguments)),
        (ByteData? reply) {
          if (reply == null) return;
          final decoded = const StandardMethodCodec().decodeEnvelope(reply);
          if (decoded is bool) answer = decoded;
        },
      );
      return answer;
    }

    Future<bool?> start(WidgetTester tester, {bool button = false}) =>
        send(tester, 'startBackGesture', {
          // No touch point means the back button, not a finger.
          if (!button) 'touchOffset': <double>[5.0, 300.0],
          'progress': 0.0,
          'swipeEdge': 0,
        });

    Future<void> drag(WidgetTester tester, double progress) async {
      await send(tester, 'updateBackGestureProgress', {
        'x': 100.0,
        'y': 300.0,
        'progress': progress,
        'swipeEdge': 0,
      });
      await tester.pump();
    }

    Future<GlobalKey<NavigatorState>> pushed(
      WidgetTester tester, {
      ThemeData? theme,
    }) async {
      final navKey = await _pumpApp(tester, theme: theme ?? glass);
      await _push(tester, navKey);
      await tester.pumpAndSettle();
      return navKey;
    }

    testWidgets('the page and the page below follow the finger one to one',
        (tester) async {
      await pushed(tester);

      expect(await start(tester), isTrue,
          reason: 'a finger on a pushed page starts the gesture');
      await tester.pump();

      // progress is how far the finger has gone, so the page is that far right
      // of rest. Linear: the finger is the curve, not Motion.pageCurve.
      await drag(tester, 0.3);
      expect(_x(tester, _inKey), closeTo(0.3 * _w, 0.5));
      // The page below has the same share of its drift left: 0.7 of -25%.
      expect(_x(tester, _outKey), closeTo(-0.25 * _w * 0.7, 0.5));

      await drag(tester, 0.6);
      expect(_x(tester, _inKey), closeTo(0.6 * _w, 0.5));
      expect(_x(tester, _outKey), closeTo(-0.25 * _w * 0.4, 0.5));

      // Back the way it came, still 1:1.
      await drag(tester, 0.1);
      expect(_x(tester, _inKey), closeTo(0.1 * _w, 0.5));

      await send(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
    });

    testWidgets('cancel returns the page to rest and keeps the route',
        (tester) async {
      final navKey = await pushed(tester);

      await start(tester);
      await drag(tester, 0.3);
      await send(tester, 'cancelBackGesture');

      // Continues from the finger, not from the edge: progress is made and the
      // page has not yet reached rest.
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(_x(tester, _inKey), lessThan(0.3 * _w));
      expect(_x(tester, _inKey), greaterThan(0.0));

      await tester.pumpAndSettle();
      expect(_x(tester, _inKey), 0.0);
      expect(find.byKey(_inKey), findsOneWidget);
      expect(navKey.currentState!.canPop(), isTrue);
      expect(navKey.currentState!.userGestureInProgress, isFalse);
      // The gesture is over: an ordinary pop is back on the curve, not linear.
      navKey.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(_x(tester, _inKey),
          closeTo(_w * Motion.pageCurve.transform(0.5), 0.5));
      await tester.pumpAndSettle();
      expect(find.byKey(_inKey), findsNothing);
    });

    testWidgets('commit pops from where the finger left, without a jump',
        (tester) async {
      final navKey = await pushed(tester);

      await start(tester);
      await drag(tester, 0.3);
      final fingerIn = _x(tester, _inKey);
      final fingerOut = _x(tester, _outKey);
      expect(fingerIn, closeTo(0.3 * _w, 0.5));

      await send(tester, 'commitBackGesture');
      var lastIn = fingerIn;
      var lastOut = fingerOut;
      for (var i = 0; i < 40 && find.byKey(_inKey).evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byKey(_inKey).evaluate().isEmpty) break;
        final inX = _x(tester, _inKey);
        final outX = _x(tester, _outKey);
        // Out to the right, the page below back toward 0: never back to a
        // position it has already left, never a step of more than a frame's
        // share of the remaining run.
        expect(inX, greaterThanOrEqualTo(lastIn - 0.5),
            reason: 'page jumped back at frame $i');
        expect(outX, greaterThanOrEqualTo(lastOut - 0.5),
            reason: 'page below jumped back at frame $i');
        expect(inX - lastIn, lessThan(0.25 * _w),
            reason: 'page jumped forward at frame $i');
        lastIn = inX;
        lastOut = outX;
      }
      await tester.pumpAndSettle();
      expect(find.byKey(_inKey), findsNothing);
      expect(_x(tester, _outKey), 0.0);
      expect(navKey.currentState!.canPop(), isFalse);
      expect(navKey.currentState!.userGestureInProgress, isFalse,
          reason: 'the gesture flag must come down when the pop has run out');
    });

    testWidgets('the first frame after commit is where the finger was',
        (tester) async {
      await pushed(tester);
      await start(tester);
      await drag(tester, 0.3);

      await send(tester, 'commitBackGesture');
      await tester.pump(const Duration(milliseconds: 1));
      expect(_x(tester, _inKey), closeTo(0.3 * _w, 0.05 * _w),
          reason: 'the pop must continue from the finger, not restart at rest');
      expect(_x(tester, _outKey), closeTo(-0.25 * _w * 0.7, 0.05 * _w));
      await tester.pumpAndSettle();
    });

    testWidgets('a back-button event is not taken as a gesture',
        (tester) async {
      final navKey = await pushed(tester);

      expect(await start(tester, button: true), isFalse);
      await tester.pump();
      expect(_x(tester, _inKey), 0.0, reason: 'nothing tracks a button press');

      // The binding then pops the ordinary way, exactly as the 3-button bar does.
      await send(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.byKey(_inKey), findsNothing);
      expect(navKey.currentState!.canPop(), isFalse);
    });

    testWidgets('the system back route still pops the page', (tester) async {
      final navKey = await pushed(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(_inKey), findsNothing);
      expect(navKey.currentState!.canPop(), isFalse);
    });

    testWidgets('only the top page takes the gesture, one pop per gesture',
        (tester) async {
      final navKey = await _pumpApp(tester, theme: glass);
      await _push(tester, navKey, incoming: const Color(0xFF00FF00));
      await tester.pumpAndSettle();
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => _page(const ValueKey('third'), const Color(0xFF0000FF)),
        ),
      );
      await tester.pumpAndSettle();

      for (final remaining in [_inKey, _outKey]) {
        expect(await start(tester), isTrue);
        await drag(tester, 0.4);
        await send(tester, 'commitBackGesture');
        await tester.pumpAndSettle();
        expect(find.byKey(remaining), findsOneWidget);
      }
      expect(navKey.currentState!.canPop(), isFalse);
    });

    testWidgets('the home page, with nothing to go back to, does not take it',
        (tester) async {
      await _pumpApp(tester, theme: glass);
      expect(await start(tester), isFalse);
    });

    testWidgets('reduce motion: the gesture still pops, and nothing moves',
        (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      final navKey = await pushed(tester);
      expect(await start(tester), isTrue);
      await drag(tester, 0.3);
      expect(_x(tester, _inKey), 0.0, reason: 'no transform under reduce motion');

      await send(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.byKey(_inKey), findsNothing);
      expect(navKey.currentState!.canPop(), isFalse);
      expect(navKey.currentState!.userGestureInProgress, isFalse);
    });

    testWidgets('Material You keeps the framework preview', (tester) async {
      await pushed(
        tester,
        theme: GlassTheme.build(AccentColors.peach, glassPageTransitions: false),
      );
      expect(await start(tester), isTrue);
      await drag(tester, 0.35);
      await tester.pumpAndSettle();
      expect(_x(tester, _inKey), greaterThan(0.0));
      await send(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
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
