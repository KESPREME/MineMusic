import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_initial_art.dart';

import 'host.dart';

void main() {
  Future<(Color, Rect, String)> show(WidgetTester tester, String text,
      {double side = 48}) async {
    await pumpHost(
      tester,
      Center(
        child: SizedBox.square(dimension: side, child: M3InitialArt(text: text)),
      ),
      textScale: 1.3,
    );
    final box = find.descendant(
        of: find.byType(M3InitialArt), matching: find.byType(ColoredBox));
    final words = find.descendant(
        of: find.byType(M3InitialArt), matching: find.byType(Text));
    return (
      tester.widget<ColoredBox>(box).color,
      tester.getRect(box),
      words.evaluate().isEmpty ? '' : tester.widget<Text>(words).data!,
    );
  }

  testWidgets('initials of the first two words, filling the box',
      (tester) async {
    final (_, rect, letters) = await show(tester, 'blue monday again');
    expect(letters, 'BM');
    expect(rect.size, const Size(48, 48));
    expect((await show(tester, '  (Don\'t)  stop ')).$3, 'DS');
    expect((await show(tester, 'é')).$3, 'É');
    expect((await show(tester, '')).$3, '');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the tone comes from the text, and from the scheme',
      (tester) async {
    final seen = <Color>{};
    for (final text in ['Alpha', 'Beta', 'Gamma', 'Delta', 'Epsilon', 'Zeta']) {
      final color = (await show(tester, text)).$1;
      expect((await show(tester, text, side: 96)).$1, color);
      final scheme = Theme.of(tester.element(find.byType(M3InitialArt))).colorScheme;
      expect([
        scheme.primaryContainer,
        scheme.secondaryContainer,
        scheme.tertiaryContainer,
      ], contains(color));
      seen.add(color);
    }
    expect(seen.length, greaterThan(1));
  });
}
