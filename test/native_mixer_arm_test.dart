import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_mixer.dart';

/// arm / abort / events of the native mixer channel (MixerChannel.java), P1c. Like the rest of
/// the wrapper they must never be able to hurt playback: a refusal is a null, not an exception.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('mine_music/mixer');
  final calls = <MethodCall>[];

  void mockReply(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
      calls.add(call);
      return handler(call);
    });
  }

  setUp(calls.clear);
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  NativeMixer mixer({bool android = true}) => NativeMixer(isAndroid: () => android);

  const plan = MixPlan(
    id: 'a->b',
    type: MixType.crossfade,
    outId: 'a',
    inId: 'b',
    inFile: '/music/b.m4a',
    takeoverMs: 93750,
    cueMs: 1200,
    handoffMs: 3000,
    outGain: MixEnvelope([MixPoint(0, 1), MixPoint(6000, 0)]),
    inGain: MixEnvelope([MixPoint(0, 0), MixPoint(6000, 1)]),
  );

  group('arm', () {
    test('sends the plan and what the native side needs to find the sink, and reads the answer', () async {
      mockReply((_) async => {
            'resumeMs': 7200.5,
            'mixMs': 6000,
            'handoffMs': 3000,
            'latencyFrames': 87,
            'mixFrames': 288000,
            'sampleRate': 48000,
            'decodeMs': 410,
          });

      final result = await mixer().arm(plan, sessionId: 33, inFile: '/music/b.m4a');

      expect(calls.single.method, 'arm');
      final args = (calls.single.arguments as Map).cast<String, Object?>();
      expect(args['sessionId'], 33);
      expect(args['id'], 'a->b');
      expect(args['type'], 'X');
      expect(args['inFile'], '/music/b.m4a');
      expect(args['takeoverMs'], 93750);
      expect(args['cueMs'], 1200);
      expect(args['handoffMs'], 3000);
      expect(args['budgetMs'], NativeMixer.armBudgetMs,
          reason: 'the native default (1.5 s) refused pairs that had 20 s to spare');
      expect(args['regionMs'], 6500, reason: 'the 6 s the mix consumes plus the 0.5 s for the splice');
      expect(MixPlan.decode(args['plan']! as String), plan, reason: 'the native side reads the very plan the planner made');

      expect(result, isNotNull);
      expect(result!.resumeMs, 7200.5);
      expect(result.mixMs, 6000);
      expect(result.handoffMs, 3000);
      expect(result.latencyFrames, 87);
      expect(result.sampleRate, 48000);
    });

    test('a resumed clip does not shift the takeover: the sink counts the file\'s clock, which is the song\'s', () async {
      mockReply((_) async => {'resumeMs': 1.0, 'mixMs': 6000, 'handoffMs': 3000});
      await mixer().arm(plan, sessionId: 1, inFile: '/x');
      final args = (calls.single.arguments as Map).cast<String, Object?>();
      expect(args['takeoverMs'], 93750,
          reason: 'ExoPlayer stamps a clipped item with the file\'s time: subtracting the clip start '
              'put the second mix of a row 16 s in the past (device run 2, T2: late)');
      expect(MixPlan.decode(args['plan']! as String)!.takeoverMs, 93750, reason: 'the plan stays in song time');
    });

    test('a refusal is a null with the native reason, never an exception', () async {
      final m = mixer();
      mockReply((_) async => throw PlatformException(code: 'no-sink', message: 'no sink in PASS'));
      expect(await m.arm(plan, sessionId: 1, inFile: '/x'), isNull);
      expect(m.lastArmFailure, 'no-sink');

      mockReply((_) async => throw PlatformException(code: 'timeout', message: 'region decode took too long'));
      expect(await m.arm(plan, sessionId: 1, inFile: '/x'), isNull);
      expect(m.lastArmFailure, 'timeout');
    });

    test('a reply that is not a result is a refusal', () async {
      final m = mixer();
      mockReply((_) async => 'ok');
      expect(await m.arm(plan, sessionId: 1, inFile: '/x'), isNull);
      expect(m.lastArmFailure, 'reply');
    });

    test('off Android it does nothing and says so', () async {
      final m = mixer(android: false);
      mockReply((_) async => fail('must not reach the platform'));
      expect(await m.arm(plan, sessionId: 1, inFile: '/x'), isNull);
      expect(m.lastArmFailure, 'unavailable');
      await m.abort(sessionId: 1);
      expect(calls, isEmpty);
    });
  });

  group('abort', () {
    test('tells the native side which session and why', () async {
      mockReply((_) async => null);
      await mixer().abort(sessionId: 33, reason: 'bail');
      expect(calls.single.method, 'abort');
      expect((calls.single.arguments as Map)['sessionId'], 33);
      expect((calls.single.arguments as Map)['reason'], 'bail');
    });

    test('never throws', () async {
      mockReply((_) async => throw PlatformException(code: 'MIXER'));
      await mixer().abort(sessionId: 1);
    });
  });

  group('events', () {
    Future<void> deliver(Map<String, Object?> event) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('event', event)),
        (_) {},
      );
    }

    test('the sink\'s events reach the stream, with the numbers it logged', () async {
      final m = mixer();
      final seen = <NativeMixEvent>[];
      final sub = m.events.listen(seen.add);
      addTearDown(sub.cancel);

      await deliver({'type': 'started', 'sessionId': 33, 'id': 'a->b', 'info': <String, Object?>{'takeoverFrame': 4500000}});
      await deliver({'type': 'handoff', 'sessionId': 33, 'id': 'a->b'});
      await deliver({
        'type': 'done',
        'sessionId': 33,
        'id': 'a->b',
        'info': <String, Object?>{'lagFrames': -576, 'limiterDb': -1.5, 'underruns': 0},
      });
      await deliver({'type': 'aborted', 'sessionId': 33, 'id': 'a->c', 'reason': 'flush'});
      await deliver({'type': 'nonsense', 'id': 'x'});

      expect(seen.map((e) => e.type), [
        NativeMixEventType.started,
        NativeMixEventType.handoff,
        NativeMixEventType.done,
        NativeMixEventType.aborted,
      ], reason: 'an unknown event is dropped');
      expect(seen[0].info['takeoverFrame'], 4500000);
      expect(seen[2].info['lagFrames'], -576);
      expect(seen[3].reason, 'flush');
      expect(seen[3].id, 'a->c');
    });
  });
}
