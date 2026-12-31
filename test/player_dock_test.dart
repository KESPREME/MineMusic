import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/dock_flight.dart';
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
  const open = Rect.fromLTWH(0, 0, 412, 440);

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
      expect(at(0).pillLook, 1);
      expect(at(0).shadow, 0);
      expect(at(0).controls, 1);
    });

    test('the sheet\'s top is under the finger for most of the way, never behind it', () {
      for (var i = 0; i <= 100; i++) {
        final t = i / 100;
        if (t >= 0.3) {
          expect(at(t).surface.top, closeTo((1 - t) * pill.top, 1e-9), reason: 't=$t');
        }
        expect(at(t).surface.top, greaterThanOrEqualTo((1 - t) * pill.top - 1e-9), reason: 't=$t');
      }
    });

    test('it eases into the pill, so the last frames change next to nothing', () {
      for (var i = 0; i <= 40; i++) {
        final c = 0.96 + i / 1000;
        final f = at(1 - c);
        final why = 'c=$c';
        for (final (a, b) in [(f.surface, pill), (f.cover, mini)]) {
          expect((a.top - b.top).abs(), lessThan(9), reason: why);
          expect((a.bottom - b.bottom).abs(), lessThan(9), reason: why);
          expect((a.left - b.left).abs(), lessThan(9), reason: why);
          expect((a.right - b.right).abs(), lessThan(9), reason: why);
        }
        expect(f.radius, kDockPillRadius, reason: why);
        expect(f.pillLook, greaterThan(0.99), reason: 'the hairline is already there: $why');
      }
      // Arriving at rest, not at speed.
      expect((at(0.001).surface.top - pill.top).abs(), lessThan(0.05));
      expect((at(0.001).cover.height - mini.height).abs(), lessThan(0.05));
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
        expect(f.cover.top, greaterThanOrEqualTo(last.cover.top), reason: why);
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

    test('the cover is on the sheet all the way down and goes on filling it', () {
      for (var i = 0; i <= 1000; i++) {
        final f = at(i / 1000);
        final why = 'c=${f.c}';
        expect(f.cover.left, greaterThanOrEqualTo(f.surface.left - 0.01), reason: why);
        expect(f.cover.top, greaterThanOrEqualTo(f.surface.top - 0.01), reason: why);
        expect(f.cover.right, lessThanOrEqualTo(f.surface.right + 0.01), reason: why);
        expect(f.cover.bottom, lessThanOrEqualTo(f.surface.bottom + 0.01), reason: why);
        if (f.c >= 0.3 && f.c <= 0.9) {
          expect(f.cover.height / f.surface.height, greaterThanOrEqualTo(0.45), reason: why);
        }
      }
    });

    test('the sheet is solid from the player\'s fade until it all but is the pill', () {
      var last = 0.0;
      for (var i = 0; i <= 1000; i++) {
        final f = at(1 - i / 1000);
        final why = 'c=${f.c}';
        if (f.c >= kDockFadeTo && f.c <= kDockSettleFrom) {
          expect(f.washAlpha, 1.0, reason: why);
        }
        // Skipping the player's paint is only invisible under a solid wash, or
        // once the sheet is giving way to the pill's own glass.
        if (f.playerHidden && f.c <= kDockSettleFrom) {
          expect(f.washAlpha, 1.0, reason: why);
        }
        if (f.c <= kDockSettleFrom) {
          expect(f.washAlpha, greaterThanOrEqualTo(last), reason: why);
        } else {
          expect(f.washAlpha, lessThanOrEqualTo(last), reason: why);
          expect(f.pillLook, 1, reason: 'it looks like the pill as it gives way: $why');
        }
        last = f.washAlpha;
      }
    });
  });

  group('the words', () {
    DockText words(Rect rect, double size) => DockText(
          rect: rect,
          laidOut: rect.size,
          text: TextSpan(text: 'x', style: TextStyle(fontSize: size)),
          textAlign: TextAlign.start,
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
          maxLines: 1,
          ellipsis: true,
          locale: null,
          strutStyle: null,
          textWidthBasis: TextWidthBasis.parent,
          textHeightBehavior: null,
          minWidth: 0,
          maxWidth: rect.width,
        );

    // [scale] is the text size asked for: 1, or large text.
    ({Size screen, Rect pill, Rect mini, Rect open, List<DockText> player, List<DockText> mine, List<DockText> glyphs})
        layout(Size screen, {Rect? open, bool inline = false, double scale = 1}) {
      final width = inline ? 220.0 : screen.width - 32;
      final left = inline ? (screen.width - width) / 2 : 16.0;
      final pill = Rect.fromLTWH(left, screen.height - 150, width, 52);
      final mini = Rect.fromLTWH(pill.left + 8, pill.top + 8, 32, 32);
      final sleeve = open ?? Rect.fromLTWH(0, 0, screen.width, screen.height * 0.48);
      final header = sleeve.width < 100;
      final x = header ? sleeve.right + 12 : 24.0;
      final y = header ? sleeve.top + 2 : sleeve.bottom + 20;
      final room = header ? screen.width - x - 110 : screen.width - 152;
      final glyphsFrom = pill.right - (inline ? 44 : 104);
      final wordsLeft = mini.right + 10;
      return (
        screen: screen,
        pill: pill,
        mini: mini,
        open: sleeve,
        player: [
          words(Rect.fromLTWH(x, y, room, 24 * scale), 20 * scale),
          words(Rect.fromLTWH(x, y + 26 * scale, room, 18 * scale), 14 * scale),
        ],
        mine: [
          words(Rect.fromLTWH(wordsLeft, pill.center.dy - 16 * scale,
              glyphsFrom - 4 - wordsLeft, 17 * scale), 13 * scale),
          if (!inline)
            words(Rect.fromLTWH(wordsLeft, pill.center.dy + 2,
                glyphsFrom - 4 - wordsLeft, 15 * scale), 11 * scale),
        ],
        glyphs: [
          for (var i = 0; i < (inline ? 1 : 3); i++)
            words(Rect.fromLTWH(glyphsFrom + i * 32, mini.center.dy - 11, 22, 22), 22),
        ],
      );
    }

    final layouts = {
      'portrait': layout(const Size(412, 915)),
      'beside the minimized tab bar': layout(const Size(412, 915), inline: true),
      'landscape': layout(const Size(915, 412), open: const Rect.fromLTWH(0, 0, 915, 150)),
      'a short screen': layout(const Size(360, 640)),
      'large text': layout(const Size(412, 915), scale: 1.6),
      'a lyrics or queue header': layout(const Size(412, 915), open: const Rect.fromLTWH(20, 72, 46, 46)),
      'a header, inline pill, large text':
          layout(const Size(412, 915), open: const Rect.fromLTWH(20, 72, 46, 46), inline: true, scale: 1.6),
    };

    for (final MapEntry(key: name, value: l) in layouts.entries) {
      test('$name: never over the cover, never two sets, over the controls never', () {
        for (var i = 0; i <= 1000; i++) {
          final f = dockFrame(
              t: 1 - i / 1000,
              screen: l.screen,
              pill: l.pill,
              mini: l.mini,
              open: l.open,
              miniCorner: 8,
              openCorner: 20);
          final why = 'c=${f.c}';
          expect(f.surface.inflate(0.01).contains(f.cover.topLeft), isTrue, reason: why);
          expect(f.cover.bottom, lessThanOrEqualTo(f.surface.bottom + 0.01), reason: why);
          expect(f.cover.right, lessThanOrEqualTo(f.surface.right + 0.01), reason: why);
          final lines = dockLines(f,
              open: l.open,
              mini: l.mini,
              pill: l.pill,
              playerWords: l.player,
              miniWords: l.mine,
              miniControls: l.glyphs);
          Rect of(DockLine line) {
            final height = line.form.laidOut.height * line.scale;
            final width = math.min(line.form.laidOut.width * line.scale, line.maxWidth);
            return Rect.fromLTWH(line.anchor.dx, line.anchor.dy - height / 2, width, height);
          }

          final shown = [
            for (final line in lines)
              if (line.alpha > 0 && line.maxWidth >= 16) line,
          ];
          final glyphs = [for (final line in shown) if (l.glyphs.contains(line.form)) line];
          // The pill's controls come with its words, not after them.
          final pills = [for (final line in lines) if (l.mine.contains(line.form)) line];
          if (l.open.width > 100) {
            for (final glyph in lines.where((line) => l.glyphs.contains(line.form))) {
              for (final word in pills) {
                expect(glyph.alpha, word.alpha, reason: why);
              }
            }
          }
          final said = [for (final line in shown) if (!l.glyphs.contains(line.form)) line];
          for (final line in shown) {
            expect(of(line).deflate(0.5).overlaps(f.cover), isFalse,
                reason: '$why ${of(line)} over ${f.cover}');
          }
          for (final line in said) {
            for (final glyph in glyphs) {
              expect(of(line).deflate(0.5).overlaps(of(glyph)), isFalse, reason: why);
            }
          }
          expect(said.length, lessThanOrEqualTo(2), reason: 'a title and an artist: $why');
          void expectAt(List<DockLine> drawn, List<DockText> rest, String end) => expect(
              drawn.map(of), [for (final w in rest) rectMoreOrLessEquals(w.rect, epsilon: 0.001)],
              reason: 'as in $end');
          if (i == 0) expectAt(said, l.player, 'the player');
          if (i == 1000) {
            expectAt(said, l.mine, 'the pill');
            expectAt(glyphs, l.glyphs, 'the pill');
          }
        }
      });
    }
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

  group('the travelling copy', () {
    const open = Rect.fromLTWH(50, 50, 300, 300);
    const mini = Rect.fromLTWH(24, 708, 36, 36);
    const pill = Rect.fromLTWH(16, 700, 368, 52);

    /// The copy alone at closing progress [c], in red: how much of it is at [at]
    /// of the cover, for each of them.
    Future<List<int>> redAt(WidgetTester tester, double c, List<Offset Function(Rect)> at,
        {double corner = 8}) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final frame = dockFrame(
          t: 1 - c,
          screen: const Size(400, 800),
          pill: pill,
          mini: mini,
          open: open,
          miniCorner: corner,
          openCorner: corner);
      final boundary = GlobalKey();
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: boundary,
          child: DockFlight(
            frame: frame,
            // As a placeholder or a picture on the device: canvas only.
            sleeve: (_) => const ColoredBox(color: Color(0xFFFF0000)),
            open: open,
            mini: mini,
            pill: pill,
            playerWords: const [],
            miniWords: const [],
            miniControls: const [],
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      final box = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = (await tester.runAsync(() => box.toImage()))!;
      final data = (await tester.runAsync(() => image.toByteData()))!;
      int red(Offset p) => data.getUint8((p.dy.floor() * image.width + p.dx.floor()) * 4);
      final out = [for (final point in at) red(point(frame.cover))];
      image.dispose();
      return out;
    }

    testWidgets('keeps its round corners while the soft edge is on it, with a '
        'picture that needs no layer of its own', (tester) async {
      final [centre, corner] = await redAt(tester, 0.2,
          [(r) => r.center, (r) => r.topLeft + const Offset(2, 2)],
          corner: 40);
      expect(centre, 255);
      expect(corner, 0, reason: 'outside the round corner');
    });

    testWidgets('its soft lower edge narrows with the way and never turns hard at once',
        (tester) async {
      // A pixel row at the foot, one a tenth up, and the middle.
      final points = [
        (Rect r) => r.bottomCenter - const Offset(0, 0.5),
        (Rect r) => r.bottomCenter - Offset(0, r.height * 0.1),
        (Rect r) => r.center,
      ];
      var lastTenth = -1;
      for (final c in [0.001, 0.05, 0.2, 0.35, 0.5]) {
        final [foot, tenth, centre] = await redAt(tester, c, points);
        expect(foot, lessThan(24), reason: 'still soft at the very foot, c=$c');
        expect(tenth, greaterThanOrEqualTo(lastTenth), reason: 'c=$c');
        expect(centre, 255, reason: 'c=$c');
        lastTenth = tenth;
      }
      final [foot, _, _] = await redAt(tester, 0.75, points);
      expect(foot, 255, reason: 'a hard edge once it is a small card');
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

    test('a soft-edged hero firms up bit by bit, hard by .7 of the way', () {
      expect(at(1).edgeFade, 1);
      var last = 1.0;
      for (var i = 1; i <= 100; i++) {
        final fade = at(1 - i / 100).edgeFade;
        expect(fade, lessThanOrEqualTo(last));
        expect(last - fade, lessThan(0.03), reason: 'no step');
        last = fade;
      }
      expect(at(0.3).edgeFade, 0);
      expect(at(0).edgeFade, 0);
    });
    test('a hard-edged header cover never fades', () {
      for (final t in [0.0, 0.3, 1.0]) {
        expect(at(t, softEdge: false).edgeFade, 0);
      }
    });
  });
}
