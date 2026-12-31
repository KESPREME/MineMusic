import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/thermal_service.dart';

/// THE THERMAL SOURCE THIS FILE PINS.
///
/// A phone held at THERMAL_STATUS_SEVERE misses the vsync of every frame, so
/// the app stops the work nobody is waiting for (a background decode, a
/// decorative loop). The host answers "how hot is it" and tells Dart when that
/// changes; this file fakes the host, so what is under test is the mapping and
/// the defaults: unknown means cool, and nothing but Android ever throttles.

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// What the native side does when the OS reports a change.
Future<void> _hostPushes(Object? status) => _messenger.handlePlatformMessage(
      AppPlatform.channel.name,
      AppPlatform.channel.codec.encodeMethodCall(MethodCall('thermalChanged', status)),
      (_) {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<String> asked = <String>[];

  void host(Future<Object?> Function(MethodCall call) answer) {
    _messenger.setMockMethodCallHandler(AppPlatform.channel, (call) {
      asked.add(call.method);
      return answer(call);
    });
  }

  setUp(asked.clear);
  tearDown(() => _messenger.setMockMethodCallHandler(AppPlatform.channel, null));

  group('ThermalStatus', () {
    test('maps the OS codes in order, 0 (none) to 6 (shutdown)', () {
      expect(
        [for (var code = 0; code <= 6; code++) ThermalStatus.fromCode(code)],
        ThermalStatus.values,
      );
      expect(ThermalStatus.fromCode(3), ThermalStatus.severe);
    });

    test('an answer it cannot read means cool; a newer, hotter code means shutdown',
        () {
      expect(ThermalStatus.fromCode(null), ThermalStatus.none);
      expect(ThermalStatus.fromCode('hot'), ThermalStatus.none);
      expect(ThermalStatus.fromCode(-1), ThermalStatus.none);
      expect(ThermalStatus.fromCode(7), ThermalStatus.shutdown);
    });

    test('only severe and above count as severe', () {
      expect(
        {for (final s in ThermalStatus.values) s: s.isSevere},
        {
          ThermalStatus.none: false,
          ThermalStatus.light: false,
          ThermalStatus.moderate: false,
          ThermalStatus.severe: true,
          ThermalStatus.critical: true,
          ThermalStatus.emergency: true,
          ThermalStatus.shutdown: true,
        },
      );
    });
  });

  group('ThermalService', () {
    test('starts cool, before the host has said anything', () {
      final service = ThermalService(supported: true);
      addTearDown(service.dispose);
      expect(service.status.value, ThermalStatus.none);
      expect(service.isSevere, isFalse);
    });

    test('reads the status the host reports at start', () async {
      host((_) async => 4);
      final service = ThermalService(supported: true);
      addTearDown(service.dispose);

      await service.start();

      expect(asked, ['thermalStatus']);
      expect(service.status.value, ThermalStatus.critical);
      expect(service.isSevere, isTrue);
    });

    test('follows the host, and tells listeners only when it changes', () async {
      host((_) async => 0);
      final service = ThermalService(supported: true);
      addTearDown(service.dispose);
      await service.start();
      final seen = <ThermalStatus>[];
      service.status.addListener(() => seen.add(service.status.value));

      await _hostPushes(2);
      await _hostPushes(2);
      await _hostPushes(3);
      await _hostPushes(1);

      expect(seen, [
        ThermalStatus.moderate,
        ThermalStatus.severe,
        ThermalStatus.light,
      ]);
      expect(service.isSevere, isFalse);
    });

    test('a host that cannot answer (no plugin, an error) leaves it cool', () async {
      // No handler registered: MissingPluginException.
      final missing = ThermalService(supported: true);
      addTearDown(missing.dispose);
      await missing.start();
      expect(missing.status.value, ThermalStatus.none);

      host((_) async => throw PlatformException(code: 'APP'));
      final failing = ThermalService(supported: true);
      addTearDown(failing.dispose);
      await failing.start();
      expect(failing.status.value, ThermalStatus.none);
    });

    test('off Android it never asks the host and never throttles', () async {
      host((_) async => 5);
      final service = ThermalService(supported: false);
      addTearDown(service.dispose);

      await service.start();
      await _hostPushes(5);

      expect(asked, isEmpty);
      expect(service.status.value, ThermalStatus.none);
      expect(service.isSevere, isFalse);
    });

    test('starting twice asks once', () async {
      host((_) async => 1);
      final service = ThermalService(supported: true);
      addTearDown(service.dispose);

      await Future.wait([service.start(), service.start()]);

      expect(asked, ['thermalStatus']);
    });

    test('refresh re-reads the host, so a stale status can be replaced',
        () async {
      var now = 3;
      host((_) async => now);
      final service = ThermalService(supported: true);
      addTearDown(service.dispose);
      await service.start();
      expect(service.isSevere, isTrue);

      // The OS listener is gone (the activity was destroyed); the phone cooled.
      now = 0;
      await service.refresh();

      expect(asked, ['thermalStatus', 'thermalStatus']);
      expect(service.status.value, ThermalStatus.none);
    });

    test('refresh keeps what it had when the host cannot answer, and never throws',
        () async {
      var fail = false;
      host((_) async => fail ? throw PlatformException(code: 'APP') : 3);
      final service = ThermalService(supported: true);
      addTearDown(service.dispose);
      await service.start();

      fail = true;
      await service.refresh();
      expect(service.status.value, ThermalStatus.severe);

      _messenger.setMockMethodCallHandler(AppPlatform.channel, null);
      await service.refresh(); // no plugin at all
      expect(service.status.value, ThermalStatus.severe);
    });

    test('refresh off Android asks nothing; a disposed service ignores it',
        () async {
      host((_) async => 5);
      final off = ThermalService(supported: false);
      addTearDown(off.dispose);
      await off.refresh();
      expect(asked, isEmpty);
      expect(off.status.value, ThermalStatus.none);

      final gone = ThermalService(supported: true);
      gone.dispose();
      await gone.refresh();
      expect(asked, isEmpty);
    });

    test('a disposed service ignores the host', () async {
      host((_) async => 0);
      final service = ThermalService(supported: true);
      await service.start();
      service.dispose();

      await _hostPushes(5); // must not throw into a disposed notifier

      expect(service.status.value, ThermalStatus.none);
    });
  });
}
