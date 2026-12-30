import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_nav_bar.dart';
import 'package:music_streaming_app/m3/components/m3_tab_stack.dart';
import 'package:music_streaming_app/m3/player/m3_mini_host.dart';

Widget _tabs(int index, {bool reduced = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: M3TabStack(
          index: index,
          children: const [Text('one'), Text('two')],
        ),
      ),
    );

double _opacity(WidgetTester tester) => tester
    .widget<Opacity>(find
        .descendant(
            of: find.byType(M3TabStack), matching: find.byType(Opacity))
        .first)
    .opacity;

void main() {
  testWidgets('the chosen tab fades up and settles', (tester) async {
    await tester.pumpWidget(_tabs(0));
    expect(_opacity(tester), 1);
    await tester.pumpWidget(_tabs(1));
    await tester.pump(const Duration(milliseconds: 32));
    expect(_opacity(tester), lessThan(1));
    expect(find.text('two'), findsOneWidget);
    expect(find.text('one'), findsNothing);
    await tester.pumpAndSettle();
    expect(_opacity(tester), 1);
  });

  testWidgets('reduced motion changes tabs at once', (tester) async {
    await tester.pumpWidget(_tabs(0, reduced: true));
    await tester.pumpWidget(_tabs(1, reduced: true));
    expect(_opacity(tester), 1);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the mini player comes down to the foot of a page',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Align(
        alignment: Alignment.bottomCenter,
        child: M3MiniAtFoot(child: SizedBox(key: Key('mini'), height: 60)),
      ),
    ));
    final start = tester.getTopLeft(find.byKey(const Key('mini'))).dy;
    await tester.pumpAndSettle();
    final end = tester.getTopLeft(find.byKey(const Key('mini'))).dy;
    expect(end - start, M3BottomStack.lift);
  });

  testWidgets('over the bar it is gone while a page covers the shell',
      (tester) async {
    final atRoot = AppRouteObserver.instance.isAtRoot;
    addTearDown(() => atRoot.value = true);
    atRoot.value = true;
    await tester.pumpWidget(const MaterialApp(
      home: Center(child: M3MiniOverBar(child: Text('mini'))),
    ));
    final home = tester.getTopLeft(find.text('mini')).dy;
    expect(find.text('mini').hitTestable(), findsOneWidget);
    atRoot.value = false;
    await tester.pumpAndSettle();
    expect(find.text('mini').hitTestable(), findsNothing);
    atRoot.value = true;
    await tester.pump();
    expect(tester.getTopLeft(find.text('mini')).dy, greaterThan(home));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('mini')).dy, home);
  });
}
