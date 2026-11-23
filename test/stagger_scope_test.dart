import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/stagger_in.dart';

/// [StaggerScope]: the cards a data set builds in its first frame play their
/// entrance, and every card built after that is simply there.
Widget _item(int i) => StaggerIn(index: i, child: SizedBox(key: ValueKey(i), height: 40));

Widget _scoped(Key key, int count, {bool skeleton = false}) => Directionality(
      textDirection: TextDirection.ltr,
      child: StaggerScope(
        key: key,
        child: skeleton
            ? const SizedBox(height: 40)
            : Column(children: [for (var i = 0; i < count; i++) _item(i)]),
      ),
    );

double _opacity(WidgetTester tester, int i) {
  final stagger = find.ancestor(of: find.byKey(ValueKey(i)), matching: find.byType(StaggerIn));
  final fade = find.descendant(of: stagger, matching: find.byType(FadeTransition)).first;
  return tester.widget<FadeTransition>(fade).opacity.value;
}

/// Past the longest delay (8 x 40 ms) and the 320 ms fade; two pumps because a
/// timer fired inside the first starts its ticker on the frame after it.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('without a scope every card plays, as it always did', (tester) async {
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Column(children: [for (var i = 0; i < 3; i++) _item(i)]),
    ));
    expect([for (var i = 0; i < 3; i++) _opacity(tester, i)], [0.0, 0.0, 0.0]);
    await _settle(tester);
    expect([for (var i = 0; i < 3; i++) _opacity(tester, i)], [1.0, 1.0, 1.0]);
  });

  testWidgets('cards built in the first frame play; one built a frame later is there at once', (tester) async {
    const key = ValueKey('set');
    await tester.pumpWidget(_scoped(key, 3));
    expect([for (var i = 0; i < 3; i++) _opacity(tester, i)], [0.0, 0.0, 0.0]);

    // The lazy list builds a fourth card later, as a scrolled grid does.
    await tester.pumpWidget(_scoped(key, 4));
    expect(_opacity(tester, 3), 1.0);
    expect(_opacity(tester, 0), lessThan(1.0), reason: 'the first three are still arriving');

    await _settle(tester);
    expect([for (var i = 0; i < 4; i++) _opacity(tester, i)], [1.0, 1.0, 1.0, 1.0]);
  });

  testWidgets('a data set that arrives after a placeholder frame still plays', (tester) async {
    const key = ValueKey('set');
    await tester.pumpWidget(_scoped(key, 0, skeleton: true));
    await tester.pump();
    await tester.pumpWidget(_scoped(key, 3));
    expect([for (var i = 0; i < 3; i++) _opacity(tester, i)], [0.0, 0.0, 0.0]);
    await _settle(tester);
    expect(_opacity(tester, 2), 1.0);
  });

  testWidgets('a new key is a new data set and plays again', (tester) async {
    await tester.pumpWidget(_scoped(const ValueKey('a'), 3));
    await _settle(tester);
    expect(_opacity(tester, 0), 1.0);

    await tester.pumpWidget(_scoped(const ValueKey('b'), 3));
    expect([for (var i = 0; i < 3; i++) _opacity(tester, i)], [0.0, 0.0, 0.0]);
    await _settle(tester);
    expect(_opacity(tester, 0), 1.0);
  });

  testWidgets('a card that is not played costs no timer', (tester) async {
    const key = ValueKey('set');
    await tester.pumpWidget(_scoped(key, 1));
    await _settle(tester);
    await tester.pumpWidget(_scoped(key, 6));
    // A Future.delayed left pending would make the binding complain at teardown.
    expect(_opacity(tester, 5), 1.0);
  });
}
