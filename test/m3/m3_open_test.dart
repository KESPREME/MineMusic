import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/m3_open.dart';
import 'package:music_streaming_app/m3/pages/m3_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';

const _size = Size(360, 640);

void main() {
  Future<void> pump(WidgetTester tester, {bool reduced = false}) async {
    tester.view
      ..physicalSize = _size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: M3Theme.build(
          scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
          black: false),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: child!,
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: SizedBox.square(
            dimension: 120,
            child: M3Open(
              page: (_) => const M3Page(title: 'Album', slivers: []),
              picture: (_) => const ColoredBox(color: Color(0xFF00FF00)),
              builder: (context, open) => TextButton(
                  onPressed: open, child: const Text('card')),
            ),
          ),
        ),
      ),
    ));
  }

  Rect clip(WidgetTester tester) => tester
      .widgetList<ClipRRect>(find.byType(ClipRRect))
      .map((c) => c.clipper?.getClip(_size))
      .nonNulls
      .single
      .outerRect;

  test('the way starts on the card, ends on the page, and has no jumps', () {
    const card = Rect.fromLTWH(240, 520, 120, 120);
    M3OpenFrame at(double t) =>
        M3OpenFrame.at(t, from: card, page: _size, corner: 16);
    expect(at(0).container, card);
    expect((at(0).corner, at(0).page), (16, 0));
    expect(at(1).container, Offset.zero & _size);
    expect((at(1).corner, at(1).page), (0, 1));
    var last = at(0);
    for (var i = 1; i <= 200; i++) {
      final now = at(i / 200);
      expect((now.container.top - last.container.top).abs(), lessThan(4));
      expect((now.page - last.page).abs(), lessThan(.02));
      last = now;
    }
  });

  testWidgets('grows out of the card and goes back into it', (tester) async {
    await pump(tester);
    await tester.tap(find.text('card'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final early = clip(tester);
    expect(early.width, inExclusiveRange(120, 340));
    expect(early.bottom, closeTo(640, .1));
    await tester.pumpAndSettle();
    expect(find.text('Album'), findsWidgets);
    expect(clip(tester), Offset.zero & _size);

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(clip(tester).width, lessThan(340));
    await tester.pumpAndSettle();
    expect(find.text('Album'), findsNothing);
    expect(find.text('card'), findsOneWidget);
  });

  testWidgets('a back gesture holds it, lets go, and commits from there',
      (tester) async {
    await pump(tester);
    await tester.tap(find.text('card'));
    await tester.pumpAndSettle();
    final route = ModalRoute.of(tester.element(find.byType(M3Page)))!
        as PageRoute<dynamic>;

    route.handleStartBackGesture(progress: 1);
    route.handleUpdateBackGestureProgress(progress: .5);
    await tester.pump();
    final held = clip(tester);
    expect(held.width, lessThan(360));
    route.handleCancelBackGesture();
    await tester.pumpAndSettle();
    expect(clip(tester).width, 360);

    route.handleStartBackGesture(progress: 1);
    route.handleUpdateBackGestureProgress(progress: .5);
    await tester.pump();
    route.handleCommitBackGesture();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(clip(tester).width, lessThanOrEqualTo(held.width));
    await tester.pumpAndSettle();
    expect(find.byType(M3Page), findsNothing);
    expect(Navigator.of(tester.element(find.text('card'))).userGestureInProgress,
        isFalse);
  });

  testWidgets('reduced motion only fades', (tester) async {
    await pump(tester, reduced: true);
    await tester.tap(find.text('card'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.byType(FadeTransition), findsWidgets);
    expect(tester.getSize(find.byType(M3Page)), _size);
    await tester.pumpAndSettle();
    expect(find.text('Album'), findsWidgets);
  });
}
