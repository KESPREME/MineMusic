import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/liquid_glass_pill.dart';
import 'package:music_streaming_app/widgets/player_dock.dart';

import 'support/flight_scene.dart';

/// THE PLAYER'S DECK, WHILE THE PLAYER FLIES.
///
/// During the dock flight the whole player is under a fade, so the glass capsule
/// in its deck samples only the player's own wash through it. It is drawn flat
/// for that time: the tint and the rim, no backdrop read (one offscreen pass
/// less on the device, three in the test engine's lite glass). At rest it is the
/// glass it always was.
void main() {
  final key = GlobalKey();
  var taps = 0;

  Future<void> mount(WidgetTester tester, {required bool flatWhileDocking}) async {
    tester.view.physicalSize = const Size(400, 200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(PlayerDock.instance.debugReset);
    PlayerDock.instance.debugReset();
    taps = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: key,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // The player's wash, in miniature: a smooth gradient with a bloom.
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0.0, 0.2),
                    radius: 1.3,
                    colors: [Color(0xFF3A2A66), Color(0xFF1A1450), Color(0xFF0A0A24)],
                  ),
                ),
              ),
              Center(
                child: SizedBox(
                  width: 236,
                  height: 52,
                  child: LiquidGlassSegmented(
                    flatWhileDocking: flatWhileDocking,
                    segments: [
                      GlassSegment(
                        icon: const Icon(Icons.movie_outlined, color: Colors.white),
                        semanticLabel: 'Film tab',
                        isActive: false,
                        onTap: () => taps++,
                      ),
                      GlassSegment(
                        icon: const Icon(Icons.waves, color: Colors.white),
                        semanticLabel: 'Canvas tab',
                        isActive: false,
                        onTap: () => taps++,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<Uint8List> shot(WidgetTester tester) async {
    final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await tester.runAsync(() => box.toImage());
    final data = await tester.runAsync(() => image!.toByteData());
    return data!.buffer.asUint8List();
  }

  group('the deck capsule', () {
    testWidgets('is glass at rest and flat while the flight is under way', (tester) async {
      await mount(tester, flatWhileDocking: true);
      expect(find.byType(BackdropFilter), findsWidgets, reason: 'glass at rest reads its backdrop');

      PlayerDock.instance.setDocking(true);
      await tester.pump();
      expect(find.byType(BackdropFilter), findsNothing, reason: 'flat in flight');

      PlayerDock.instance.setDocking(false);
      await tester.pump();
      expect(find.byType(BackdropFilter), findsWidgets, reason: 'glass again once it lands');
    });

    testWidgets('a capsule that did not ask for it stays glass in flight', (tester) async {
      await mount(tester, flatWhileDocking: false);
      PlayerDock.instance.setDocking(true);
      await tester.pump();
      expect(find.byType(BackdropFilter), findsWidgets);
    });

    testWidgets('its segments still take a tap in flight', (tester) async {
      await mount(tester, flatWhileDocking: true);
      PlayerDock.instance.setDocking(true);
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Canvas tab'));
      expect(taps, 1);
    });

    testWidgets('the flat capsule looks like the glass: same pixels, give or take the rim', (tester) async {
      await mount(tester, flatWhileDocking: true);
      final glass = await shot(tester);
      PlayerDock.instance.setDocking(true);
      await tester.pump();
      final flat = await shot(tester);

      // Over the whole frame, and over the capsule alone (236 x 52 of 400 x 200).
      final whole = meanPixelDiff(glass, flat);
      final capsule = meanPixelDiffIn(glass, flat, width: 400, region: const Rect.fromLTWH(82, 74, 236, 52));
      // ignore: avoid_print
      print('deck flat vs glass: whole frame $whole/255, capsule $capsule/255');
      expect(whole, lessThanOrEqualTo(2.0));
      expect(capsule, lessThanOrEqualTo(_capsuleDiffCeiling));
    });
  });
}

/// How far the flat capsule may be from the glass one, averaged over the
/// capsule's own pixels, in 0..255. Measured 2.8 against the test engine's lite
/// glass, whose rim is a brightened copy of the backdrop; the flat rim is plain
/// white, so the two part company a little along it. The device's shader lens is
/// not in this number.
const double _capsuleDiffCeiling = 3.5;
