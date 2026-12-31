import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:music_streaming_app/services/transition/native_mixer.dart';

/// The Dart side of the AutoMix native mixer (MixerChannel.java). It must never
/// be able to hurt playback: off Android it does nothing, and every platform
/// error reads as "not available", not as an exception.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('mine_music/mixer');
  final calls = <MethodCall>[];

  void mockReply(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
      calls.add(call);
      return handler(call);
    });
  }

  setUp(calls.clear);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  NativeMixer mixer({bool android = true}) =>
      NativeMixer(isAndroid: () => android);

  group('ping', () {
    test('reads what the native side reports', () async {
      mockReply((_) async => {
            'apiVersion': 1,
            'nativeLoaded': true,
            'nativeVersion': 'minemix 0.1.0 api 1',
            'autoMixMode': true,
            'dump': false,
            'sessions': [7, 12],
          });

      final info = await mixer().ping();

      expect(calls.single.method, 'ping');
      expect(info, isNotNull);
      expect(info!.apiVersion, 1);
      expect(info.nativeLoaded, isTrue);
      expect(info.nativeVersion, 'minemix 0.1.0 api 1');
      expect(info.autoMixMode, isTrue);
      expect(info.dump, isFalse);
      expect(info.sessions, [7, 12]);
    });

    test('a build without the library reports it, with no version', () async {
      mockReply((_) async => {
            'apiVersion': 1,
            'nativeLoaded': false,
            'nativeVersion': null,
            'autoMixMode': false,
            'dump': false,
            'sessions': <int>[],
          });

      final info = await mixer().ping();

      expect(info!.nativeLoaded, isFalse);
      expect(info.nativeVersion, isNull);
      expect(info.sessions, isEmpty);
    });

    test('is null when the platform throws', () async {
      mockReply((_) async => throw PlatformException(code: 'MIXER'));
      expect(await mixer().ping(), isNull);
    });

    test('is null when the host has no such channel', () async {
      // No handler registered at all: MissingPluginException.
      expect(await mixer().ping(), isNull);
    });

    test('is null for an answer that is not a map', () async {
      mockReply((_) async => 'nope');
      expect(await mixer().ping(), isNull);
    });
  });

  group('switches', () {
    test('setAutoMixMode sends the flag and reports success', () async {
      mockReply((_) async => null);

      expect(await mixer().setAutoMixMode(true), isTrue);
      expect(await mixer().setAutoMixMode(false), isTrue);

      expect(calls.map((c) => c.method), ['setAutoMixMode', 'setAutoMixMode']);
      expect(calls[0].arguments, {'enabled': true});
      expect(calls[1].arguments, {'enabled': false});
    });

    test('setDump sends the flag', () async {
      mockReply((_) async => null);

      expect(await mixer().setDump(true), isTrue);

      expect(calls.single.method, 'setDump');
      expect(calls.single.arguments, {'enabled': true});
    });

    test('a failing host reads as false, never as an error', () async {
      mockReply((_) async => throw PlatformException(code: 'MIXER'));

      expect(await mixer().setAutoMixMode(true), isFalse);
      expect(await mixer().setDump(true), isFalse);
    });
  });

  group('selfTest', () {
    test('returns the native report', () async {
      mockReply((_) async => 'ok stretch 48000 -> 45714 frames');

      final report = await mixer().selfTest();

      expect(calls.single.method, 'selfTest');
      expect(report, startsWith('ok'));
      expect(NativeMixer.selfTestPassed(report), isTrue);
    });

    test('a failure report is not a pass', () {
      expect(NativeMixer.selfTestPassed('fail: output peak 1.2 above 1.0'),
          isFalse);
      expect(NativeMixer.selfTestPassed('unavailable'), isFalse);
      expect(NativeMixer.selfTestPassed(null), isFalse);
    });

    test('is null when the platform throws', () async {
      mockReply((_) async => throw PlatformException(code: 'MIXER'));
      expect(await mixer().selfTest(), isNull);
    });
  });

  group('off Android', () {
    test('nothing reaches the channel and everything reads as unavailable',
        () async {
      mockReply((_) async => {'apiVersion': 1});
      final m = mixer(android: false);

      expect(await m.ping(), isNull);
      expect(await m.setAutoMixMode(true), isFalse);
      expect(await m.setDump(true), isFalse);
      expect(await m.selfTest(), isNull);

      expect(calls, isEmpty);
    });
  });

  group('the AUTOMIX_* defines at startup', () {
    test('AutoMix mode alone: the dump stays off', () async {
      mockReply((_) async => null);
      await applyAutomixDefines(mixer(), nativeMix: true, dump: false);
      expect(calls.map((c) => c.method), <String>['setAutoMixMode']);
    });

    test('AUTOMIX_DUMP switches the dump on, with or without the native mixer', () async {
      mockReply((_) async => null);
      await applyAutomixDefines(mixer(), nativeMix: true, dump: true);
      expect(calls.map((c) => c.method), <String>['setAutoMixMode', 'setDump']);
      expect((calls.last.arguments as Map)['enabled'], isTrue);

      calls.clear();
      await applyAutomixDefines(mixer(), nativeMix: false, dump: true);
      expect(calls.map((c) => c.method), <String>['setDump']);
    });

    test('with neither define nothing is sent (the defaults are off)', () async {
      mockReply((_) async => null);
      await applyAutomixDefines(mixer(), nativeMix: false, dump: false);
      expect(calls, isEmpty);
    });
  });
}
