import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

/// The lengths the planner chooses between. The listener no longer picks one.
void main() {
  group('mix length', () {
    test('the lengths are 4, 8 and 16 bars (16, 32, 64 beats), and the middle of the rails when there is no grid', () {
      expect([for (final l in MixLength.values) l.bars], [4, 8, 16]);
      expect([for (final l in MixLength.values) l.beats], [16, 32, 64]);
      expect([for (final l in MixLength.values) (l.minMs, l.maxMs)], [(6000, 10000), (12000, 24000), (20000, 40000)]);
      expect([for (final l in MixLength.values) l.gridlessMs], [8000, 18000, 30000]);
    });

    test('each length steps down to the next shorter one, never below Quick', () {
      expect(MixLength.long.stepDown, MixLength.balanced);
      expect(MixLength.balanced.stepDown, MixLength.quick);
      expect(MixLength.quick.stepDown, isNull);
    });
  });
}
