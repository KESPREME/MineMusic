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
/// every `canvas.saveLayer` the pictures record. The counts are a proxy for the
/// device's; the ceilings below exist so a later change cannot quietly add passes
/// back.
///
/// What the scene is, and is not: the real overlay and the real Now Playing
/// screen over a stand-in page with the real glass tab bar and pill (see
/// support/flight_scene.dart). The test engine has no Impeller, so every lens
/// draws its lite glass (two backdrop reads and a layer where the device's
/// shader lens makes one read): a count here is a floor for the app's, in other
/// units than the device's.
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
      for (final t in [0.25, 0.5, 0.75]) {
        final cost = await costAt(tester, scene, t);
        expect(PlayerDock.instance.docking, isTrue,
            reason: 'this is the dock flight, not the plain slide (t = $t)');
        expect(cost.total, lessThanOrEqualTo(_midFlightCeiling), reason: 'open, t = $t');
      }
    });

    testWidgets('closing: the same flight, from the open player', (tester) async {
      final scene = await mountFlightScene(tester);
      await scene.park(1.0);
      await tester.pump(const Duration(milliseconds: 300));
      final cost = await costAt(tester, scene, 0.5);
      expect(PlayerDock.instance.docking, isTrue);
      expect(cost.total, lessThanOrEqualTo(_midFlightCeiling), reason: 'close, t = 0.5');
    });
  });
}

/// Offscreen passes in a frame of the flight, in this scene, today.
const int _midFlightCeiling = 13;
