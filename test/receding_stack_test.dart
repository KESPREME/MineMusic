// The column of cards that hold and recede, by itself.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/screen_reader.dart';
import 'package:music_streaming_app/widgets/receding_stack.dart';

/// Counts what is done to it.
class _Probe {
  int builds = 0;
  int layouts = 0;
  int paints = 0;
  int taps = 0;
}

class _Counted extends SingleChildRenderObjectWidget {
  const _Counted(this.probe, {super.child});

  final _Probe probe;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCounted(probe);
}

class _RenderCounted extends RenderProxyBox {
  _RenderCounted(this.probe);

  final _Probe probe;

  @override
  void performLayout() {
    probe.layouts++;
    super.performLayout();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    probe.paints++;
    super.paint(context, offset);
  }
}

const _height = 200.0;
const _gap = 20.0;

/// Where the first card meets the top.
const _start = 100.0;

/// From one card to the next.
const _stride = _height + _gap;

Future<List<_Probe>> _pump(WidgetTester tester,
    {double endOpacity = 0, double lag = 0}) async {
  tester.view
    ..physicalSize = const Size(400, 600)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final probes = [for (var i = 0; i < 3; i++) _Probe()];
  await tester.pumpWidget(MaterialApp(
    home: CustomScrollView(
      slivers: [
        const SliverToBoxAdapter(child: SizedBox(height: _start)),
        SliverToBoxAdapter(
          child: RecedingStack(
            gap: _gap,
            children: [
              for (var i = 0; i < 3; i++)
                Recede(
                  opacity: endOpacity,
                  lag: lag,
                  child: Builder(builder: (context) {
                    probes[i].builds++;
                    return GestureDetector(
                      onTap: () => probes[i].taps++,
                      child: _Counted(
                        probes[i],
                        child: Container(
                          key: ValueKey(i),
                          height: _height,
                          color: Colors.blue,
                          child: Text('card $i'),
                        ),
                      ),
                    );
                  }),
                ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 1000)),
      ],
    ),
  ));
  return probes;
}

Future<void> _scrollTo(WidgetTester tester, double offset) async {
  tester.state<ScrollableState>(find.byType(Scrollable)).position.jumpTo(offset);
  await tester.pump();
}

Rect _card(WidgetTester tester, int i) =>
    tester.getRect(find.byKey(ValueKey(i), skipOffstage: false));

/// How much of the card shows, from the layers it is painted into.
double _shown(WidgetTester tester, int i) {
  RenderObject node = tester.renderObject(find.byKey(ValueKey(i)));
  while (node is! RenderRepaintBoundary) {
    node = node.parent!;
  }
  var alpha = 1.0;
  for (var layer = node.debugLayer!.parent; layer != null; layer = layer.parent) {
    if (layer is OpacityLayer) alpha *= layer.alpha! / 255;
  }
  return node.debugLayer!.attached ? alpha : 0;
}

void main() {
  tearDown(() => ScreenReader.instance.debugSet(null));

  testWidgets('at rest, half way and arrived', (tester) async {
    await _pump(tester);
    const at = Rect.fromLTWH(0, _start, 400, _height);
    expect(_card(tester, 0), at);
    expect(_shown(tester, 0), 1);

    await _scrollTo(tester, _start);
    expect(_card(tester, 0), const Rect.fromLTWH(0, 0, 400, _height));

    await _scrollTo(tester, _start + _stride / 2);
    expect(_card(tester, 0),
        rectMoreOrLessEquals(const Rect.fromLTWH(8, 0, 384, _height * .96)));
    expect(_shown(tester, 0), moreOrLessEquals(.5, epsilon: .01));
    expect(_card(tester, 1).top, _stride / 2);

    // The next is at the line: nothing of the first is painted.
    await _scrollTo(tester, _start + _stride);
    expect(_card(tester, 1), const Rect.fromLTWH(0, 0, 400, _height));
    expect(find.byKey(const ValueKey(0)).hitTestable(), findsNothing);

    await _scrollTo(tester, 0);
    expect(_card(tester, 0), at);
    expect(_shown(tester, 0), 1);
  });

  testWidgets('the last one has nothing to come over it', (tester) async {
    await _pump(tester);
    await _scrollTo(tester, _start + 2 * _stride + 50);
    expect(_card(tester, 2), const Rect.fromLTWH(0, -50, 400, _height));
  });

  testWidgets('the next one lies over the held one and takes its taps',
      (tester) async {
    final probes = await _pump(tester);
    await _scrollTo(tester, _start + 60);
    // Card 0 holds; card 1 starts at 160.
    await tester.tapAt(const Offset(200, 100));
    expect((probes[0].taps, probes[1].taps), (1, 0));
    await tester.tapAt(const Offset(200, 180));
    expect((probes[0].taps, probes[1].taps), (1, 1));
  });

  testWidgets('a card mostly covered takes no tap and is not read out',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final probes = await _pump(tester);
    expect(find.semantics.byLabel('card 0'), findsOne);

    await _scrollTo(tester, _start + 150);
    await tester.tapAt(const Offset(200, 30));
    expect(probes[0].taps, 0);
    expect(find.semantics.byLabel('card 0'), findsNothing);
    expect(find.semantics.byLabel('card 1'), findsOne);

    await _scrollTo(tester, _start + 40);
    await tester.tapAt(const Offset(200, 30));
    expect(probes[0].taps, 1);
    expect(find.semantics.byLabel('card 0'), findsOne);
    semantics.dispose();
  });

  testWidgets('a scroll builds nothing, lays nothing out and repaints no card',
      (tester) async {
    final probes = await _pump(tester);
    var rebuilt = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.findAncestorWidgetOfExactType<RecedingStack>() != null) {
        rebuilt++;
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final before = [
      for (final p in probes) (p.builds, p.layouts, p.paints)
    ];
    for (var at = 0.0; at <= _start + _stride * 2; at += 7) {
      await _scrollTo(tester, at);
    }
    debugOnRebuildDirtyWidget = null;
    expect(rebuilt, 0);
    expect([for (final p in probes) (p.builds, p.layouts, p.paints)], before);
  });

  testWidgets('a lag moves a held card a little, and it stops with the finger',
      (tester) async {
    await _pump(tester, lag: .1);
    final gesture =
        await tester.startGesture(const Offset(200, 500), pointer: 7);
    await gesture.moveBy(const Offset(0, -40));
    await gesture.moveBy(const Offset(0, -(_start + 60)));
    await tester.pump();
    final held = _card(tester, 0);
    final scrolled = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position
        .pixels;
    expect(held.top, moreOrLessEquals(-(scrolled - _start) * .1));
    await tester.pump(const Duration(seconds: 1));
    expect(_card(tester, 0), held);
    await gesture.up();
  });

  testWidgets('one too tall for the screen scrolls like any other',
      (tester) async {
    await _pump(tester);
    tester.view.physicalSize = const Size(400, 300);
    await tester.pump();
    await _scrollTo(tester, _start + 100);
    expect(_card(tester, 0), const Rect.fromLTWH(0, -100, 400, _height));
  });

  testWidgets('a screen reader or reduced motion: a plain column',
      (tester) async {
    ScreenReader.instance.debugSet(true);
    await _pump(tester);
    await _scrollTo(tester, _start + 100);
    expect(_card(tester, 0), const Rect.fromLTWH(0, -100, 400, _height));
    expect(_shown(tester, 0), 1);

    ScreenReader.instance.debugSet(null);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();
    expect(_card(tester, 0), const Rect.fromLTWH(0, -100, 400, _height));
  });
}
