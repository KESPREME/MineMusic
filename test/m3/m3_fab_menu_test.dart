import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_fab_menu.dart';

import 'host.dart';

final _calls = <String>[];

List<M3FabMenuItem> _items([int count = 3, String suffix = '']) => [
      for (var i = 0; i < count; i++)
        M3FabMenuItem(
          icon: Icons.playlist_add_rounded,
          label: 'Action $i$suffix',
          onTap: () => _calls.add('$i'),
        ),
    ];

Widget _page(Widget menu) => Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: TextButton(
            onPressed: () => _calls.add('behind'), child: const Text('behind')),
      ),
      floatingActionButton: menu,
    );

Finder get _button => find.byKey(M3FabMenu.buttonKey);

void main() {
  setUp(_calls.clear);

  testWidgets('opens its actions, runs one and closes', (tester) async {
    await pumpHost(tester, _page(M3FabMenu(items: _items())));
    expect(find.text('Action 0'), findsNothing);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(find.text('Action 0'), findsOneWidget);
    expect(find.text('Action 2'), findsOneWidget);
    await tester.tap(find.text('Action 1'));
    await tester.pumpAndSettle();
    expect(_calls, ['1']);
    expect(find.text('Action 1'), findsNothing);
  });

  testWidgets('says whether it is open', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpHost(tester, _page(M3FabMenu(items: _items())));
    expect(
        tester.getSemantics(_button),
        isSemantics(
            label: 'More actions',
            isButton: true,
            hasExpandedState: true,
            isExpanded: false));
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(_button),
        isSemantics(label: 'Close menu', isExpanded: true));
    handle.dispose();
  });

  testWidgets('the button and a tap outside close it, and go no further',
      (tester) async {
    await pumpHost(tester, _page(M3FabMenu(items: _items())));
    await tester.tap(_button);
    await tester.pumpAndSettle();
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(find.text('Action 0'), findsNothing);

    await tester.tap(_button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('behind'));
    await tester.pumpAndSettle();
    expect(find.text('Action 0'), findsNothing);
    expect(_calls, isEmpty);
    await tester.tap(find.text('behind'));
    expect(_calls, ['behind']);
  });

  testWidgets('back closes it and keeps the page', (tester) async {
    await pumpHost(tester, _page(M3FabMenu(items: _items())));
    final navigator = Navigator.of(tester.element(_button));
    navigator.push(MaterialPageRoute<void>(
        builder: (_) => _page(M3FabMenu(items: _items()))));
    await tester.pumpAndSettle();
    await tester.tap(_button);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Action 0'), findsNothing);
    expect(navigator.canPop(), isTrue);
  });

  testWidgets('can be driven from outside', (tester) async {
    final asked = <bool>[];
    Widget menu(bool open) => _page(
        M3FabMenu(items: _items(), open: open, onOpenChanged: asked.add));
    await pumpHost(tester, menu(false));
    await pumpHost(tester, menu(true));
    await tester.pumpAndSettle();
    expect(find.text('Action 0'), findsOneWidget);
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(asked, [false]);
    expect(find.text('Action 0'), findsOneWidget);
    await pumpHost(tester, menu(false));
    await tester.pumpAndSettle();
    expect(find.text('Action 0'), findsNothing);
  });

  testWidgets('actions stack above the button at its end, mirrored in RTL',
      (tester) async {
    for (final rtl in [false, true]) {
      await pumpHost(tester, _page(M3FabMenu(items: _items())), rtl: rtl);
      await tester.tap(_button);
      await tester.pumpAndSettle();
      final button = tester.getRect(_button);
      final last = tester.getRect(find.byKey(const ValueKey('m3-fab-Action 2')));
      final first =
          tester.getRect(find.byKey(const ValueKey('m3-fab-Action 0')));
      expect(last.bottom, lessThanOrEqualTo(button.top));
      expect(first.bottom, lessThanOrEqualTo(last.top));
      expect(rtl ? last.left : last.right,
          closeTo(rtl ? button.left : button.right, 0.5));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('springs in one after another, or at once with reduced motion',
      (tester) async {
    Rect item(int i) =>
        tester.getRect(find.byKey(ValueKey('m3-fab-Action $i')));
    await pumpHost(tester, _page(M3FabMenu(items: _items())));
    await tester.tap(_button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 48));
    // The one next to the button is ahead.
    expect(item(2).width, greaterThan(item(0).width));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());

    await pumpHost(tester, _page(M3FabMenu(items: _items())), reduced: true);
    await tester.tap(_button);
    await tester.pump();
    final early = item(0);
    await tester.pumpAndSettle();
    expect(item(0), early);
  });

  testWidgets('many long actions fit 360 dp at text x1.3', (tester) async {
    await pumpHost(
      tester,
      _page(M3FabMenu(items: _items(8, ' with a long explanation of it'))),
      size: const Size(360, 480),
      textScale: 1.3,
    );
    await tester.tap(_button);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final near = tester.getRect(find
        .byKey(const ValueKey('m3-fab-Action 7 with a long explanation of it')));
    expect(near.height, greaterThanOrEqualTo(48));
    expect(near.left, greaterThanOrEqualTo(0));
    final far =
        find.byKey(const ValueKey('m3-fab-Action 0 with a long explanation of it'));
    await tester.ensureVisible(far);
    await tester.pumpAndSettle();
    expect(tester.getRect(far).top, greaterThanOrEqualTo(0));
  });
}
