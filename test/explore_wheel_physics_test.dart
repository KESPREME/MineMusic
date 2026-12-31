import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/presentation/explore/explore_wheel_physics.dart';

void main() {
  group('SnapScrollPhysics', () {
    test('snapTarget rounds to nearest row', () {
      expect(SnapScrollPhysics.snapTarget(250, 120), 240);
      expect(SnapScrollPhysics.snapTarget(310, 120), 360);
    });
    test('released at rest, a clear drag turns the page and a slight one does not',
        () {
      double? landing(double page, int row, {double velocity = 0}) {
        final physics =
            SnapScrollPhysics(itemExtent: 800, settledRow: () => row);
        final at = FixedScrollMetrics(
          minScrollExtent: 0,
          maxScrollExtent: 8000,
          pixels: page * 800,
          viewportDimension: 800,
          axisDirection: AxisDirection.down,
          devicePixelRatio: 1,
        );
        return physics.createBallisticSimulation(at, velocity)!.x(10) / 800;
      }

      expect(landing(3.25, 3), closeTo(4, .01));
      expect(landing(2.75, 3), closeTo(2, .01));
      expect(landing(3.12, 3), closeTo(3, .01));
      expect(landing(2.9, 3), closeTo(3, .01));
      // Still on its way from somewhere else: the nearest.
      expect(landing(5.3, 3), closeTo(5, .01));
      // A flick back is a flick back.
      expect(landing(3.3, 3, velocity: -900), closeTo(3, .01));
    });
    test('indexFor', () {
      expect(SnapScrollPhysics.indexFor(250, 120), 2);
      expect(SnapScrollPhysics.indexFor(0, 120), 0);
    });
  });
}
