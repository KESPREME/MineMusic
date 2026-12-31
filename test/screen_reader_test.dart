// A screen reader, as opposed to any accessibility service at all: a password
// manager or a button mapper turns Flutter's accessibleNavigation on too.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/screen_reader.dart';

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// What the native side does when the phone reports a change.
Future<void> _hostPushes(String method, Object? value) =>
    _messenger.handlePlatformMessage(
      AppPlatform.channel.name,
      AppPlatform.channel.codec.encodeMethodCall(MethodCall(method, value)),
      (_) {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final asked = <String>[];
  void host(Object? Function() answer) =>
      _messenger.setMockMethodCallHandler(AppPlatform.channel, (call) async {
        asked.add(call.method);
        return answer();
      });

  setUp(asked.clear);
  tearDown(() {
    _messenger.setMockMethodCallHandler(AppPlatform.channel, null);
    AppPlatform.listenForThermalChanges(null);
    AppPlatform.listenForScreenReaderChanges(null);
  });

  /// What [reader] says under a Flutter that reports [accessible].
  Future<bool> says(WidgetTester tester, ScreenReader reader,
      {required bool accessible}) async {
    late bool on;
    await tester.pumpWidget(MediaQuery(
      data: MediaQueryData(accessibleNavigation: accessible),
      child: Builder(builder: (context) {
        on = reader.isOn(context);
        return const SizedBox();
      }),
    ));
    return on;
  }

  testWidgets('the phone says no reader: another service does not count',
      (tester) async {
    host(() => false);
    final reader = ScreenReader(supported: true);
    addTearDown(reader.dispose);
    await reader.start();
    expect(asked, ['screenReader']);
    expect(await says(tester, reader, accessible: true), isFalse);
  });

  testWidgets('a change is heard, and told', (tester) async {
    host(() => false);
    final reader = ScreenReader(supported: true);
    addTearDown(reader.dispose);
    await reader.start();
    var told = 0;
    reader.changes.addListener(() => told++);
    await _hostPushes('screenReaderChanged', true);
    expect(told, 1);
    expect(await says(tester, reader, accessible: false), isTrue);
    await _hostPushes('screenReaderChanged', false);
    expect(await says(tester, reader, accessible: true), isFalse);
  });

  testWidgets('it shares the channel with the heat', (tester) async {
    host(() => null);
    int? heat;
    AppPlatform.listenForThermalChanges((status) => heat = status);
    final reader = ScreenReader(supported: true);
    addTearDown(reader.dispose);
    await reader.start();
    await _hostPushes('thermalChanged', 3);
    await _hostPushes('screenReaderChanged', true);
    expect(heat, 3);
    expect(await says(tester, reader, accessible: false), isTrue);
  });

  testWidgets('no answer, or not Android: Flutter is taken at its word',
      (tester) async {
    host(() => throw PlatformException(code: 'no'));
    final silent = ScreenReader(supported: true);
    final other = ScreenReader(supported: false);
    addTearDown(silent.dispose);
    addTearDown(other.dispose);
    await silent.start();
    asked.clear();
    await other.start();
    expect(asked, isEmpty);
    for (final reader in [silent, other]) {
      expect(await says(tester, reader, accessible: true), isTrue);
      expect(await says(tester, reader, accessible: false), isFalse);
    }
  });
}
