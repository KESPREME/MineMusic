import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/group_geometry.dart';

void main() {
  M3GroupGeometry group({
    List<double> minima = const [40, 40, 40],
    bool connected = false,
    bool rtl = false,
  }) =>
      M3GroupGeometry(
        slotWidths: const [80, 120, 100],
        minContentWidths: minima,
        restRadii: const [12, 16, 20],
        gap: 2,
        height: 48,
        connected: connected,
        rtl: rtl,
      );

  const idle = [0.0, 0.0, 0.0];

  test('ends borrow from one neighbour, centre borrows equal halves', () {
    final g = group();
    final items = g.update(pressed: idle, selected: idle);
    expect(items.map((e) => e.topLeft), [12, 16, 20]);
    expect(g.update(pressed: const [1, 0, 0], selected: idle), same(items));
    expect(items.map((e) => e.width), [92, 108, 100]);
    expect(items.map((e) => e.left), [0, 94, 204]);
    expect(items.first.contentScale, 1);
    expect(items[1].contentScale, .9);
    expect(items.first.topLeft, 4);
    final middle = items[1];
    g.update(pressed: const [0, 1, 0], selected: idle);
    expect(items[1], same(middle));
    expect(items.map((e) => e.width), [71, 138, 91]);
    expect(middle.centerX, 142);
    g.update(pressed: const [0, 0, 1], selected: idle);
    expect(items.map((e) => e.width), [80, 105, 115]);
    g.update(pressed: const [0, -.25, 0], selected: idle);
    expect(items.map((e) => e.width), [82.25, 115.5, 102.25]);
  });

  test('two ends divide scarce slack proportionally without a jump', () {
    final g = group(minima: const [40, 108, 40]);
    final items = g.update(pressed: const [1, 0, 1], selected: idle);
    expect(items[1].width, closeTo(108, 1e-10));
    expect((items[0].width - 80) / (items[2].width - 100), closeTo(.8, 1e-10));

    double first(double p, double q) =>
        g.update(pressed: [p, 0, q], selected: idle).first.width;
    const h = 1e-5;
    expect(first(1, h), closeTo(first(1, -h), .001));
    for (final p in [.9, 1.0, 1.1]) {
      final left = (first(p, 0) - first(p - h, 0)) / h;
      final right = (first(p + h, 0) - first(p, 0)) / h;
      expect(left, closeTo(right, .01));
    }
  });

  test('the tighter neighbour limits both halves of a centre press', () {
    final g = group(minima: const [78, 40, 40]);
    final items = g.update(pressed: const [0, 1, 0], selected: idle);
    expect(items[1].width, closeTo(124, .001));
    expect(items[1].centerX, closeTo(142, 1e-10));
  });

  test('connected outer caps stay round, selection wins over press', () {
    final g = group(connected: true);
    final items = g.update(pressed: idle, selected: idle);
    expect(items.map((e) => e.topLeft), [24, 8, 8]);
    expect(items.map((e) => e.bottomRight), [8, 8, 24]);
    g.update(pressed: const [1, 1, 1], selected: const [0, 1, .5]);
    expect(items.map((e) => e.bottomLeft), [24, 24, 14]);
    expect(items.map((e) => e.topRight), [4, 24, 24]);
  });

  test('a lone narrow slot has two caps and no transfer', () {
    final g = M3GroupGeometry(
      slotWidths: const [24],
      minContentWidths: const [24],
      gap: 4,
      height: 48,
      connected: true,
    );
    final item = g.update(pressed: const [1.3], selected: const [0]).single;
    expect(item.width, 24);
    expect(item.topLeft, 12);
    expect(item.topRight, 12);
  });

  test('5000 seeded states conserve span, slack, gaps and reflection', () {
    final random = Random(6276716);
    const eps = 1e-9;
    for (var state = 0; state < 5000; state++) {
      final n = 1 + random.nextInt(10);
      final gap = state.isEven ? 0.0 : 8 * random.nextDouble();
      final height = random.nextDouble() * 100;
      final widths = List.generate(n, (_) => random.nextDouble() * 200);
      final minima = List.generate(n,
          (i) => widths[i] * (random.nextBool() ? 1.0 : random.nextDouble()));
      final radii = List.generate(n, (_) => random.nextDouble() * 50);
      double spring(int _) => 1.6 * random.nextDouble() - .3;
      final presses = List.generate(n, spring);
      final selections = List.generate(n, spring);
      final ratio = random.nextDouble() * .4;
      final total = widths.reduce((a, b) => a + b) + gap * (n - 1);
      List<M3GroupItem> layout(bool rtl) => M3GroupGeometry(
            slotWidths: widths,
            minContentWidths: minima,
            gap: gap,
            height: height,
            connected: state % 3 == 0,
            rtl: rtl,
            restRadii: radii,
            expandedRatio: ratio,
          ).update(pressed: presses, selected: selections);

      final ltr = layout(false);
      final rtl = layout(true);
      var x = 0.0;
      for (var i = 0; i < n; i++) {
        final a = ltr[i];
        final b = rtl[i];
        final full = min(height, a.width) / 2;
        if (!(a.width >= minima[i] &&
            a.width == b.width &&
            (a.left - x).abs() < eps &&
            (a.centerX - (a.left + a.width / 2)).abs() < eps &&
            a.contentScale >= 0 &&
            a.contentScale <= 1 &&
            a.contentScale == b.contentScale &&
            (b.centerX + a.centerX - total).abs() < eps &&
            (b.left + a.left + a.width - total).abs() < eps &&
            a.topLeft == b.topRight &&
            a.topRight == b.topLeft &&
            a.bottomLeft == b.bottomRight &&
            a.bottomRight == b.bottomLeft &&
            [a.topLeft, a.topRight, a.bottomLeft, a.bottomRight]
                .every((r) => r >= 0 && r <= full))) {
          fail('State $state, slot $i, widths $widths, presses $presses');
        }
        x += a.width + gap;
      }
      expect(x - gap, closeTo(total, eps), reason: 'State $state');
      expect(ltr.first.left, 0);
      expect(rtl.last.left, 0);
    }
  });

  test('a button with its own ratio grows by that, the others by the row\'s', () {
    List<double> widths(List<double> pressed) => [
          for (final item in M3GroupGeometry(
            slotWidths: [48, 96, 48],
            minContentWidths: [24, 48, 24],
            gap: 8,
            height: 96,
            ratios: [null, .1, null],
          ).update(pressed: pressed, selected: [0, 0, 0]))
            item.width,
        ];
    final middle = widths([0, 1, 0]);
    expect(middle[1], closeTo(105.6, 1e-9));
    expect(middle[0], closeTo(43.2, 1e-9));
    expect(widths([1, 0, 0])[0], closeTo(55.2, 1e-9));
  });
}
