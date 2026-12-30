import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sent = <Object?>[];
  var now = Duration.zero;

  setUp(() {
    sent.clear();
    now = Duration.zero;
    M3Haptics.debugReset();
    M3Haptics.clock = () => now;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') sent.add(call.arguments);
      return null;
    });
  });

  tearDown(() {
    M3Haptics.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('each feeling maps to a system haptic', () {
    M3Haptics.tap();
    M3Haptics.toggle(true);
    M3Haptics.toggle(false);
    M3Haptics.step();
    M3Haptics.commit();
    expect(sent, [
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.heavyImpact',
    ]);
  });

  test('steps come at most once per 40 ms', () {
    for (var ms = 0; ms <= 100; ms += 10) {
      now = Duration(milliseconds: ms);
      M3Haptics.step();
    }
    expect(sent, hasLength(3), reason: 'at 0, 40 and 80 ms');
  });

  test('the step limit does not swallow other feelings', () {
    M3Haptics.step();
    M3Haptics.tap();
    M3Haptics.commit();
    expect(sent, hasLength(3));
  });

  test('a test can take the feelings instead of the phone', () {
    final felt = <M3Haptic>[];
    M3Haptics.perform = felt.add;
    M3Haptics.feel(M3Haptic.toggleOn);
    expect(felt, [M3Haptic.toggleOn]);
    expect(sent, isEmpty);
  });
}
