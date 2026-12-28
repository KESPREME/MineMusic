// Edge to edge: one transparent system bar style, and painted fades where
// content runs under the system bars and the floating chrome.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/tokens/system_ui.dart';
import 'package:music_streaming_app/widgets/edge_scrim.dart';

double _strength(WidgetTester tester) => tester
    .widget<TopEdgeScrim>(find.byType(TopEdgeScrim))
    .strength!
    .value;

void main() {
  test('the system bars are clear, with no platform scrim behind them', () {
    expect(kSystemUiStyle.statusBarColor, Colors.transparent);
    expect(kSystemUiStyle.systemNavigationBarColor, Colors.transparent);
    expect(kSystemUiStyle.systemNavigationBarDividerColor, Colors.transparent);
    expect(kSystemUiStyle.systemStatusBarContrastEnforced, isFalse);
    expect(kSystemUiStyle.systemNavigationBarContrastEnforced, isFalse);
  });

  testWidgets('the style wins over an AppBar under it and takes no touches',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: SystemBarsStyle(
        child: Scaffold(
          appBar: AppBar(systemOverlayStyle: SystemUiOverlayStyle.dark),
          body: SizedBox.expand(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(SystemChrome.latestStyle, kSystemUiStyle);
    await tester.tapAt(const Offset(200, 300));
    expect(taps, 1);
  });

  test('a fade is clear at its inner edge and only darkens outward', () {
    for (final atBottom in [true, false]) {
      final painter = EdgeScrimPainter(atBottom: atBottom, peak: 0.9);
      final alphas = [for (final c in painter.colors(1)) c.a];
      expect(alphas.first, 0);
      expect(alphas.last, closeTo(0.9, 0.01));
      for (var i = 1; i < alphas.length; i++) {
        expect(alphas[i], greaterThanOrEqualTo(alphas[i - 1]));
      }
    }
  });

  testWidgets('the bottom fade covers the chrome inset and a little above it',
      (tester) async {
    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(padding: EdgeInsets.only(bottom: 180)),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: BottomEdgeScrim(),
        ),
      ),
    ));
    expect(tester.getSize(find.byType(BottomEdgeScrim)).height,
        180 + kEdgeScrimLead);
  });

  testWidgets('the top fade follows the page offset, not the rails inside it',
      (tester) async {
    final page = ScrollController();
    final rail = ScrollController();
    addTearDown(page.dispose);
    addTearDown(rail.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ScrollEdgeFade(
        child: ListView(
          controller: page,
          children: [
            SizedBox(
              height: 100,
              child: ListView(
                controller: rail,
                scrollDirection: Axis.horizontal,
                children: const [SizedBox(width: 3000)],
              ),
            ),
            const SizedBox(height: 3000),
          ],
        ),
      ),
    ));
    await tester.pump();
    expect(_strength(tester), 0);

    rail.jumpTo(200);
    await tester.pump();
    expect(_strength(tester), 0);

    page.jumpTo(kScrollEdgeRamp / 2);
    await tester.pump();
    expect(_strength(tester), closeTo(0.5, 0.01));

    page.jumpTo(400);
    await tester.pump();
    expect(_strength(tester), 1);

    page.jumpTo(0);
    await tester.pump();
    expect(_strength(tester), 0);
  });
}
