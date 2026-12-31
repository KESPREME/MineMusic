import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/detail_glass.dart';

/// The detail pages' top bar follows the scroll offset. Only the scrim and the
/// title depend on it, so the glass (the layer, the back circle, the capsule and
/// its slots) must be built once and left alone while the page scrolls
/// (docs/PLAN-motion-120fps.md 3.5), and the title must fade by its own colour,
/// never by an Opacity around or beside a glass lens (CONTEXT.md invariant 17).
const _background = Color(0xFF101010);
const _titleAppearsAt = 240.0;

Widget _host(ScrollController controller, {String title = 'Dawn FM'}) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(400, 800)),
        child: Scaffold(
          backgroundColor: const Color(0xFF201010),
          body: Stack(children: [
            ListView(controller: controller, children: const [SizedBox(height: 3000)]),
            DetailTopBar(
              controller: controller,
              title: title,
              background: _background,
              titleAppearsAt: _titleAppearsAt,
              slots: [
                DetailGlassSlot(icon: Icons.search_rounded, label: 'Search', onTap: () {}),
                DetailGlassSlot(icon: Icons.ios_share_rounded, label: 'Share', onTap: () {}),
              ],
            ),
          ]),
        ),
      ),
    );

/// The backing is full once rows are under the bar (72 px); the title keeps its
/// own, later, offset.
double _scrimAt(double off) => (off / 72).clamp(0.0, 1.0);
double _titleAt(double off) => ((off - _titleAppearsAt) / 60).clamp(0.0, 1.0);

/// The top-bar scrim: the only four-stop vertical gradient in the tree.
Finder _scrim() => find.byWidgetPredicate((w) {
      if (w is! DecoratedBox) return false;
      final d = w.decoration;
      return d is BoxDecoration && d.gradient is LinearGradient && (d.gradient! as LinearGradient).colors.length == 4;
    });

List<double> _scrimAlphas(WidgetTester tester) =>
    (tester.widget<DecoratedBox>(_scrim()).decoration as BoxDecoration)
        .gradient!
        .colors
        .map((c) => c.a)
        .toList();

/// The title's alpha, or 0 when it is not in the tree at all (invisible and
/// hidden from semantics, as `Opacity(0)` was).
double _titleAlpha(WidgetTester tester) {
  final text = find.text('Dawn FM');
  if (text.evaluate().isEmpty) return 0.0;
  return tester.widget<Text>(text).style!.color!.a;
}

void main() {
  tearDown(() => debugOnRebuildDirtyWidget = null);

  testWidgets('scrim and title alphas at every offset', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_host(controller));

    for (final off in [0.0, 1.0, 60.0, 120.5, 239.0, 240.0, 255.0, 270.0, 299.0, 300.0, 520.0, 0.0, 180.0]) {
      controller.jumpTo(off);
      await tester.pump();
      final scrim = _scrimAt(off);
      expect(
        _scrimAlphas(tester),
        [0.95 * scrim, 0.90 * scrim, 0.55 * scrim, 0.0].map((a) => closeTo(a, 1e-9)).toList(),
        reason: 'scrim at $off',
      );
      expect(_titleAlpha(tester), closeTo(_titleAt(off), 1e-9), reason: 'title at $off');
    }
  });

  testWidgets('the title fades by its own colour, with no Opacity anywhere in the bar', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_host(controller));

    final bar = find.byType(DetailTopBar);
    for (final off in [0.0, 270.0, 400.0]) {
      controller.jumpTo(off);
      await tester.pump();
      for (final fade in [Opacity, AnimatedOpacity, FadeTransition]) {
        expect(
          find.descendant(of: bar, matching: find.byType(fade)),
          findsNothing,
          reason: '$fade at $off',
        );
      }
    }
    expect(find.text('Dawn FM'), findsOneWidget, reason: 'fully scrolled: the title shows');
    expect(tester.widget<Text>(find.text('Dawn FM')).style!.color, Colors.white);
  });

  testWidgets('the glass is built once while the page scrolls 0 to 300', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_host(controller));

    final glass = tester.widgetList(find.byType(DetailGlassCapsule)).single;
    final scope = tester.widgetList(find.byType(DetailGlassScope)).single;

    final rebuilt = <String, int>{};
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      rebuilt.update(element.widget.runtimeType.toString(), (n) => n + 1, ifAbsent: () => 1);
    };

    for (var off = 10.0; off <= 300; off += 10) {
      controller.jumpTo(off);
      await tester.pump();
    }
    debugOnRebuildDirtyWidget = null;

    expect(rebuilt['DetailTopBar'], isNull, reason: 'the bar itself is not rebuilt by a scroll');
    for (final name in ['DetailGlassScope', 'DetailGlassCapsule', 'DetailGlassCircle', '_CapsuleSlot', 'GlassButton']) {
      expect(rebuilt[name], isNull, reason: '$name rebuilt while scrolling: $rebuilt');
    }
    expect(identical(tester.widgetList(find.byType(DetailGlassCapsule)).single, glass), isTrue);
    expect(identical(tester.widgetList(find.byType(DetailGlassScope)).single, scope), isTrue);

    // And the values really did move (the parity test pins them exactly).
    expect(_scrimAlphas(tester).first, closeTo(0.95, 1e-9));
    expect(_titleAlpha(tester), 1.0);
  });

  testWidgets('a scroll past the title\'s fade rebuilds nothing at all', (tester) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(_host(controller));
    controller.jumpTo(400);
    await tester.pump();

    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) => rebuilt++;
    for (var off = 410.0; off <= 900; off += 10) {
      controller.jumpTo(off);
      await tester.pump();
    }
    debugOnRebuildDirtyWidget = null;
    // The ListView itself rebuilds nothing on a jump either; only the viewport
    // relayouts. The bar's scrim and title are already at their end values.
    expect(rebuilt, 0);
  });

  testWidgets('a new controller is followed from its own offset', (tester) async {
    final first = ScrollController();
    final second = ScrollController();
    addTearDown(first.dispose);
    addTearDown(second.dispose);

    Widget host(ScrollController c) => MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(size: Size(400, 800)),
            child: Scaffold(
              body: Stack(children: [
                ListView(controller: c, children: const [SizedBox(height: 3000)]),
                DetailTopBar(
                  controller: c,
                  title: 'Dawn FM',
                  background: _background,
                  titleAppearsAt: _titleAppearsAt,
                  slots: [DetailGlassSlot(icon: Icons.search_rounded, label: 'Search', onTap: () {})],
                ),
              ]),
            ),
          ),
        );

    await tester.pumpWidget(host(first));
    first.jumpTo(240);
    await tester.pump();
    expect(_scrimAlphas(tester).first, closeTo(0.95, 1e-9));

    await tester.pumpWidget(host(second));
    await tester.pump();
    // The list keeps its position under the new controller, so 240 carries over.
    expect(_scrimAlphas(tester).first, closeTo(0.95, 1e-9));
    second.jumpTo(36);
    await tester.pump();
    expect(_scrimAlphas(tester).first, closeTo(0.95 * 0.5, 1e-9), reason: 'the bar follows the new controller');
  });
}
