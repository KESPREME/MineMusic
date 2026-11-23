// The tab pages under the search overlay.
//
// The embedded search overlay is opaque once it has slid in, yet the page under
// it kept painting and ticking. `MainScreen` now puts the tab stack behind a
// `CoveredGate` that is switched on when the overlay's entry animation
// completes (`SearchRevealProbe`) and off, in the same frame, by whatever starts
// the overlay leaving. `MainScreen` itself is too heavy to mount, so this
// builds the same composition: the gate over a page, and an `AnimatedSwitcher`
// configured like the one in `main.dart`.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/covered_gate.dart';
import 'package:music_streaming_app/widgets/search_reveal_probe.dart';

const _overlayKey = ValueKey('search_overlay');

/// A page with a running ticker and a painter that counts its paints.
class _Page extends StatefulWidget {
  const _Page({required this.paints});
  final List<int> paints;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: const Size(100, 100),
          painter: _CountingPainter(widget.paints, controller),
        ),
      );
}

class _CountingPainter extends CustomPainter {
  _CountingPainter(this.paints, Listenable repaint) : super(repaint: repaint);
  final List<int> paints;
  @override
  void paint(Canvas canvas, Size size) => paints.add(1);
  @override
  bool shouldRepaint(covariant CustomPainter old) => true;
}

/// `main.dart`'s shape: the gated page under an `AnimatedSwitcher` whose
/// overlay is wrapped in the probe. [materialYou] stands for the line in
/// `MainScreen.build` that drops a cover the glass overlay earned.
Widget _shell({
  required bool show,
  required ValueNotifier<bool> cover,
  required List<int> paints,
  bool materialYou = false,
}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Builder(builder: (context) {
            if (materialYou) dropSearchCoverForMaterialYou(context, cover);
            return const SizedBox.shrink();
          }),
          CoveredGate(covered: cover, child: _Page(paints: paints)),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              final transition = FadeTransition(opacity: animation, child: child);
              return child.key == _overlayKey
                  ? SearchRevealProbe(
                      animation: animation,
                      onRevealed: () => cover.value = true,
                      child: transition,
                    )
                  : transition;
            },
            child: show
                ? const SizedBox.expand(
                    key: _overlayKey,
                    child: ColoredBox(color: Color(0xFF000000)),
                  )
                : const SizedBox.shrink(key: ValueKey('search_gone')),
          ),
        ],
      ),
    );

void main() {
  late ValueNotifier<bool> cover;
  late List<int> paints;

  setUp(() {
    cover = ValueNotifier<bool>(false);
    paints = <int>[];
  });
  tearDown(() => cover.dispose());

  _PageState page(WidgetTester tester) => tester.state<_PageState>(find.byType(_Page));
  bool tickersOn(WidgetTester tester) =>
      TickerMode.valuesOf(tester.element(find.byType(_Page))).enabled;

  testWidgets('while the overlay is still coming in, the page paints and ticks',
      (tester) async {
    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pumpWidget(_shell(show: true, cover: cover, paints: paints));
    await tester.pump();
    final before = paints.length;
    final at = page(tester).controller.value;

    await tester.pump(const Duration(milliseconds: 100));

    expect(cover.value, isFalse, reason: 'the overlay is not opaque yet');
    expect(paints.length, greaterThan(before));
    expect(page(tester).controller.value, isNot(at));
    expect(tickersOn(tester), isTrue);
  });

  testWidgets('once the overlay has landed, the page stops ticking and painting',
      (tester) async {
    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pumpWidget(_shell(show: true, cover: cover, paints: paints));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(cover.value, isTrue);
    expect(tickersOn(tester), isFalse, reason: 'tickers under the page are muted');
    final frozenAt = paints.length;
    final valueAt = page(tester).controller.value;
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(paints.length, frozenAt, reason: 'a covered page must not paint');
    expect(page(tester).controller.value, valueAt);
  });

  testWidgets('it paints again in the same frame the overlay starts to leave',
      (tester) async {
    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pumpWidget(_shell(show: true, cover: cover, paints: paints));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(cover.value, isTrue);
    final frozenAt = paints.length;

    // What `_exitSearch` and `_pushDetailFromSearch` do, in one event.
    cover.value = false;
    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pump();

    expect(paints.length, greaterThan(frozenAt),
        reason: 'the page is there from the first frame of the close');
    expect(tickersOn(tester), isTrue);
  });

  testWidgets('closing before the entry has finished never covers the page',
      (tester) async {
    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pumpWidget(_shell(show: true, cover: cover, paints: paints));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(cover.value, isFalse);
    expect(tickersOn(tester), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second entry (back from a pushed page) covers it again',
      (tester) async {
    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pumpWidget(_shell(show: true, cover: cover, paints: paints));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(cover.value, isTrue);

    cover.value = false;
    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(cover.value, isFalse);

    await tester.pumpWidget(_shell(show: true, cover: cover, paints: paints));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(cover.value, isTrue);
    expect(tickersOn(tester), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a cover the glass overlay earned does not survive Material You',
      (tester) async {
    await tester.pumpWidget(_shell(show: false, cover: cover, paints: paints));
    await tester.pumpWidget(_shell(show: true, cover: cover, paints: paints));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(cover.value, isTrue);
    expect(tickersOn(tester), isFalse);
    final frozenAt = paints.length;

    // Material You is switched on while the search overlay is up (Settings was
    // opened from the search header). Its page is not known to be opaque, so the
    // tab pages behind it must be drawn again.
    await tester
        .pumpWidget(_shell(show: true, cover: cover, paints: paints, materialYou: true));
    await tester.pump();
    await tester.pump();

    expect(cover.value, isFalse);
    expect(tickersOn(tester), isTrue);
    expect(paints.length, greaterThan(frozenAt));
    expect(tester.takeException(), isNull);

    // Back to glass: nothing re-covers it until a new entry completes.
    await tester.pumpWidget(_shell(show: true, cover: cover, paints: paints));
    await tester.pump(const Duration(milliseconds: 400));
    expect(cover.value, isFalse);
  });

  testWidgets('with no cover to drop, the Material You line schedules nothing',
      (tester) async {
    await tester.pumpWidget(
        _shell(show: false, cover: cover, paints: paints, materialYou: true));
    await tester.pump();
    expect(cover.value, isFalse);
    expect(tickersOn(tester), isTrue);
    expect(tester.takeException(), isNull);
  });
}
