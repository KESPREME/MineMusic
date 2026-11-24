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

    test('the lengths are 8, 16 and 32 beats, and seconds when there is no grid', () {
      expect([for (final l in MixLength.values) l.beats], [8, 16, 32]);
      expect(MixLength.quick.gridlessMs, inInclusiveRange(4000, 6000));
      expect(MixLength.balanced.gridlessMs, inInclusiveRange(8000, 12000));
      expect(MixLength.long.gridlessMs, inInclusiveRange(12000, 20000));
    });
  });

  group('the AutoMix switch the queue shares', () {
    test('on makes AutoMix the style and turns transitions on', () async {
      final s = await _load(<String, Object>{});
      expect(s.isAutomix, isFalse);
      await s.setAutomix(true);
      expect(s.enabled, isTrue);
      expect(s.style, TransitionStyle.automix);
      expect(s.isAutomix, isTrue);

      final p = await SharedPreferences.getInstance();
      expect(p.getBool(TransitionSettings.keyEnabled), isTrue);
      expect(p.getString(TransitionSettings.keyStyle), 'automix');
    });

    test('from Crossfade it switches the style, not just the switch', () async {
      final s = await _load(<String, Object>{
        TransitionSettings.keyEnabled: true,
        TransitionSettings.keyStyle: 'crossfade',
      });
      await s.setAutomix(true);
      expect(s.style, TransitionStyle.automix);
      expect(s.enabled, isTrue);
    });

    test('off turns transitions off and leaves the style where it was', () async {
      final s = await _load(<String, Object>{
        TransitionSettings.keyEnabled: true,
        TransitionSettings.keyStyle: 'automix',
      });
      await s.setAutomix(false);
      expect(s.enabled, isFalse);
      expect(s.isAutomix, isFalse);
      expect(s.style, TransitionStyle.automix);

      final p = await SharedPreferences.getInstance();
      expect(p.getBool(TransitionSettings.keyEnabled), isFalse);
    });

    test('it is the same state the Settings screen reads', () async {
      final s = await _load(<String, Object>{});
      await s.setAutomix(true);
      // A second instance over the same store (the app restarting) sees it.
      final again = TransitionSettings();
      await again.load();
      expect(again.isAutomix, isTrue);
    });
  });
}
