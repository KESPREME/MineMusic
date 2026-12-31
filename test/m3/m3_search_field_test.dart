import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_search_field.dart';

import 'm3_host.dart';

double _corner(WidgetTester tester) {
  final material = tester.widget<Material>(find
      .descendant(
          of: find.byType(M3SearchField), matching: find.byType(Material))
      .first);
  return (material.borderRadius! as BorderRadius).topLeft.x;
}

void main() {
  testWidgets('focus tightens the pill and offers a way back', (tester) async {
    await tester.pumpWidget(host(const M3SearchField(hint: 'Search songs')));
    expect(_corner(tester), 28);
    await tester.tap(find.byType(TextField));
    await frames(tester);
    expect(_corner(tester), closeTo(16, .1));
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await frames(tester);
    expect(_corner(tester), closeTo(28, .1));
    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
  });

  testWidgets('clear appears with text and reports the empty string',
      (tester) async {
    final heard = <String>[];
    final sent = <String>[];
    await tester.pumpWidget(host(M3SearchField(
        hint: 'Search', onChanged: heard.add, onSubmitted: sent.add)));
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(sent, ['abc']);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await frames(tester);
    expect(heard, ['abc', '']);
    expect(find.text('abc'), findsNothing);
  });

  testWidgets('keeps the hint as its name and fits long text at 1.3',
      (tester) async {
    final handle = tester.ensureSemantics();
    final text = TextEditingController(text: 'long query ' * 20);
    addTearDown(text.dispose);
    await tester.pumpWidget(host(
      M3SearchField(
        hint: 'Search songs',
        controller: text,
        loading: const SizedBox.square(dimension: 24),
        trailing: const SizedBox.square(dimension: 48),
      ),
      scale: 1.3,
      rtl: true,
    ));
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel(RegExp('Search songs')), findsOneWidget);
    expect(find.bySemanticsLabel('Clear'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('fades only the ends that hide text', (tester) async {
    final text = TextEditingController(text: 'short');
    addTearDown(text.dispose);
    await tester.pumpWidget(host(M3SearchField(hint: 'Find', controller: text)));
    await tester.pumpAndSettle();
    final scroll =
        tester.widget<TextField>(find.byType(TextField)).scrollController!;
    expect(scroll.position.extentAfter, 0);
    text.text = 'long query ' * 20;
    await tester.pumpAndSettle();
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    expect(find.byType(ShaderMask), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
