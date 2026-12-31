// A long page builds its shelves in quiet moments, one after another, and keeps
// them; it never does so while it is scrolled or out of sight.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/build_ahead.dart';

void main() {
  final built = <int>{};
  var builds = 0;

  Widget page(int count, {bool visible = true}) {
    // Outside the builder, as the pages have them.
    final slivers = [
      ShelfCount(
        count: count,
        child: SliverList.builder(
          itemCount: count,
          itemBuilder: (context, i) => KeptShelf(
            key: ValueKey(i),
            child: Builder(builder: (context) {
              built.add(i);
              builds++;
              // Of different heights: the page's length is a guess.
              return SizedBox(height: i.isEven ? 220 : 380);
            }),
          ),
        ),
      ),
    ];
    return MaterialApp(
      home: TickerMode(
        enabled: visible,
        child: BuildAhead(
          builder: (context, reach) =>
              CustomScrollView(scrollCacheExtent: reach, slivers: slivers),
        ),
      ),
    );
  }

  setUp(() {
    built.clear();
    builds = 0;
  });

  Future<void> quiet(WidgetTester tester, int ms) async {
    for (var t = 0; t < ms; t += 30) {
      await tester.pump(const Duration(milliseconds: 30));
    }
  }

  testWidgets('the first frame builds what is near, and the rest follows',
      (tester) async {
    await tester.pumpWidget(page(20));
    final first = built.length;
    expect(first, lessThan(7));
    var most = 0;
    for (var t = 0; t < 4000; t += 30) {
      final before = built.length;
      await tester.pump(const Duration(milliseconds: 30));
      if (built.length - before > most) most = built.length - before;
    }
    expect(built.length, 20);
    expect(most, lessThanOrEqualTo(2), reason: 'shelves in one frame');
    // Each built once, and then nothing more to do.
    expect(builds, 20);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.widget<CustomScrollView>(find.byType(CustomScrollView))
        .scrollCacheExtent!.value, BuildAhead.usual);
    // Scrolled through, nothing is built again.
    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -3000), 6000);
    await tester.pumpAndSettle();
    expect(builds, 20);
  });

  testWidgets('it waits while the page is under a finger', (tester) async {
    await tester.pumpWidget(page(20));
    final finger = await tester.startGesture(const Offset(400, 400));
    await finger.moveBy(const Offset(0, -30));
    await finger.moveBy(const Offset(0, -5));
    await tester.pump();
    final held = built.length;
    await quiet(tester, 3000);
    expect(built.length, held);
    await finger.up();
    await quiet(tester, 4000);
    expect(built.length, 20);
  });

  testWidgets('it waits behind another tab', (tester) async {
    await tester.pumpWidget(page(20, visible: false));
    await quiet(tester, 3000);
    expect(built.length, lessThan(7));
    await tester.pumpWidget(page(20));
    await quiet(tester, 4000);
    expect(built.length, 20);
  });

  testWidgets('another page with as many shelves is built as well',
      (tester) async {
    Widget over(Key key) => MaterialApp(
          home: BuildAhead(
            builder: (context, reach) => CustomScrollView(
              scrollCacheExtent: reach,
              slivers: [
                ShelfCount(
                  key: key,
                  count: 20,
                  child: SliverList.builder(
                    itemCount: 20,
                    itemBuilder: (context, i) => KeptShelf(
                      child: Builder(builder: (context) {
                        built.add(i);
                        return const SizedBox(height: 300);
                      }),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
    await tester.pumpWidget(over(const ValueKey('feed')));
    await quiet(tester, 4000);
    expect(built.length, 20);
    built.clear();
    await tester.pumpWidget(over(const ValueKey('feed again')));
    expect(built.length, lessThan(7));
    await quiet(tester, 4000);
    expect(built.length, 20);
  });

  testWidgets('shelves that arrive later are built the same way',
      (tester) async {
    await tester.pumpWidget(page(12));
    await quiet(tester, 3000);
    await tester.pumpWidget(page(20));
    expect(built.length, lessThan(15));
    await quiet(tester, 4000);
    expect(built.length, 20);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
