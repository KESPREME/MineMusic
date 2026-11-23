import 'dart:io' as io;

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/player_dock.dart';

import 'support/flight_scene.dart';
import 'support/offscreen_cost.dart';

/// WHAT A DOCK FLIGHT ASKS THE GPU FOR.
///
/// On a OnePlus CPH2723 (120 Hz, profile, Impeller/Vulkan) the open/close flight
/// ran ~22 `saveLayer`s per frame, the raster thread spent more than the 8.3 ms
/// budget on them, and `queueBuffer` waited on the GPU. Nothing in a test can
/// time a GPU, so this file counts what the framework hands the engine instead
/// (see support/offscreen_cost.dart): layers that force an offscreen pass, and
/// every `canvas.saveLayer` the pictures record, those that reach the screen.
/// The counts are a proxy for the device's; the ceilings below exist so a later
/// change cannot quietly add passes back.
///
/// What the scene is, and is not: the real overlay and the real Now Playing
/// screen over a stand-in page with the real glass tab bar and pill (see
/// support/flight_scene.dart). The test engine has no Impeller, so every lens
/// draws its lite glass (two backdrop reads and a layer where the device's
/// shader lens makes one read), and the page is a list of boxes, not the feed:
/// a count here is a floor for the app's, in other units than the device's.
void main() {
  late io.Directory dir;
  setUpAll(() => dir = setUpFlightScene());
  tearDownAll(() => tearDownFlightScene(dir));

  Future<OffscreenCost> costAt(WidgetTester tester, FlightScene scene, double t) async {
    await scene.park(t);
    final cost = measureOffscreenPasses(tester);
    // ignore: avoid_print
    print(cost.describe('t = $t'));
    return cost;
  }

  group('what the flight costs', () {
    testWidgets('opening: the passes across the flight stay under their ceiling', (tester) async {
      final scene = await mountFlightScene(tester);
      for (final e in _openCeilings.entries) {
        final cost = await costAt(tester, scene, e.key);
        expect(PlayerDock.instance.docking, isTrue,
            reason: 'this is the dock flight, not the plain slide (t = ${e.key})');
        expect(cost.total, lessThanOrEqualTo(e.value), reason: 'open, t = ${e.key}');
        // The player's own hero mask is hidden while the copy flies: the one mask
        // in the frame is the copy's.
        expect(cost.count('ShaderMaskLayer'), lessThanOrEqualTo(1), reason: 'open, t = ${e.key}');
      }
    });

    testWidgets('the deck capsule is flat while the player flies and glass once it has landed', (tester) async {
      final scene = await mountFlightScene(tester);
      // Where the capsule is on the screen: the last stretch of the flight.
      final flying = await costAt(tester, scene, 0.99);
      expect(flying.ownedBy('LiquidLens'), 0, reason: 'flat in flight');
      final landed = await costAt(tester, scene, 1.0);
      expect(landed.ownedBy('LiquidLens'), greaterThan(0), reason: 'glass at rest');
    });

    testWidgets('closing: the same flight, from the open player', (tester) async {
      final scene = await mountFlightScene(tester);
      await scene.park(1.0);
      await tester.pump(const Duration(milliseconds: 300));
      for (final e in _closeCeilings.entries) {
          final cost = await costAt(tester, scene, e.key);
        expect(PlayerDock.instance.docking, isTrue);
        expect(cost.total, lessThanOrEqualTo(e.value), reason: 'close, t = ${e.key}');
      }
    });

    testWidgets('landed: the frames after the flight, the page out of them from the first', (tester) async {
      final scene = await mountFlightScene(tester);
      final landed = await costAt(tester, scene, 1.0);
      expect(PlayerDock.instance.docking, isFalse);
      expect(landed.total, lessThanOrEqualTo(_landedCeiling), reason: 'landed, page not yet covered');
      final landedPixels = await scene.pixels();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 16));
      expect(meanPixelDiff(landedPixels, await scene.pixels()), 0,
          reason: 'the page is out of the frame from the landing, the same picture as once it is covered');
      final covered = measureOffscreenPasses(tester);
      // ignore: avoid_print
      print(covered.describe('covered'));
      expect(covered.total, lessThanOrEqualTo(_coveredCeiling), reason: 'covered');
    });
  });
}

/// Offscreen passes that reach the screen in a frame of the flight, in this
/// scene, by progress, opening.
final Map<double, int> _openCeilings = {0.25: 9, 0.5: 9, 0.75: 10, 0.9: 10, 0.99: 2};

/// The same, closing: the player was open and still, then pulled down.
final Map<double, int> _closeCeilings = {0.99: 2, 0.5: 9};

/// The frame the flight ends on. The page is out of it from this frame, not from
/// the cover's settle delay later.
const int _landedCeiling = 5;

/// Once the page is covered: the player at rest.
const int _coveredCeiling = 5;
