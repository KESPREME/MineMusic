import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/loudness.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// AM3: THE KEY OF THE TWO SONGS SHAPES THE OVERLAP.
///
/// Two rules, nothing else in the planner moves:
///   * keys at least 4 steps apart on the Camelot wheel: a beat-matched overlap steps down one
///     length (Long -> Balanced -> Quick; AM5-B, it was a cap of 8 beats: a clash is heard for a
///     shorter time)
///   * Mix length Long (64 beats) only when the keys are 0 or 1 step apart, on top of the rule
///     that both songs are instrumental at the join
/// A key that was not measured, or is too weak to believe, takes no part: the planner then does
/// exactly what it did before keys existed.
///
/// Fixture songs are the standing ones of mix_planner_fixtures.dart (200 s, a mix-out cue at 170 s,
/// 120 BPM, 32 beats = 16 s at Balanced, 8 s at Quick, 32 s at Long).

const int _mixOut = 170000;

List<double> _levels(double body, int quietFromS, double quiet) =>
    [for (var s = 0; s < 200; s++) s < quietFromS ? body : quiet];

List<double> _introLevels(double body, int introS, double intro) =>
    [for (var s = 0; s < 200; s++) s < introS ? intro : body];

/// The overlap of the plan, ms.
int _overlap(MixPlan? p) => p!.outEndMs! - p.takeoverMs;

MixPlanRequest _pair(
  String outKey,
  String inKey, {
  MixLength length = MixLength.balanced,
  bool grid = true,
  bool quiet = false,
}) =>
    fixtureRequest(
      mixLength: length,
      // Without a grid the pair would be F's (a filter blend) if the outgoing end had music, so
      // there its tail is silent, or -35 dB (bare enough for Long, too quiet for F).
      outgoing: outgoingSong(
        bpm: grid ? 120 : 0,
        confidence: grid ? 0.9 : 0,
        mixOutMs: _mixOut,
        key: outKey,
        lufs: quiet || !grid ? -14 : null,
        levelsLufs: quiet
            ? _levels(-14, 170, grid ? -20 : -35)
            : (grid ? null : _levels(-14, 170, LoudnessProfile.silent)),
      ),
      incoming: incomingSong(
        bpm: grid ? 120 : 0,
        confidence: grid ? 0.9 : 0,
        key: inKey,
        lufs: quiet ? -14 : null,
        levelsLufs: quiet ? _introLevels(-14, 20, grid ? -20 : -35) : null,
      ),
    );

