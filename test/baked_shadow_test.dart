// A blurred text shadow is a blur pass on every frame the text is drawn. These
// pin that the shadow comes from an image made once, and that the text is still
// a Text.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/baked_shadow.dart';

const _shadows = [Shadow(color: Color(0xAA000000), blurRadius: 8, offset: Offset(0, 2))];
const _style = TextStyle(fontSize: 24, color: Colors.white, shadows: _shadows);

Widget _app(Widget child) => MaterialApp(home: Scaffold(body: Center(child: child)));

ShadowPainter _painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((w) => w.painter)
    .whereType<ShadowPainter>()
    .single;

void main() {
  testWidgets('the text keeps its words and drops its blur', (tester) async {
    await tester.pumpWidget(_app(const BakedShadowText('Library', style: _style)));
    expect(find.text('Library'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Library')).style!.shadows, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the shadow is made once and again only when the text changes', (tester) async {
    await tester.pumpWidget(_app(const RepaintBoundary(child: BakedShadowText('12', style: _style))));
    final cache = _painter(tester).cache;
    expect(cache.bakes, 1);

    // Repainted, nothing changed.
    tester.renderObject(find.byType(CustomPaint).last).markNeedsPaint();
    await tester.pump();
    expect(cache.bakes, 1);

    await tester.pumpWidget(_app(const RepaintBoundary(child: BakedShadowText('13', style: _style))));
    expect(cache.bakes, 2);
    expect(cache.image, isNotNull);

    await tester.pumpWidget(_app(const SizedBox()));
    expect(cache.image, isNull, reason: 'the image goes with the widget');
  });

  test('a line that does not quite fit its own width again stays one line', () {
    ShadowPainter painter(TextAlign align) => ShadowPainter(
          cache: ShadowImage(),
          span: const TextSpan(text: 'two words', style: _style),
          textAlign: align,
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
          devicePixelRatio: 1,
          maxLines: 2,
        );
    final (whole, _) = painter(TextAlign.start).lines(const Size(1000, 100));
    final tight = Size(whole.maxIntrinsicWidth - 0.5, whole.height);
    for (final (align, left) in [
      (TextAlign.start, 0.0),
      (TextAlign.center, 0.5),
      (TextAlign.end, 1.0),
    ]) {
      final (text, moved) = painter(align).lines(tight);
      expect(text.computeLineMetrics(), hasLength(1));
      expect(moved, left);
    }
    // A text of two lines keeps them where they are.
    final (two, moved) =
        painter(TextAlign.end).lines(Size(tight.width - 20, whole.height * 2));
    expect(two.computeLineMetrics(), hasLength(2));
    expect(moved, 0);
  });

  testWidgets('a shadowed icon draws the icon and no live shadow', (tester) async {
    await tester.pumpWidget(_app(const BakedShadowIcon(Icons.favorite, size: 40, shadows: _shadows)));
    expect(tester.widget<Icon>(find.byType(Icon)).shadows, isNull);
    expect(_painter(tester).cache.bakes, 1);
  });
}
