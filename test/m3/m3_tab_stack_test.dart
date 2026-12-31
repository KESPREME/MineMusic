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

  testWidgets('search comes up on its own ground and leaves at once',
      (tester) async {
    var searching = false;
    late StateSetter set;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (context, setState) {
        set = setState;
        return Stack(children: [
          M3TabStack(
              index: 0, covered: searching, children: const [Text('tab')]),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            transitionBuilder: (child, animation) => child.key == null
                ? child
                : M3OverTabs(
                    animation: animation,
                    leavesForTabs: () => !searching,
                    child: child),
            child: searching
                ? const Text('search', key: ValueKey('search'))
                : const SizedBox.shrink(),
          ),
        ]);
      }),
    ));
    Finder over(Type type) => find
        .descendant(of: find.byType(M3OverTabs), matching: find.byType(type));

    set(() => searching = true);
    await tester.pump();
    expect(tester.widget<ColoredBox>(over(ColoredBox)).color.a, 1);
    expect(tester.widget<Opacity>(over(Opacity)).opacity, greaterThan(.3));
    await tester.pumpAndSettle();
    expect(tester.widget<Opacity>(over(Opacity)).opacity, 1);

    set(() => searching = false);
    await tester.pump();
    expect(tester.widget<Opacity>(over(Opacity)).opacity, 0);
    expect(_opacity(tester), closeTo(.35, .01));
    await tester.pumpAndSettle();
    expect(_opacity(tester), 1);
    expect(find.text('search'), findsNothing);
  });

  group('the mini player', () {
    final atRoot = AppRouteObserver.instance.isAtRoot;
    Finder at(String key) => find.byKey(Key(key)).hitTestable();
    double top(WidgetTester tester) => tester.getTopLeft(at('foot')).dy;

    Future<void> show(WidgetTester tester, {bool reduced = false}) async {
      atRoot.value = true;
      addTearDown(() => atRoot.value = true);
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: const Stack(children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 64,
              child: M3MiniOverBar(
                  child: ColoredBox(
                      key: Key('bar'),
                      color: Colors.black,
                      child: SizedBox(height: 60))),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: M3MiniAtFoot(
                  child: ColoredBox(
                      key: Key('foot'),
                      color: Colors.black,
                      child: SizedBox(height: 60))),
            ),
          ]),
        ),
      ));
      await tester.pump();
    }

    testWidgets('goes down with a page and back up, and is never there twice',
        (tester) async {
      await show(tester);
      expect(at('bar'), findsOneWidget);
      expect(at('foot'), findsNothing);
      final home = tester.getTopLeft(at('bar')).dy;

      atRoot.value = false;
      await tester.pump();
      expect(at('bar'), findsNothing);
      expect(top(tester), home);
      await tester.pumpAndSettle();
      expect(top(tester), home + M3BottomStack.lift);

      atRoot.value = true;
      await tester.pump();
      expect(at('bar'), findsNothing);
      await tester.pump(const Duration(milliseconds: 60));
      expect(top(tester), greaterThan(home));
      await tester.pumpAndSettle();
      expect(at('foot'), findsNothing);
      expect(at('bar'), findsOneWidget);
    });

    testWidgets('with reduced motion it is simply there', (tester) async {
      await show(tester, reduced: true);
      atRoot.value = false;
      await tester.pump();
      expect(top(tester), 540);
      expect(tester.hasRunningAnimations, isFalse);
      atRoot.value = true;
      await tester.pump();
      expect(at('bar'), findsOneWidget);
      expect(at('foot'), findsNothing);
    });
  });
}
