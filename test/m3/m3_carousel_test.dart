import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_carousel.dart';

// In a 360 dp viewport: the hero is 296 then a 56 peek, 8 apart.
const _width = 360.0;
const _heroStep = 304.0;

final _key = GlobalKey<M3CarouselState>();
final _taps = <int>[];
final _scroll = ScrollController();
var _layouts = 0;

Widget _app(
  M3CarouselLayout layout, {
  int count = 8,
  double width = _width,
  TextDirection direction = TextDirection.ltr,
  bool reduced = false,
  bool tappable = true,
}) =>
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: M3Carousel(
                    key: _key,
                    controller: _scroll,
                    layout: layout,
                    itemCount: count,
                    height: 200,
                    itemExtent: 150,
                    semanticLabel: (i) => 'Album $i',
                    onTap: tappable ? _taps.add : null,
                    labelBuilder: (context, i) => Text('Label $i'),
                    itemBuilder: (context, i) => _Probe(
                        key: ValueKey('item $i'), onLayout: () => _layouts++),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

/// The masked box of item [i] on screen, relative to the carousel.
Rect _mask(WidgetTester tester, int i) {
  RenderObject box = tester.renderObject(find.byKey(ValueKey('item $i')));
  while (box.parent is! RenderSliver) {
    box = box.parent!;
  }
  RenderObject? first;
  box.visitChildren((child) => first ??= child);
  final local = box.describeApproximatePaintClip(first!)!;
  return MatrixUtils.transformRect(box.getTransformTo(null), local)
      .shift(-tester.getTopLeft(find.byType(M3Carousel)));
}

Future<void> _tapAt(WidgetTester tester, double x) async {
  await tester
      .tapAt(tester.getTopLeft(find.byType(M3Carousel)) + Offset(x, 100));
  await tester.pumpAndSettle();
}

Future<void> _fling(WidgetTester tester, double dx, double speed) async {
  await tester.fling(find.byType(M3Carousel), Offset(dx, 0), speed);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    _taps.clear();
    _layouts = 0;
  });

  testWidgets('hero: one large item and a peek, both hit only inside the mask',
      (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    expect(_mask(tester, 0).left, 0);
    expect(_mask(tester, 0).width, 296);
    expect(_mask(tester, 1).left, 304);
    expect(_mask(tester, 1).width, 56);

    await _tapAt(tester, 10);
    await _tapAt(tester, 330);
    await _tapAt(tester, 300); // the gap
    expect(_taps, [0, 1]);
  });

  testWidgets('multi-browse shows large, medium and small', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.multiBrowse));
    final widths = [for (var i = 0; i < 3; i++) _mask(tester, i).width];
    expect(widths[0], greaterThan(widths[1]));
    expect(widths[1], greaterThan(widths[2]));
    expect(widths[2], 56);
    expect(_mask(tester, 2).right, closeTo(_width, 0.01));
  });

  testWidgets('mid-scroll the items stay 8 apart and the large one shrinks',
      (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.multiBrowse));
    _scroll.jumpTo(90);
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      expect(_mask(tester, i + 1).left - _mask(tester, i).right,
          closeTo(8, 0.01));
    }
    expect(_mask(tester, 0).width, lessThan(150));
  });

  testWidgets('the image counter-moves inside its mask', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    double drift(int i) =>
        tester.getCenter(find.byKey(ValueKey('item $i'))).dx -
        tester.getTopLeft(find.byType(M3Carousel)).dx -
        _mask(tester, i).center.dx;
    // Right of the middle pulls left, left of it pulls right.
    final peek = drift(1);
    expect(peek, lessThan(-5));
    _scroll.jumpTo(_heroStep);
    await tester.pump();
    expect(drift(0), greaterThan(5));
    // The image always covers its mask.
    for (var i = 0; i < 3; i++) {
      final image = tester.getRect(find.byKey(ValueKey('item $i')));
      final mask = _mask(tester, i)
          .shift(tester.getTopLeft(find.byType(M3Carousel)));
      expect(image.left, lessThanOrEqualTo(mask.left + 0.01));
      expect(image.right, greaterThanOrEqualTo(mask.right - 0.01));
    }
  });

  testWidgets('no parallax with reduced motion', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero, reduced: true));
    expect(
        tester.getCenter(find.byKey(const ValueKey('item 1'))).dx -
            tester.getTopLeft(find.byType(M3Carousel)).dx,
        closeTo(_mask(tester, 1).center.dx, 0.01));
  });

  testWidgets('scrolling lays no image out again', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    final gesture = await tester
        .startGesture(tester.getCenter(find.byType(M3Carousel)));
    // Past the slop and far enough to bring the next child into range.
    for (var i = 0; i < 3; i++) {
      await gesture.moveBy(const Offset(-20, 0));
      await tester.pump();
    }
    final after = _layouts;
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(-5, 0));
      await tester.pump();
    }
    expect(_layouts, after);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a hard fling on the hero lands on the next item only',
      (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    await _fling(tester, -200, 4000);
    expect(_scroll.offset, closeTo(_heroStep, 0.5));
    await _fling(tester, 200, 4000);
    expect(_scroll.offset, closeTo(0, 0.5));
  });

  testWidgets('a slow short drag springs back', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    await tester.timedDrag(find.byType(M3Carousel), const Offset(-80, 0),
        const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(_scroll.offset, closeTo(0, 0.5));
  });

  testWidgets('the snap is a spring that keeps the fling speed',
      (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    await tester.fling(find.byType(M3Carousel), const Offset(-100, 0), 5000);
    var peak = 0.0;
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      if (_scroll.offset > peak) peak = _scroll.offset;
    }
    expect(peak, greaterThan(_heroStep + 1), reason: 'spatial overshoot');
    expect(_scroll.offset, closeTo(_heroStep, 0.5));
  });

  testWidgets('a fling on multi-browse travels several items and lands on one',
      (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.multiBrowse, count: 20));
    await _fling(tester, -200, 3000);
    final item = _scroll.offset / (_scroll.position.maxScrollExtent / 19);
    expect(item, greaterThan(1.5));
    expect(item, closeTo(item.roundToDouble(), 0.01));
  });

  testWidgets('at the end the large slot moves to the trailing edge',
      (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.multiBrowse));
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
    await tester.pump();
    expect(_mask(tester, 7).right, closeTo(_width, 0.01));
    expect(_mask(tester, 7).width, greaterThan(150));
    expect(_mask(tester, 5).left, closeTo(0, 0.01));
    expect(_mask(tester, 5).width, 56);
    await _tapAt(tester, 300);
    expect(_taps, [7]);
  });

  testWidgets('uncontained keeps one width and snaps to item starts',
      (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.uncontained));
    expect(_mask(tester, 0).width, 150);
    expect(_mask(tester, 1).left, 158);
    // They run off at the screen's edge, not at the page's margin.
    expect(tester.widget<CustomScrollView>(find.byType(CustomScrollView))
        .clipBehavior, Clip.none);
    await _fling(tester, -100, 600);
    expect(_scroll.offset % 158, closeTo(0, 0.5));
    expect(_scroll.offset, greaterThan(0));
    await _fling(tester, -300, 8000);
    await _fling(tester, -300, 8000);
    expect(_scroll.offset, _scroll.position.maxScrollExtent);
    expect(_mask(tester, 7).right, closeTo(_width, 0.01));
  });

  testWidgets('animateToItem lands on the item', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    _key.currentState!.animateToItem(3);
    await tester.pumpAndSettle();
    expect(_scroll.offset, closeTo(3 * _heroStep, 0.5));
    expect(_mask(tester, 3).width, closeTo(296, 0.5));
  });

  testWidgets('a new width keeps the same item in front', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    _scroll.jumpTo(2 * _heroStep);
    await tester.pump();
    await tester.pumpWidget(_app(M3CarouselLayout.hero, width: 500));
    await tester.pump();
    expect(_mask(tester, 2).left, closeTo(0, 0.01));
    expect(_mask(tester, 2).width, closeTo(436, 0.01));
  });

  testWidgets('a changed layout snaps to its own items', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    await tester.pumpWidget(_app(M3CarouselLayout.uncontained));
    await _fling(tester, -100, 600);
    expect(_scroll.offset, greaterThan(0));
    expect(_scroll.offset % 158, closeTo(0, 0.5));
  });

  testWidgets('right to left starts at the right and scrolls rightwards',
      (tester) async {
    await tester.pumpWidget(
        _app(M3CarouselLayout.hero, direction: TextDirection.rtl));
    expect(_mask(tester, 0).right, _width);
    expect(_mask(tester, 1).left, 0);
    await _tapAt(tester, 350);
    await _tapAt(tester, 20);
    expect(_taps, [0, 1]);
    await _fling(tester, 200, 2000);
    expect(_scroll.offset, closeTo(_heroStep, 0.5));
    expect(_mask(tester, 1).right, closeTo(_width, 0.01));
  });

  testWidgets('one item fills the width', (tester) async {
    await tester
        .pumpWidget(_app(M3CarouselLayout.multiBrowse, count: 1));
    expect(_mask(tester, 0).width, _width);
  });

  testWidgets('each item is a named button that knows its place',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(M3CarouselLayout.hero));
    for (var i = 0; i < 2; i++) {
      final node = tester.getSemantics(find.bySemanticsLabel('Album $i'));
      expect(
          node,
          isSemantics(
              label: 'Album $i',
              isButton: true,
              isEnabled: true,
              hasTapAction: true));
      // As in a ListView, the index is on the node around the button.
      expect(node.parent!.indexInParent, i);
    }
    final scrolls = <int>[];
    void walk(SemanticsNode node) {
      if (node.scrollChildCount case final count?) scrolls.add(count);
      node.visitChildren((child) {
        walk(child);
        return true;
      });
    }

    walk(tester.binding.renderViews.first.owner!.semanticsOwner!
        .rootSemanticsNode!);
    expect(scrolls, [8]);
    // The visible width of the peek, not of the image behind it.
    final peek = tester.getSemantics(find.bySemanticsLabel('Album 1'));
    expect(peek.rect.width, closeTo(56, 0.01));
    handle.dispose();
  });

  testWidgets('without onTap an item is a named picture, not a button',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(M3CarouselLayout.hero, tappable: false));
    expect(tester.getSemantics(find.bySemanticsLabel('Album 0')),
        isSemantics(label: 'Album 0', isImage: true, isButton: false));
    handle.dispose();
  });

  testWidgets('labels show on wide items only', (tester) async {
    await tester.pumpWidget(_app(M3CarouselLayout.multiBrowse));
    double opacity(int i) {
      RenderObject box = tester.renderObject(find.text('Label $i'));
      while (box.parent is! RenderSliver) {
        box = box.parent!;
      }
      return (box as dynamic).labelOpacity as double;
    }

    expect(opacity(0), 1);
    expect(opacity(1), 0);
  });
}

/// Fills its box and counts how often it is laid out.
class _Probe extends SingleChildRenderObjectWidget {
  const _Probe({super.key, required this.onLayout});

  final VoidCallback onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderProbe(onLayout);
}

class _RenderProbe extends RenderProxyBox {
  _RenderProbe(this.onLayout);

  final VoidCallback onLayout;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() => onLayout();

  @override
  bool hitTestSelf(Offset position) => true;
}
