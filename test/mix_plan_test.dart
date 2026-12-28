import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';

/// THE MIX PLAN THIS FILE PINS.
///
/// Dart sends the native renderer one MixPlan per transition as JSON. The shape (keys,
/// envelope points, curves) and the validation rules are a contract with the C++ side
/// (packages/just_audio/android/src/main/cpp/mix_plan.cpp, tested by `mix_render --test T0`),
/// so every rule here has a twin there.

MixPlan _plan({
  MixType type = MixType.crossfade,
  MixEnvelope? outGain,
  MixEnvelope? inGain,
  MixEnvelope? outLowDb,
  MixEnvelope? inLowDb,
  MixEnvelope? inRate,
  double levelDb = 0,
  double limiterCeilingDb = -1.0,
  int takeoverMs = 193000,
  int cueMs = 1200,
  int? outEndMs = 199000,
}) =>
    MixPlan(
      id: 'a->b',
      type: type,
      outId: 'a',
      inId: 'b',
      inFile: '/music/b.m4a',
      takeoverMs: takeoverMs,
      outEndMs: outEndMs,
      cueMs: cueMs,
      levelDb: levelDb,
      limiterCeilingDb: limiterCeilingDb,
      handoffMs: 3000,
      outGain: outGain ??
          const MixEnvelope([MixPoint(0, 1), MixPoint(6000, 0)]),
      inGain: inGain ??
          const MixEnvelope([MixPoint(0, 0), MixPoint(6000, 1)]),
      outLowDb: outLowDb ?? MixEnvelope.empty,
      inLowDb: inLowDb ?? MixEnvelope.empty,
      inRate: inRate ?? MixEnvelope.empty,
    );

