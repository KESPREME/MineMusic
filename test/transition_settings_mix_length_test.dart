import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The AutoMix mix length (Quick / Balanced / Long) and the one switch the queue shares with
/// Settings: stored like every other transition setting, defaulting to Balanced for someone who
/// has never chosen.

Future<TransitionSettings> _load(Map<String, Object> stored) async {
  SharedPreferences.setMockInitialValues(stored);
  final s = TransitionSettings();
  await s.load();
  return s;
}

void main() {
  group('mix length', () {
    test('a user who never chose one gets Balanced (the migration)', () async {
      // An install from before the choice existed: transitions on, AutoMix, a length slider.
      final s = await _load(<String, Object>{
        TransitionSettings.keyEnabled: true,
        TransitionSettings.keyStyle: 'automix',
        TransitionSettings.keyCrossfadeSeconds: 9,
      });
      expect(s.mixLength, MixLength.balanced);
      expect(s.crossfadeSeconds, 9, reason: 'the old slider is untouched');
      expect(s.isAutomix, isTrue);
    });

    test('a stored choice is read back', () async {
      for (final l in MixLength.values) {
        final s = await _load(<String, Object>{TransitionSettings.keyMixLength: l.name});
        expect(s.mixLength, l);
      }
    });

    test('a value this build does not know falls back to Balanced', () async {
      final s = await _load(<String, Object>{TransitionSettings.keyMixLength: 'epic'});
      expect(s.mixLength, MixLength.balanced);
    });

    test('a choice is persisted and notifies', () async {
      final s = await _load(<String, Object>{});
      var notified = 0;
      s.addListener(() => notified++);
      await s.setMixLength(MixLength.long);
      expect(s.mixLength, MixLength.long);
      expect(notified, 1);
      final p = await SharedPreferences.getInstance();
      expect(p.getString(TransitionSettings.keyMixLength), 'long');

      await s.setMixLength(MixLength.long);
      expect(notified, 1, reason: 'choosing what is chosen changes nothing');
    });

    test('changing it changes the plan version, so cached plans are made again', () async {
      final s = await _load(<String, Object>{});
      final before = s.planVersion;
      await s.setMixLength(MixLength.quick);
      expect(s.planVersion, isNot(before));
    });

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
