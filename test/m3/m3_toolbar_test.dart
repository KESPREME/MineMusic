import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_toolbar.dart';

import 'host.dart';

final _calls = <String>[];

List<M3ToolbarAction> _actions({bool liked = false, int extra = 0}) => [
      M3ToolbarAction(
        icon: Icons.favorite_border_rounded,
        selectedIcon: Icons.favorite_rounded,
        label: 'Like',
        selected: liked,
        onTap: () => _calls.add('like'),
      ),
      M3ToolbarAction(
          icon: Icons.share_outlined,
          label: 'Share',
          onTap: () => _calls.add('share')),
      for (var i = 0; i < extra; i++)
        M3ToolbarAction(
            icon: Icons.more_horiz_rounded,
            label: 'Extra $i',
            onTap: () => _calls.add('extra $i')),
    ];

Widget _page(Widget toolbar) => Scaffold(
    body: Align(alignment: Alignment.bottomCenter, child: toolbar));

Finder _tool(String label) => find.byKey(ValueKey('m3-tool-$label'));

double _corner(WidgetTester tester, String label) {
  final box = tester.widget<DecoratedBox>(
      find.descendant(of: _tool(label), matching: find.byType(DecoratedBox)));
  return ((box.decoration as BoxDecoration).borderRadius! as BorderRadius)
      .topLeft
      .x;
}

Finder get _surface => find.byKey(M3Toolbar.surfaceKey);

void main() {
  setUp(_calls.clear);

  testWidgets('floats as a pill clear of the edges', (tester) async {
    await pumpHost(
        tester, _page(M3Toolbar.floating(actions: _actions())), bottom: 24);
    await tester.tap(_tool('Like'));
    await tester.tap(_tool('Share'));
    await tester.pumpAndSettle();
    expect(_calls, ['like', 'share']);
    final pill = tester.getRect(_surface);
    expect(pill.height, 64);
    expect(pill.width, lessThan(360 - 32));
    expect(pill.center.dx, 180);
    expect(pill.bottom, 640 - 24 - 16);
  });

  testWidgets('a toggled action turns square, filled, and says so',
      (tester) async {
    final handle = tester.ensureSemantics();
    await pumpHost(tester, _page(M3Toolbar.floating(actions: _actions())));
    expect(_corner(tester, 'Like'), 24);
    expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
    expect(tester.getSemantics(_tool('Like')),
        isSemantics(label: 'Like', isButton: true, isSelected: false));

    await pumpHost(
        tester, _page(M3Toolbar.floating(actions: _actions(liked: true))));
    await tester.pumpAndSettle();
    expect(_corner(tester, 'Like'), 12);
    expect(_corner(tester, 'Share'), 24);
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    expect(tester.getSemantics(_tool('Like')),
        isSemantics(label: 'Like', isSelected: true));
    handle.dispose();
  });

  testWidgets('slides out of sight and out of reach', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpHost(tester, _page(M3Toolbar.floating(actions: _actions())));
    final home = tester.getRect(_surface);
    await pumpHost(tester,
        _page(M3Toolbar.floating(actions: _actions(), visible: false)));
    await tester.pump(const Duration(milliseconds: 32));
    await tester.pumpAndSettle();
    expect(tester.getRect(_surface).top, greaterThanOrEqualTo(640));
    expect(find.semantics.byLabel('Like'), findsNothing);
    await pumpHost(tester, _page(M3Toolbar.floating(actions: _actions())));
    await tester.pumpAndSettle();
    expect(tester.getRect(_surface), home);
    expect(find.semantics.byLabel('Like'), findsOne);
    handle.dispose();
  });

  testWidgets('docked, it spans the width down to the edge', (tester) async {
    await pumpHost(
        tester, _page(M3Toolbar.docked(actions: _actions())), bottom: 24);
    final bar = tester.getRect(_surface);
    expect(bar.left, 0);
    expect(bar.width, 360);
    expect(bar.bottom, 640);
    expect(tester.getRect(_tool('Like')).bottom, lessThanOrEqualTo(640 - 24));
  });

  testWidgets('what does not fit goes behind one whole button, at text x1.3',
      (tester) async {
    for (final (docked, rtl) in [
      (false, false),
      (true, false),
      (false, true),
    ]) {
      final actions = _actions(extra: 8);
      await pumpHost(
        tester,
        _page(docked
            ? M3Toolbar.docked(actions: actions)
            : M3Toolbar.floating(actions: actions)),
        textScale: 1.3,
        rtl: rtl,
      );
      expect(tester.takeException(), isNull);
      final more = tester.getRect(find.byKey(M3Toolbar.moreKey));
      final pill = tester.getRect(_surface);
      expect(more.size, const Size(48, 48));
      expect(pill.contains(more.topLeft) && pill.contains(more.bottomRight),
          isTrue);
      expect(more.center.dx > 180, !rtl, reason: 'at the end');
      expect(_tool('Extra 7'), findsNothing);
      await tester.tap(find.byKey(M3Toolbar.moreKey));
      await tester.pumpAndSettle();
      expect(tester.getRect(_surface).right, lessThanOrEqualTo(360));
      expect(tester.getSize(_tool('Share')), const Size(48, 48));
      await tester.ensureVisible(_tool('Extra 7'));
      await tester.pumpAndSettle();
      await tester.tap(_tool('Extra 7'));
      await tester.pumpAndSettle();
      expect(_calls.last, 'extra 7');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a floating button sits beside the pill, mirrored in RTL',
      (tester) async {
    for (final rtl in [false, true]) {
      await pumpHost(
        tester,
        _page(M3Toolbar.floating(
          actions: _actions(),
          vibrant: true,
          fab: const SizedBox(key: Key('fab'), width: 56, height: 56),
        )),
        rtl: rtl,
      );
      final pill = tester.getRect(_surface);
      final fab = tester.getRect(find.byKey(const Key('fab')));
      expect(fab.overlaps(pill), isFalse);
      expect(fab.center.dx > pill.center.dx, !rtl);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