void main() {
  group('JSON', () {
    test('a plan survives encode -> decode', () {
      final plan = _plan(
        type: MixType.beat,
        outLowDb: const MixEnvelope([MixPoint(0, 0), MixPoint(3600, 0), MixPoint(4100, -18)]),
        inLowDb: const MixEnvelope([MixPoint(0, -18), MixPoint(3600, -18), MixPoint(4100, 0)]),
        inRate: const MixEnvelope([
          MixPoint(0, 0.9524),
          MixPoint(4800, 0.9524),
          MixPoint(8000, 1.0, MixCurve.exp),
        ]),
        levelDb: -2.5,
      );
      final decoded = MixPlan.decode(plan.encode());
      expect(decoded, isNotNull);
      expect(decoded, plan);
      expect(decoded!.inRate.points.last.curve, MixCurve.exp);
      expect(decoded.outEndMs, 199000);
      expect(decoded.inFile, '/music/b.m4a');
    });

    test('the keys are the contract with the C++ renderer', () {
      final json = _plan().toJson();
      expect(json.keys, containsAll(<String>[
        'v', 'id', 'type', 'outId', 'inId', 'inFile', 'takeoverMs', 'outEndMs',
        'cueMs', 'levelDb', 'limiterCeilingDb', 'handoffMs', 'env',
      ]));
      expect(json['type'], 'X');
      final env = json['env']! as Map<String, Object?>;
      expect(env.keys, unorderedEquals(<String>['outGain', 'inGain']),
          reason: 'empty envelopes are left out');
      expect((env['outGain']! as List).first, <Object>[0.0, 1.0, 'linear']);
    });

    test('an optional A clip end is null in the JSON', () {
      expect(_plan(outEndMs: null).toJson()['outEndMs'], isNull);
      expect(MixPlan.decode(_plan(outEndMs: null).encode())!.outEndMs, isNull);
    });

    test('a plan with 64-point envelopes stays under 4 KB (section 3.4)', () {
      final points = [for (var i = 0; i < 64; i++) MixPoint(i * 100.0, (i % 5) / 5.0 + 0.1)];
      final plan = _plan(
        outGain: MixEnvelope(points),
        inGain: MixEnvelope(points),
      );
      expect(plan.isValid, isTrue);
      expect(utf8.encode(plan.encode()).length, lessThan(4096));
    });

    test('text that is not a plan decodes to null, never throws', () {
      expect(MixPlan.decode('not json'), isNull);
      expect(MixPlan.decode('[]'), isNull);
      expect(MixPlan.decode('{"type":"Z","takeoverMs":0,"cueMs":0}'), isNull);
      expect(MixPlan.decode('{"type":"X","cueMs":0}'), isNull);
      expect(MixPlan.decode('{"type":"X","takeoverMs":0,"cueMs":0,"env":{"outGain":[[0]]}}'), isNull);
      expect(
          MixPlan.decode(
              '{"type":"X","takeoverMs":0,"cueMs":0,"env":{"outGain":[[0,1,"bounce"]]}}'),
          isNull);
    });
  });

  group('validate', () {
    test('a sane plan has no problems', () {
      expect(_plan().validate(), isEmpty);
    });

    test('times must strictly increase', () {
      final p = _plan(outGain: const MixEnvelope([MixPoint(0, 1), MixPoint(500, 1), MixPoint(400, 0)]));
      expect(p.validate().single, contains('strictly increasing'));
    });

    test('values stay in range', () {
      expect(_plan(inGain: const MixEnvelope([MixPoint(0, 5)])).validate(), isNotEmpty);
      expect(_plan(inRate: const MixEnvelope([MixPoint(0, 3)])).validate(), isNotEmpty);
      expect(_plan(outLowDb: const MixEnvelope([MixPoint(0, -40)])).validate(), isNotEmpty);
      expect(_plan(levelDb: 20).validate(), isNotEmpty);
      expect(_plan(limiterCeilingDb: 1).validate(), isNotEmpty);
      expect(_plan(takeoverMs: -1).validate(), isNotEmpty);
    });

    test('at most 64 points per envelope', () {
      final p = _plan(
          outGain: MixEnvelope([for (var i = 0; i < 65; i++) MixPoint(i * 10.0, 1)]));
      expect(p.validate().single, contains('65 points'));
    });

    test('an exp curve needs positive values at both ends', () {
      final p = _plan(
          outGain: const MixEnvelope([MixPoint(0, 1), MixPoint(500, 0, MixCurve.exp)]));
      expect(p.validate().single, contains('exp'));
    });

    test('a ramp under 5 ms is reported (the renderer would stretch it)', () {
      final p = _plan(outGain: const MixEnvelope([MixPoint(0, 1), MixPoint(2, 0)]));
      expect(p.validate().single, contains('under 5'));
      // Equal values may be close together: nothing ramps.
      expect(
          _plan(outGain: const MixEnvelope([MixPoint(0, 1), MixPoint(2, 1), MixPoint(500, 0)])).isValid,
          isTrue);
    });

    test('decode rejects an invalid plan', () {
      final bad = _plan(inGain: const MixEnvelope([MixPoint(0, 9)]));
      expect(MixPlan.decode(bad.encode()), isNull);
    });
  });

  group('envelopes', () {
    const env = MixEnvelope([
      MixPoint(100, 1.0),
      MixPoint(200, 0.5),
      MixPoint(300, 0.125, MixCurve.exp),
    ]);

    test('hold before the first point and after the last', () {
      expect(env.valueAt(0), 1.0);
      expect(env.valueAt(100), 1.0);
      expect(env.valueAt(1000), 0.125);
    });

    test('linear segments are straight lines', () {
      expect(env.valueAt(150), closeTo(0.75, 1e-12));
    });

    test('exp segments are geometric: constant ratio per unit time', () {
      expect(env.valueAt(250), closeTo(0.25, 1e-12)); // sqrt(0.5 * 0.125)
      expect(env.valueAt(225) / env.valueAt(200), closeTo(env.valueAt(275) / env.valueAt(250), 1e-12));
    });

    test('an empty envelope reports the caller default', () {
      expect(MixEnvelope.empty.valueAt(5, whenEmpty: 1), 1);
      expect(MixEnvelope.empty.endMs, 0);
    });

    test('mixMs is the last point of any envelope', () {
      final p = _plan(
        inRate: const MixEnvelope([MixPoint(0, 0.95), MixPoint(9534.6, 1.0)]),
      );
      expect(p.mixEndMs, 9534.6, reason: 'exact: the renderer makes round(mixEndMs * rate / 1000) frames');
      expect(p.mixMs, 9535);
      expect(_plan().mixMs, 6000);
      expect(
          const MixPlan(id: 'g', type: MixType.gapless, outId: 'a', inId: 'b', takeoverMs: 1, cueMs: 0).mixMs,
          0);
    });
  });

  test('v3 fields: round trip, count towards mixMs, and their rules', () {
    const env = MixEnvelope([MixPoint(0, 1), MixPoint(4000, 0.5)]);
    const db = MixEnvelope([MixPoint(0, 0), MixPoint(9000, -6)]);
    MixPlan make({MixEnvelope rate = env, double echoMs = 500}) => MixPlan(
          id: 'a->b', type: MixType.beat, outId: 'a', inId: 'b', takeoverMs: 1000, cueMs: 0,
          outMidDb: db, inMidDb: db, outHighDb: db, inHighDb: db,
          outRate: rate, outEcho: env, outWidth: env, echoMs: echoMs, echoFeedback: 0.5);
    final plan = make();
    expect(plan.validate(), isEmpty);
    expect(plan.mixMs, 9000);
    expect(MixPlan.decode(plan.encode()), plan);
    expect(make(echoMs: 0).isValid, isFalse, reason: 'an echo send needs a delay time');
    expect(make(rate: const MixEnvelope([MixPoint(0, 0.9)])).isValid, isFalse,
        reason: 'the outgoing song is already playing at 1.0');
  });
}
