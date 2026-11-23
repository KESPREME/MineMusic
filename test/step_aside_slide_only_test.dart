import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';

/// THE GLASS NEVER FADES (CONTEXT invariant 17).
///
/// The nav bar and the mini pill are backdrop lenses. A translucent layer above
/// one flattens the glass for as long as it is translucent, and costs an
/// offscreen layer every frame. So when a sheet or dialog opens they step aside
/// by sliding only, and the slide has to carry them completely off the screen
/// on its own: a fraction of their own height does not clear the edge for the
/// pill that floats above the nav bar.

class _Probe extends CustomPainter {
  int paints = 0;

  @override
  void paint(Canvas canvas, Size size) => paints++;

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

void main() {
  setUp(ModalRouteTracker.debugReset);

  const pill = ValueKey('pill');
  const screenHeight = 800.0;
  late _Probe probe;
  late BuildContext homeContext;

  Future<void> pumpApp(
    WidgetTester tester, {
    double bottom = 0,
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = const Size(400, screenHeight);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    probe = _Probe();
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [ModalRouteTracker.shell],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: Stack(children: [
          child!,
          Positioned(
            left: 0,
            right: 0,
            bottom: bottom,
            child: StepAsideForModals(
              child: SizedBox(key: pill, height: 60, child: CustomPaint(painter: probe)),
            ),
          ),
        ]),
      ),
      home: Builder(builder: (c) {
        homeContext = c;
        return const Scaffold(body: SizedBox());
      }),
    ));
  }

  Future<void> openSheet(WidgetTester tester) async {
    showModalBottomSheet<void>(
      context: homeContext,
      builder: (_) => const SizedBox(height: 200),
    );
    await tester.pump();
  }

  Future<void> closeSheet(WidgetTester tester) async {
    Navigator.of(homeContext).pop();
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 500));

  Rect rect(WidgetTester tester) => tester.getRect(find.byKey(pill));

  /// Whether the child is painted: forces a repaint of its subtree and sees
  /// whether the painter was asked to draw.
  Future<bool> isPainted(WidgetTester tester) async {
    final before = probe.paints;
    tester.renderObject(find.byKey(pill)).markNeedsPaint();
    await tester.pump();
    return probe.paints > before;
  }

  final fades = find.ancestor(
    of: find.byKey(pill),
    matching: find.byWidgetPredicate(
      (w) => w is Opacity || w is FadeTransition || w is AnimatedOpacity,
    ),
  );

  testWidgets('no opacity above the child while it steps aside or comes back',
      (tester) async {
    await pumpApp(tester);
    expect(fades, findsNothing);

    await openSheet(tester);
    await tester.pump(const Duration(milliseconds: 110));
    expect(rect(tester).top, greaterThan(screenHeight - 60),
        reason: 'it is mid-slide, so the test is looking at the animation');
    expect(fades, findsNothing);

    await settle(tester);
    expect(fades, findsNothing);

    await closeSheet(tester);
    await tester.pump(const Duration(milliseconds: 110));
    expect(fades, findsNothing);
  });

  testWidgets('the slide alone clears the bottom edge, whatever sits below the child',
      (tester) async {
    // The floating pill sits above the nav bar, so 1.4x its own height would
    // leave most of it on screen.
    await pumpApp(tester, bottom: 200);
    expect(rect(tester).top, 540);

    await openSheet(tester);
    await settle(tester);
    expect(rect(tester).top, greaterThanOrEqualTo(screenHeight));
  });

  testWidgets('once hidden it is neither painted nor hit', (tester) async {
    await pumpApp(tester);
    expect(await isPainted(tester), isTrue);
    expect(find.byKey(pill).hitTestable(), findsOneWidget);

    await openSheet(tester);
    await settle(tester);
    expect(await isPainted(tester), isFalse);
    expect(find.byKey(pill).hitTestable(), findsNothing);
  });

  testWidgets('it comes back exactly where it was, painted and tappable',
      (tester) async {
    await pumpApp(tester, bottom: 120);
    final rest = rect(tester);

    await openSheet(tester);
    await settle(tester);
    await closeSheet(tester);
    await settle(tester);

    expect(rect(tester), rest);
    expect(await isPainted(tester), isTrue);
    expect(find.byKey(pill).hitTestable(), findsOneWidget);
  });

  testWidgets('reduce motion: hidden in the frame the sheet opens, no animation',
      (tester) async {
    await pumpApp(tester, reduceMotion: true);

    await openSheet(tester);
    expect(rect(tester).top, greaterThanOrEqualTo(screenHeight));
    expect(await isPainted(tester), isFalse);

    await closeSheet(tester);
    expect(rect(tester).top, screenHeight - 60);
  });
}
