import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_nav_bar.dart';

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

class _Nav extends StatefulWidget {
  const _Nav({this.onSearch, this.log});

  final VoidCallback? onSearch;
  final List<int>? log;

  @override
  State<_Nav> createState() => _NavState();
}

class _NavState extends State<_Nav> {
  int _index = 0;

  @override
  Widget build(BuildContext context) => M3NavBar(
        destinations: _destinations,
        selectedIndex: _index,
        onSelected: (i) {
          widget.log?.add(i);
          setState(() => _index = i);
        },
        onSearch: widget.onSearch ?? () {},
      );
}

Widget _bar({VoidCallback? onSearch, List<int>? log}) => Scaffold(
    bottomNavigationBar: _Nav(onSearch: onSearch, log: log));

Finder get _indicator => find.byKey(M3NavBar.indicatorKey);

Rect _pill(WidgetTester tester) => paintedRRects(tester, _indicator)
    .single
    .outerRect
    .shift(tester.getTopLeft(_indicator));

double _centre(WidgetTester tester, String label) =>
    tester.getCenter(find.text(label)).dx;

void main() {
  testWidgets('while searching, search is chosen and no page is',
      (tester) async {
    Widget bar(bool searching) => Scaffold(
          bottomNavigationBar: M3NavBar(
            destinations: _destinations,
            selectedIndex: 0,
            onSelected: (_) {},
            onSearch: () {},
            searching: searching,
          ),
        );
    await pumpHost(tester, bar(false));
    expect(find.byIcon(Icons.home), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('Search')),
        isNot(isSemantics(isSelected: true)));
    await pumpHost(tester, bar(true));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.home), findsNothing);
    expect(tester.getSemantics(find.bySemanticsLabel('Search')),
        isSemantics(isSelected: true));
    expect(tester.getSemantics(find.bySemanticsLabel('Home')),
        isSemantics(isSelected: false));
  });

  testWidgets('taps pick a destination or search', (tester) async {
    final log = <int>[];
    var searches = 0;
    await pumpHost(tester, _bar(log: log, onSearch: () => searches++));
    await tester.tap(find.text('Library'));
    await tester.tap(find.bySemanticsLabel('Search'));
    await tester.pumpAndSettle();
    expect(log, [2]);
    expect(searches, 1);
  });

  testWidgets('the chosen destination is filled, emphasized and said so',
      (tester) async {
    final handle = tester.ensureSemantics();
    await pumpHost(tester, _bar());
    expect(find.byIcon(Icons.home), findsOneWidget);
    expect(find.byIcon(Icons.explore_outlined), findsOneWidget);
    final weight = tester.widget<Text>(find.text('Home')).style!.fontWeight!;
    expect(weight.value,
        greaterThan(tester.widget<Text>(find.text('Explore')).style!.fontWeight!.value));
    expect(tester.getSemantics(find.bySemanticsLabel('Home')),
        isSemantics(isButton: true, isSelected: true, hasTapAction: true));
    expect(tester.getSemantics(find.bySemanticsLabel('Explore')),
        isSemantics(isButton: true, isSelected: false));

    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.explore), findsOneWidget);
    expect(find.byIcon(Icons.home_outlined), findsOneWidget);
    handle.dispose();
  });

  testWidgets('the indicator stretches on its way and settles under the item',
      (tester) async {
    await pumpHost(tester, _bar());
    final rest = _pill(tester);
    expect(rest.width, closeTo(56, 0.01));
    expect(rest.center.dx, closeTo(_centre(tester, 'Home'), 0.5));

    await tester.tap(find.text('Library'));
    await tester.pump();
    var widest = 0.0;
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      widest = _pill(tester).width > widest ? _pill(tester).width : widest;
    }
    expect(widest, greaterThan(70));
    await tester.pumpAndSettle();
    expect(_pill(tester).width, closeTo(56, 0.5));
    expect(_pill(tester).center.dx, closeTo(_centre(tester, 'Library'), 0.5));
  });

  testWidgets('right to left mirrors the indicator', (tester) async {
    await pumpHost(tester, _bar(), rtl: true);
    expect(_centre(tester, 'Home'), greaterThan(_centre(tester, 'Library')));
    expect(_pill(tester).center.dx, closeTo(_centre(tester, 'Home'), 0.5));
  });

  testWidgets('reduced motion moves the indicator at once', (tester) async {
    await pumpHost(tester, _bar(), reduced: true);
    await tester.tap(find.text('Explore'));
    await tester.pump();
    expect(_pill(tester).width, closeTo(56, 0.01));
    expect(_pill(tester).center.dx, closeTo(_centre(tester, 'Explore'), 0.5));
    await tester.pumpAndSettle();
  });

  testWidgets('fits 360 dp at text x1.3 over a gesture inset', (tester) async {
    await pumpHost(tester, _bar(), textScale: 1.3, bottom: 24);
    expect(tester.takeException(), isNull);
    final bar = tester.getRect(find.byType(M3NavBar));
    expect(bar.bottom, 640);
    for (final label in ['Home', 'Explore', 'Library']) {
      expect(tester.getRect(find.text(label)).bottom,
          lessThanOrEqualTo(640 - 24));
      final size = tester.getSize(find.bySemanticsLabel(label));
      expect(size.height, greaterThanOrEqualTo(48));
      expect(size.width, greaterThanOrEqualTo(48));
    }
  });
}
