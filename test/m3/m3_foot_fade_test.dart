import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/m3_foot_fade.dart';

void main() {
  for (final inset in [0.0, 48.0]) {
    testWidgets('a page fades under the system buttons, $inset high',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.viewPadding = FakeViewPadding(bottom: inset);
      addTearDown(tester.view.reset);
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: M3FootFade(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand(),
          ),
        ),
      ));
      final veil = find.descendant(
          of: find.byType(M3FootFade), matching: find.byType(DecoratedBox));
      expect(veil, inset == 0 ? findsNothing : findsOneWidget);
      if (inset > 0) expect(tester.getSize(veil).height, inset + 24);
      await tester.tapAt(const Offset(400, 590));
      expect(taps, 1);
    });
  }
}
