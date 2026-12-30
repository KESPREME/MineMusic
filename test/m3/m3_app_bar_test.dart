import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_app_bar.dart';

import 'host.dart';

const _title = 'Library';

Widget _page({
  String title = _title,
  String? subtitle,
  Widget? leading,
  List<Widget> actions = const [],
}) =>
    Scaffold(
      body: CustomScrollView(
        slivers: [
          M3AppBar(
              title: title,
              subtitle: subtitle,
              leading: leading,
              actions: actions),
          SliverList.list(children: [
            for (var i = 0; i < 40; i++)
              SizedBox(height: 56, child: Text('row $i')),
          ]),
        ],
      ),
    );

Finder get _large => find.byKey(M3AppBar.largeKey);
Finder get _small => find.byKey(M3AppBar.smallKey);
Finder get _bar => find.byKey(M3AppBar.surfaceKey);

double _shown(WidgetTester tester, Finder of) => tester
    .widget<Opacity>(find.ancestor(of: of, matching: find.byType(Opacity)).first)
    .opacity;

Future<void> _scroll(WidgetTester tester, double by) async {
  tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(by);
  await tester.pump();
}

void main() {
  testWidgets('starts large and collapses into the bar', (tester) async {
    await pumpHost(tester, _page(), top: 24);
    final tall = tester.getSize(_bar).height;
    expect(tall, greaterThan(24 + 64 + 40));
    expect(_shown(tester, _large), 1);
    expect(_shown(tester, _small), 0);
    final home = tester.getRect(_large);
    expect(home.top, greaterThanOrEqualTo(24 + 64));

    await _scroll(tester, 20);
    expect(tester.getRect(_large).top, lessThan(home.top));
    await _scroll(tester, 600);
    expect(tester.getSize(_bar).height, 24 + 64);
    expect(tester.getTopLeft(_bar).dy, 0);
    expect(_shown(tester, _small), 1);
    expect(tester.getRect(_small).center.dy, closeTo(24 + 32, 2));
  });

  testWidgets('changes its surface once content is under it', (tester) async {
    await pumpHost(tester, _page());
    Color colour() => tester.widget<Material>(_bar).color!;
    final colors = Theme.of(tester.element(_bar)).colorScheme;
    expect(colour(), colors.surface);
    await _scroll(tester, 600);
    expect(colour(), colors.surfaceContainer);
  });

  testWidgets('a long title takes two lines large and one small',
      (tester) async {
    const long = 'Songs you have downloaded for listening offline, all of them';
    await pumpHost(tester, _page());
    final one = tester.getSize(_bar).height;
    await pumpHost(tester, _page(title: long, subtitle: '128 songs'),
        textScale: 1.3);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_bar).height, greaterThan(one + 30));
    expect(find.text('128 songs'), findsOneWidget);
    // Everything inside the bar.
    expect(tester.getRect(find.text('128 songs')).bottom,
        lessThanOrEqualTo(tester.getRect(_bar).bottom));
    expect(tester.widget<Text>(_small).maxLines, 1);
    expect(tester.getRect(_large).right, lessThanOrEqualTo(360));
  });

  testWidgets('keeps leading and actions, mirrored in RTL', (tester) async {
    var taps = 0;
    for (final rtl in [false, true]) {
      await pumpHost(
        tester,
        _page(
          leading: IconButton(
              tooltip: 'Back',
              onPressed: () => taps++,
              icon: const Icon(Icons.arrow_back)),
          actions: [
            IconButton(
                tooltip: 'Sort',
                onPressed: () => taps++,
                icon: const Icon(Icons.sort)),
          ],
        ),
        rtl: rtl,
      );
      await _scroll(tester, 600);
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.tap(find.byIcon(Icons.sort));
      final back = tester.getCenter(find.byIcon(Icons.arrow_back)).dx;
      final sort = tester.getCenter(find.byIcon(Icons.sort)).dx;
      final title = tester.getCenter(_small).dx;
      expect(back < title, !rtl);
      expect(sort > title, !rtl);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
    expect(taps, 4);
  });

  testWidgets('a pushed page gets a way back by itself', (tester) async {
    await pumpHost(tester, _page());
    expect(find.byType(BackButton), findsNothing);
    Navigator.of(tester.element(_bar))
        .push(MaterialPageRoute<void>(builder: (_) => _page(title: 'Album')));
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets('reads its title once, as a heading', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpHost(tester, _page());
    expect(find.semantics.byLabel(_title), findsOne);
    expect(tester.getSemantics(_large), isSemantics(isHeader: true));
    await _scroll(tester, 600);
    expect(find.semantics.byLabel(_title), findsOne);
    expect(tester.getSemantics(_small), isSemantics(isHeader: true));
    handle.dispose();
  });
}
