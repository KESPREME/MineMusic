import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/player_dock.dart';

/// THE DOCK: the open player becomes the mini player's pill - one sheet, with
/// the artwork flying home into the cover - and the real cover, words and
/// controls stand aside only while the copies fly.

class _CountPaints extends CustomPainter {
  _CountPaints(this.onPaint);
  final VoidCallback onPaint;
  @override
  void paint(Canvas canvas, Size size) => onPaint();
  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

void main() {
  const screen = Size(412, 915);
  const pill = Rect.fromLTWH(16, 752, 380, 52);
  const mini = Rect.fromLTWH(24, 760, 36, 36);
  const open = Rect.fromLTWH(0, 0, 412, 760);

  DockFrame at(double t) => dockFrame(
      t: t,
      screen: screen,
      pill: pill,
      mini: mini,
      open: open,
      miniCorner: 10,
      openCorner: 20);

  group('geometry', () {
    test('open is the screen and the player\'s artwork, closed is the pill and its cover', () {
      expect(at(1).surface, Offset.zero & screen);
      expect(at(1).radius, 0);
      expect(at(1).cover, open);
      expect(at(1).coverCorner, 20);
      expect(at(1).washAlpha, 0);
      expect(at(1).shadow, 0);
      expect(at(1).controls, 0);
      expect(at(0).surface, pill);
      expect(at(0).radius, kDockPillRadius);
      expect(at(0).cover, mini);
      expect(at(0).coverCorner, 10);
      expect(at(0).washAlpha, 0, reason: 'the pill\'s own glass, not paint');
      expect(at(0).shadow, 0);
      expect(at(0).controls, 1);
    });

    test('the sheet\'s top is linear in progress: it stays under the finger', () {
      for (var i = 0; i <= 100; i++) {
        final t = i / 100;
        expect(at(t).surface.top, closeTo((1 - t) * pill.top, 1e-9), reason: 't=$t');
      }
    });

    test('every edge closes in one direction only, and never past the pill', () {
      var last = at(1);
      for (var i = 999; i >= 0; i--) {
        final f = at(i / 1000);
        final why = 't=${i / 1000}';
        expect(f.surface.left, greaterThanOrEqualTo(last.surface.left), reason: why);
        expect(f.surface.top, greaterThanOrEqualTo(last.surface.top), reason: why);
        expect(f.surface.right, lessThanOrEqualTo(last.surface.right), reason: why);
        expect(f.surface.bottom, lessThanOrEqualTo(last.surface.bottom), reason: why);
        expect(f.radius, greaterThanOrEqualTo(last.radius), reason: why);
        expect(f.cover.center.dy, greaterThanOrEqualTo(last.cover.center.dy), reason: why);
        expect(f.cover.width, lessThanOrEqualTo(last.cover.width), reason: why);
        expect(f.surface.left, lessThanOrEqualTo(pill.left), reason: why);
        expect(f.surface.bottom, greaterThanOrEqualTo(pill.bottom), reason: why);
        // Nothing jumps: a thousandth of the way is at most a couple of pixels.
        expect((f.surface.top - last.surface.top).abs(), lessThan(2), reason: why);
        expect((f.surface.height - last.surface.height).abs(), lessThan(3), reason: why);
        expect((f.cover.center - last.cover.center).distance, lessThan(2), reason: why);
        last = f;
      }
    });

    test('the cover stays on the sheet all the way down', () {
      for (var i = 0; i <= 100; i++) {
        final f = at(i / 100);
        expect(f.surface.inflate(0.5).contains(f.cover.topLeft), isTrue, reason: 't=${i / 100}');
        expect(f.surface.inflate(0.5).contains(f.cover.center), isTrue, reason: 't=${i / 100}');
      }
    });

    test('the player is painted over before it stops being painted', () {
      // Skipping the player's paint is only invisible under an opaque wash.
      for (var i = 0; i <= 1000; i++) {
        final f = at(i / 1000);
        if (f.playerHidden && f.c <= kDockUncoverFrom) {
          expect(f.washAlpha, 1.0, reason: 't=${i / 1000}');
          expect(f.wash, f.surface, reason: 't=${i / 1000}');
        }
      }
    });

    test('the wash draws back into the cover to uncover the pill\'s glass', () {
      expect(at(1 - kDockUncoverFrom).wash, at(1 - kDockUncoverFrom).surface);
      var last = at(1 - kDockUncoverFrom).wash;
      for (var c = kDockUncoverFrom; c < 1; c += 0.005) {
        final f = at(1 - c);
        expect(f.wash.width, lessThanOrEqualTo(last.width + 1e-9), reason: 'c=$c');
        expect(f.wash.height, lessThanOrEqualTo(last.height + 1e-9), reason: 'c=$c');
        expect(f.surface.inflate(0.5).contains(f.wash.topLeft), isTrue, reason: 'c=$c');
        last = f.wash;
      }
      expect(at(0).wash, mini);
    });
  });

  group('the real artworks', () {
    setUp(() => PlayerDock.instance.debugReset());

    testWidgets('stand aside only while the copy flies', (tester) async {
      var miniPaints = 0, artPaints = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(children: [
          Positioned(
            left: 0,
            top: 0,
            width: 200,
            height: 200,
            child: DockPlayerArt(
              enabled: true,
              corner: 20,
              sleeve: (_) => const SizedBox(),
              child: CustomPaint(painter: _CountPaints(() => artPaints++)),
            ),
          ),
          Positioned(
            left: 10,
            top: 500,
            width: 36,
            height: 36,
            child: DockMiniArt(corner: 10, child: CustomPaint(painter: _CountPaints(() => miniPaints++))),
          ),
        ]),
      ));
      expect(PlayerDock.instance.miniRect(), const Rect.fromLTWH(10, 500, 36, 36));
      expect(PlayerDock.instance.artRect(), const Rect.fromLTWH(0, 0, 200, 200));
      expect(PlayerDock.instance.miniCorner, 10);
      expect(PlayerDock.instance.sleeve, isNotNull);

      final m0 = miniPaints, a0 = artPaints;
      PlayerDock.instance.setDocking(true);
      await tester.pump();
      expect(miniPaints, m0, reason: 'cover hidden while docking');
      expect(artPaints, a0, reason: 'player artwork hidden while docking');

      PlayerDock.instance.setDocking(false);
      await tester.pump();
      expect(miniPaints, greaterThan(m0));
      expect(artPaints, greaterThan(a0));
    });

    testWidgets('a disabled player artwork takes no part (lyrics or queue open)', (tester) async {
      var paints = 0;
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: DockPlayerArt(
          enabled: false,
          corner: 20,
          sleeve: (_) => const SizedBox(),
          child: CustomPaint(painter: _CountPaints(() => paints++)),
        ),
      ));
      expect(PlayerDock.instance.artRect(), isNull);
      final p0 = paints;
      PlayerDock.instance.setDocking(true);
      await tester.pump();
      // Not hidden: nothing is flying in its place.
      expect(paints, greaterThan(p0));
      PlayerDock.instance.setDocking(false);
    });

    testWidgets('a cover that leaves is forgotten; a newer one is not cleared by an older one', (tester) async {
      Widget cover(Key k) => DockMiniArt(key: k, corner: 8, child: const SizedBox(width: 30, height: 30));
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [cover(const ValueKey('a'))]),
      ));
      expect(PlayerDock.instance.miniRect(), isNotNull);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [cover(const ValueKey('a')), cover(const ValueKey('b'))]),
      ));
      final withB = PlayerDock.instance.miniRect();
      expect(withB!.top, 30, reason: 'the newest cover wins');
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [cover(const ValueKey('b'))]),
      ));
      expect(PlayerDock.instance.miniRect(), isNotNull, reason: 'a leaving the tree did not clear b');
      await tester.pumpWidget(const SizedBox());
      expect(PlayerDock.instance.miniRect(), isNull);
    });

    testWidgets('a header cover docks with a hard edge; the hero keeps its fade', (tester) async {
      Widget art({required bool hero, required bool queue}) => Directionality(
            textDirection: TextDirection.ltr,
            child: Stack(children: [
              Positioned(
                left: 20,
                top: 56,
                width: 46,
                height: 46,
                child: DockPlayerArt(
                  key: const ValueKey('hero'),
                  enabled: hero,
                  corner: 8,
                  softEdge: false,
                  sleeve: (_) => const SizedBox(),
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned(
                left: 20,
                top: 300,
                width: 46,
                height: 46,
                child: DockPlayerArt(
                  key: const ValueKey('queue'),
                  enabled: queue,
                  corner: 8,
                  softEdge: false,
                  sleeve: (_) => const SizedBox(),
                  child: const SizedBox.expand(),
                ),
              ),
            ]),
          );
      // Lyrics open: the landed hero is the docking end.
      await tester.pumpWidget(art(hero: true, queue: false));
      expect(PlayerDock.instance.artRect(), const Rect.fromLTWH(20, 56, 46, 46));
      expect(PlayerDock.instance.artSoftEdge, isFalse);
      // Queue takes the header over: its cover docks, the hero is let go.
      await tester.pumpWidget(art(hero: false, queue: true));
      expect(PlayerDock.instance.artRect(), const Rect.fromLTWH(20, 300, 46, 46));
      // Mid-flight neither end is attached: the plain slide.
      await tester.pumpWidget(art(hero: false, queue: false));
      expect(PlayerDock.instance.artRect(), isNull);
    });
  });

  group('edge fade', () {
    const screen = Size(412, 915);
    const pill = Rect.fromLTWH(10, 694, 380, 52);
    const mini = Rect.fromLTWH(20, 700, 40, 40);
    const open = Rect.fromLTWH(20, 56, 46, 46);
    DockFrame at(double t, {bool softEdge = true}) => dockFrame(
        t: t,
        screen: screen,
        pill: pill,
        mini: mini,
        open: open,
        miniCorner: 8,
        openCorner: 8,
        softEdge: softEdge);

    test('a soft-edged hero firms up over the first half of the way', () {
      expect(at(1).edgeFade, 1);
      expect(at(0.75).edgeFade, closeTo(0.5, 1e-9));
      expect(at(0.5).edgeFade, 0);
      expect(at(0).edgeFade, 0);
    });
    test('a hard-edged header cover never fades', () {
      for (final t in [0.0, 0.3, 1.0]) {
        expect(at(t, softEdge: false).edgeFade, 0);
      }
    });
  });
}
