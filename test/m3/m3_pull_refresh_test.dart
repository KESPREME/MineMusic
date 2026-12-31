import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_loading_indicator.dart';
import 'package:music_streaming_app/m3/components/m3_pull_refresh.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

final _loader = find.byType(M3LoadingIndicator);
final _list = find.byType(ListView);

M3LoadingIndicator _shown(WidgetTester tester) => tester.widget(_loader);

void main() {
  final felt = <M3Haptic>[];
  final refreshes = <Completer<void>>[];
  final key = GlobalKey<M3PullRefreshState>();
  late ScrollController scroll;

  setUp(() {
    felt.clear();
    refreshes.clear();
    scroll = ScrollController();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(() {
    scroll.dispose();
    M3Haptics.debugReset();
  });

  Widget app({bool reduced = false, ScrollPhysics? physics}) => MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: Scaffold(
              body: M3PullRefresh(
                key: key,
                onRefresh: () {
                  refreshes.add(Completer<void>());
                  return refreshes.last.future;
                },
                child: ListView(
                  controller: scroll,
                  physics: physics ?? const AlwaysScrollableScrollPhysics(),
                  children: [
                    for (var i = 0; i < 40; i++)
                      SizedBox(height: 56, child: Text('row $i')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  /// Puts a finger down and pulls it down [by]. Nothing else competes for the
  /// drag here, so there is no slop to get past.
  Future<TestGesture> pull(WidgetTester tester, double by) async {
    final gesture = await tester.startGesture(tester.getCenter(_list));
    await gesture.moveBy(Offset(0, by));
    await tester.pump();
    return gesture;
  }

  Future<void> done(WidgetTester tester) async {
    refreshes.last.complete();
    // The loader turns until it is gone, so no pumpAndSettle before that.
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('the loader comes out with the pull and morphs with it',
      (tester) async {
    await tester.pumpWidget(app());
    expect(_loader, findsNothing);
    final gesture = await pull(tester, 40);
    expect(_shown(tester).progress, closeTo(0.25, 0.01));
    final first = tester.getTopLeft(_loader).dy;
    expect(first, closeTo(20 - 48, 0.5));

    await gesture.moveBy(const Offset(0, 80));
    await tester.pump();
    expect(_shown(tester).progress, closeTo(0.75, 0.01));
    expect(tester.getTopLeft(_loader).dy, greaterThan(first));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a short pull springs back and refreshes nothing',
      (tester) async {
    await tester.pumpWidget(app());
    final gesture = await pull(tester, 100);
    final held = tester.getTopLeft(_loader).dy;
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(tester.getTopLeft(_loader).dy, lessThan(held));
    expect(tester.getTopLeft(_loader).dy, greaterThan(-48));
    await tester.pumpAndSettle();
    expect(_loader, findsNothing);
    expect(refreshes, isEmpty);
    expect(felt, isEmpty);
  });

  testWidgets('a long pull refreshes once and holds the loader until done',
      (tester) async {
    await tester.pumpWidget(app());
    final gesture = await pull(tester, 200);
    expect(felt, [M3Haptic.commit]);
    await gesture.moveBy(const Offset(0, 20));
    expect(felt, [M3Haptic.commit], reason: 'once per pull');
    await gesture.up();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(refreshes, hasLength(1));
    expect(_shown(tester).progress, isNull);
    expect(_shown(tester).contained, isTrue);
    expect(tester.getTopLeft(_loader).dy, closeTo(16, 0.5));

    final again = await pull(tester, 200);
    await again.up();
    expect(refreshes, hasLength(1));

    await done(tester);
    expect(_loader, findsNothing);
  });

  testWidgets('pushing back up before letting go takes it back',
      (tester) async {
    await tester.pumpWidget(app());
    final gesture = await pull(tester, 200);
    await gesture.moveBy(const Offset(0, -150));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(refreshes, isEmpty);
    expect(_loader, findsNothing);
  });

  testWidgets('a drag down the middle of the list only scrolls',
      (tester) async {
    await tester.pumpWidget(app());
    scroll.jumpTo(500);
    await tester.pump();
    await tester.drag(_list, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(_loader, findsNothing);
    expect(refreshes, isEmpty);
    expect(scroll.offset, closeTo(200, 1));
  });

  testWidgets('works with bouncing physics too', (tester) async {
    await tester.pumpWidget(app(
        physics: const BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics())));
    final gesture = await pull(tester, 400);
    await gesture.up();
    // The first frame of the bounce back is what says the finger has gone.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(refreshes, hasLength(1));
    await done(tester);
  });

  testWidgets('can be asked to refresh', (tester) async {
    await tester.pumpWidget(app());
    final future = key.currentState!.refresh();
    expect(key.currentState!.refresh(), same(future));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(refreshes, hasLength(1));
    expect(_loader, findsOneWidget);
    await done(tester);
    await future;
    expect(_loader, findsNothing);
  });

  testWidgets('a refresh that fails still puts the loader away',
      (tester) async {
    await tester.pumpWidget(app());
    final failed = expectLater(key.currentState!.refresh(), throwsStateError);
    await tester.pump();
    refreshes.last.completeError(StateError('offline'));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await failed;
    expect(_loader, findsNothing);
  });

  testWidgets('screen readers get a refresh action', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(app());
    const action = CustomSemanticsAction(label: 'Refresh');
    final id = CustomSemanticsAction.getIdentifier(action);
    SemanticsNode? offers;
    void walk(SemanticsNode node) {
      if (node.getSemanticsData().customSemanticsActionIds?.contains(id) ??
          false) {
        offers = node;
      }
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
    walk(owner.rootSemanticsNode!);
    expect(offers, isNotNull);
    owner.performAction(offers!.id, SemanticsAction.customAction, id);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(refreshes, hasLength(1));
    expect(find.bySemanticsLabel('Refreshing'), findsOneWidget);
    await done(tester);
    handle.dispose();
  });

  testWidgets('a callback that throws at once does not block the next refresh',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: M3PullRefresh(
        key: key,
        onRefresh: () {
          calls++;
          throw StateError('offline');
        },
        child: ListView(),
      ),
    ));
    await expectLater(key.currentState!.refresh(), throwsStateError);
    await expectLater(key.currentState!.refresh(), throwsStateError);
    expect(calls, 2);
    await tester.pumpAndSettle();
  });

  testWidgets('reduced motion snaps back', (tester) async {
    await tester.pumpWidget(app(reduced: true));
    final gesture = await pull(tester, 100);
    await gesture.up();
    await tester.pump();
    expect(_loader, findsNothing);
    await tester.pumpAndSettle();
  });
}
