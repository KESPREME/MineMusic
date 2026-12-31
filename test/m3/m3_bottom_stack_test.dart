import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
import 'package:music_streaming_app/m3/components/m3_nav_bar.dart';

import 'package:music_streaming_app/services/screen_reader.dart';

import 'host.dart';

const _destinations = [
  M3NavDestination(
      icon: Icons.home_outlined, selectedIcon: Icons.home, label: 'Home'),
  M3NavDestination(
      icon: Icons.explore_outlined,
      selectedIcon: Icons.explore,
      label: 'Explore'),
  M3NavDestination(
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music,
      label: 'Library'),
];

late double _inset;

Widget _stack({bool mini = true, Object? resetOn}) => M3BottomStack(
      resetOn: resetOn,
      mini: mini
          ? M3MiniPlayer(
              title: 'A very long song title that will not fit on one line',
              artist: 'Some artist with a long name too',
              playing: true,
              cover: const ColoredBox(color: Colors.transparent),
              onPlayPause: () {},
              onNext: () {},
            )
          : null,
      nav: M3NavBar(
        destinations: _destinations,
        selectedIndex: 0,
        onSelected: (_) {},
        onSearch: () {},
      ),
      body: Builder(builder: (context) {
        _inset = MediaQuery.paddingOf(context).bottom;
        return ListView(
          children: [
            for (var i = 0; i < 40; i++)
              SizedBox(height: 56, child: Text('row $i')),
          ],
        );
      }),
    );

Rect _rect(WidgetTester tester, Type type) => tester.getRect(find.byType(type));

void _expectApart(WidgetTester tester, String when) {
  expect(_rect(tester, M3MiniPlayer).bottom,
      lessThanOrEqualTo(_rect(tester, M3NavBar).top + 0.01),
      reason: when);
}

void main() {
  testWidgets('a floating button goes down with the bar, as far as the bar',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: M3BottomStack(
        nav: M3NavBar(
          destinations: _destinations,
          selectedIndex: 0,
          onSelected: (_) {},
          onSearch: () {},
        ),
        body: Stack(children: [
          ListView(children: const [SizedBox(height: 4000)]),
          const Positioned(
            bottom: 80,
            child: M3RidesBar(child: SizedBox.square(key: Key('fab'), dimension: 56)),
          ),
        ]),
      ),
    ));
    final before = tester.getRect(find.byKey(const Key('fab')));
    final bar = _rect(tester, M3NavBar).height;
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('fab'))).top - before.top, closeTo(bar, 0.5));
  });

  testWidgets('the mini player never overlaps the nav bar', (tester) async {
    for (final height in [320.0, 640.0, 915.0]) {
      for (final bottom in [0.0, 24.0, 48.0]) {
        for (final scale in [1.0, 1.3, 2.0]) {
          final when = 'height $height, inset $bottom, text x$scale';
          await pumpHost(tester, _stack(),
              size: Size(360, height), bottom: bottom, textScale: scale);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: when);
          _expectApart(tester, when);
          // And on every frame of hiding and coming back.
          for (final by in [-200.0, 120.0]) {
            await tester.dragFrom(const Offset(180, 80), Offset(0, by));
            for (var i = 0; i < 20; i++) {
              await tester.pump(const Duration(milliseconds: 16));
              _expectApart(tester, when);
            }
          }
          await tester.pumpWidget(const SizedBox());
        }
      }
    }
  });

  testWidgets('the page is told how much the stack covers', (tester) async {
    await pumpHost(tester, _stack(), bottom: 24);
    await tester.pumpAndSettle();
    final covered = 640 - _rect(tester, M3MiniPlayer).top;
    expect(_inset, closeTo(covered, 0.01));
    expect(_rect(tester, M3NavBar).bottom, 640);

    // The last row ends above the mini player, with no padding of its own.
    await tester.scrollUntilVisible(find.text('row 39'), 500,
        scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('row 39')).top + 56,
        closeTo(640 - covered, 1));
  });

  testWidgets('scrolling down slides the bar away, scrolling up brings it back',
      (tester) async {
    await pumpHost(tester, _stack(), bottom: 24);
    await tester.pumpAndSettle();
    final mini = _rect(tester, M3MiniPlayer);
    final inset = _inset;

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_rect(tester, M3NavBar).top, greaterThanOrEqualTo(640));
    // The mini player follows it down, and stays clear of the gesture area.
    expect(_rect(tester, M3MiniPlayer).top, greaterThan(mini.top));
    expect(_rect(tester, M3MiniPlayer).bottom, closeTo(640 - 24, 0.5));
    // Sliding, not resizing: the page does not move.
    expect(_inset, inset);
    expect(_rect(tester, M3MiniPlayer).height, mini.height);

    await tester.drag(find.byType(ListView), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(_rect(tester, M3MiniPlayer), mini);
  });

  testWidgets('a new tab brings the bar back', (tester) async {
    await pumpHost(tester, _stack(resetOn: 0));
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_rect(tester, M3NavBar).top, greaterThanOrEqualTo(640));
    await pumpHost(tester, _stack(resetOn: 1));
    await tester.pumpAndSettle();
    expect(_rect(tester, M3NavBar).bottom, 640);
  });

  testWidgets('stays put for a screen reader', (tester) async {
    await pumpHost(tester, _stack());
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_rect(tester, M3NavBar).bottom, 640);
  });

  testWidgets('a service that is no screen reader does not keep it there',
      (tester) async {
    ScreenReader.instance.debugSet(false);
    addTearDown(() => ScreenReader.instance.debugSet(null));
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpHost(tester, _stack());
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_rect(tester, M3NavBar).top, greaterThanOrEqualTo(640));

    // A reader turned on brings it back, with no touch of the page.
    ScreenReader.instance.debugSet(true);
    await tester.pumpAndSettle();
    expect(_rect(tester, M3NavBar).bottom, 640);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(_rect(tester, M3NavBar).bottom, 640);
  });

  testWidgets('with nothing playing the bar stands alone', (tester) async {
    await pumpHost(tester, _stack(mini: false), bottom: 24);
    await tester.pumpAndSettle();
    expect(find.byType(M3MiniPlayer), findsNothing);
    expect(_inset, closeTo(_rect(tester, M3NavBar).height, 0.01));
  });
}