void main() {
  group('MixPlanner B: keys 4 or more steps apart step the length down one', () {
    test('no key, or the same key: 32 beats = 16 s as before', () {
      expect(_overlap(MixPlanner.plan(_pair('', ''))), 16000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '8A'))), 16000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '9A'))), 16000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '11A'))), 16000, reason: '3 steps still mix');
    });

    test('4 steps and further: Balanced steps down to Quick, 16 beats = 8 s at 120 BPM (not 8 beats)', () {
      expect(_overlap(MixPlanner.plan(_pair('8A', '12A'))), 8000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '2A'))), 8000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '2B'))), 8000);
      expect(_overlap(MixPlanner.plan(_pair('1A', '7A'))), 8000);
      final p = MixPlanner.plan(_pair('8A', '12A'))!;
      expect(p.type, MixType.beat, reason: 'a clash shortens the mix, it does not refuse it');
    });

    test('the step is the same wherever the clash lies, in either direction', () {
      expect(_overlap(MixPlanner.plan(_pair('12A', '8A'))), 8000);
      expect(_overlap(MixPlanner.plan(_pair('12B', '4B'))), 8000);
      expect(_overlap(MixPlanner.plan(_pair('3B', '9A'))), 8000, reason: '6 numbers apart and another letter');
    });

    test('a key that is only on one side, or too weak to believe, is no clash', () {
      expect(_overlap(MixPlanner.plan(_pair('8A', ''))), 16000);
      expect(_overlap(MixPlanner.plan(_pair('', '2A'))), 16000);
      final weak = fixtureRequest(
        outgoing: fixtureAnalysis('a',
            outroStartMs: 190000,
            contentEndMs: 197000,
            mixOutMs: _mixOut,
            bpm: 120,
            confidence: 0.9,
            key: '8A',
            keyConf: 0.9),
        incoming: fixtureAnalysis('b',
            audibleStartMs: 1200,
            bpm: 120,
            confidence: 0.9,
            firstBeatMs: 1000,
            key: '2A',
            keyConf: 0.3),
      );
      expect(_overlap(MixPlanner.plan(weak)), 16000);
    });

    test('Quick (the shortest length) is unchanged by a clash', () {
      final clash = _pair('8A', '2A', length: MixLength.quick);
      final plain = _pair('', '', length: MixLength.quick);
      expect(_overlap(MixPlanner.plan(clash)), _overlap(MixPlanner.plan(plain)));
    });
  });

  group('Long only when the keys are 0 or 1 step apart', () {
    test('B, both songs bare: Long (64 beats = 32 s) with the same key and with a neighbour', () {
      expect(_overlap(MixPlanner.plan(_pair('8A', '8A', length: MixLength.long, quiet: true))), 32000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '9A', length: MixLength.long, quiet: true))), 32000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '8B', length: MixLength.long, quiet: true))), 32000);
    });

    test('B, both songs bare: 2 or 3 steps is Balanced, 4 and more is Balanced too (one step down from Long)', () {
      expect(_overlap(MixPlanner.plan(_pair('8A', '10A', length: MixLength.long, quiet: true))), 16000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '9B', length: MixLength.long, quiet: true))), 16000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '11A', length: MixLength.long, quiet: true))), 16000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '12A', length: MixLength.long, quiet: true))), 16000);
    });

    test('no key known: Long as before (the keys take no part)', () {
      expect(_overlap(MixPlanner.plan(_pair('', '', length: MixLength.long, quiet: true))), 32000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '', length: MixLength.long, quiet: true))), 32000);
    });

    test('X (no grid): 30 s only for near keys, else Balanced 18 s; the clash step is B\'s alone', () {
      expect(_overlap(MixPlanner.plan(_pair('8A', '9A', length: MixLength.long, grid: false, quiet: true))), 30000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '10A', length: MixLength.long, grid: false, quiet: true))), 18000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '2A', length: MixLength.long, grid: false, quiet: true))), 18000);
      expect(_overlap(MixPlanner.plan(_pair('', '', length: MixLength.long, grid: false, quiet: true))), 30000);
    });

    test('Balanced and Quick on X never depend on the key', () {
      expect(_overlap(MixPlanner.plan(_pair('8A', '2A', length: MixLength.balanced, grid: false))), 18000);
      expect(_overlap(MixPlanner.plan(_pair('8A', '2A', length: MixLength.quick, grid: false))), 8000);
    });
  });

  group('the legacy planner follows the same two rules', () {
    int fade(MixPlanRequest r) => TransitionPlanner.plan(r.request).fadeMs;

    test('beat-matched: 4 steps steps 32 beats (16 s) down to 16 beats (8 s)', () {
      expect(fade(_pair('8A', '8A')), 16000);
      expect(fade(_pair('', '')), 16000);
      expect(fade(_pair('8A', '12A')), 8000);
      expect(TransitionPlanner.plan(_pair('8A', '12A').request).kind, PlanKind.beatmatched);
    });

    test('Long needs near keys', () {
      expect(fade(_pair('8A', '9A', length: MixLength.long, quiet: true)), 32000);
      expect(fade(_pair('8A', '10A', length: MixLength.long, quiet: true)), 16000);
    });
  });

  test('the key distance the planner uses is the Camelot wheel distance of the two songs', () {
    final a = outgoingSong(key: '8A');
    final b = incomingSong(key: '12B');
    expect(TransitionPlanner.keyDistance(a, b), 5);
    expect(TransitionPlanner.keyDistance(a, incomingSong()), isNull, reason: 'one key unknown');
    expect(TransitionPlanner.keyDistance(outgoingSong(), incomingSong()), isNull);
  });
}
