import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_empty.dart';

import 'm3_host.dart';

double _scale(WidgetTester tester) => tester
    .widget<Transform>(find.byKey(const ValueKey('shape')))
    .transform
    .entry(0, 0);

void main() {
  testWidgets('the shape pops in and settles', (tester) async {
    await tester.pumpWidget(
        host(const M3Empty(icon: Icons.music_off, title: 'No songs')));
    expect(_scale(tester), lessThan(.8));
    await frames(tester);
    expect(_scale(tester), 1);
  });

  testWidgets('reduced motion shows it at rest', (tester) async {
    await tester.pumpWidget(host(
        const M3Empty(icon: Icons.music_off, title: 'No songs'),
        reduced: true));
    expect(_scale(tester), 1);
  });

  testWidgets('an error offers one way out', (tester) async {
    var retries = 0;
    await tester.pumpWidget(host(M3Empty.error(
        title: 'Offline', actionLabel: 'Retry', onAction: () => retries++)));
    await frames(tester);
    expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await frames(tester);
    expect(retries, 1);
  });

  testWidgets('scrolls when short and narrow with long text', (tester) async {
    await tester.pumpWidget(host(
      SizedBox(
        height: 200,
        child: M3Empty.error(
          title: 'Something went quite wrong ' * 4,
          message: 'and here is why ' * 20,
          actionLabel: 'Try all of it once again ' * 3,
          onAction: () {},
        ),
      ),
      scale: 1.3,
    ));
    await frames(tester);
    expect(tester.takeException(), isNull);
  });
}
