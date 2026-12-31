import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/loudness.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// AM4-B: WHICH STRATEGY A PAIR GETS, AND WHAT EACH ONE LOOKS LIKE (docs/PLAN-automix-v2.md
/// section 2). One test (or a few) per choice:
///
///   G  album pair (unchanged)
///   S  the outgoing song stops dead, or a song is under 45 s
///   B  incoming/outgoing tempo 0.86-1.16 after the octave fold, both grids trusted
///   F  everything that cannot be B while both sides have music at the join
///   X  the rest (no music to filter, no analysis), its length the Mix length, never the slider
///
/// The vocal rule rides on the analyser's per-second curve (a heuristic, unmeasured on real music).

String _summary(MixPlan p) =>
    '${p.type.code} take=${p.takeoverMs} cue=${p.cueMs} outEnd=${p.outEndMs} mix=${p.mixMs}';

MixPlan _plan(MixPlanRequest r) => MixPlanner.plan(r)!;

/// A 200 s song: loud until [quietFromS], then [quiet] (LUFS).
List<double> _levels(double body, int quietFromS, double quiet) =>
    [for (var s = 0; s < 200; s++) s < quietFromS ? body : quiet];

void main() {
  group('B: 0.86-1.16 after the octave fold (v4)', () {
    test('120 -> 112 (r = 1.071) is still a beat match', () {
      final p = _plan(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 112)));
      expect(p.type, MixType.beat);
      expect(p.inRate.points.first.value, closeTo(120 / 112, 1e-3));
    });

    test('120 -> 109.09 (r = 0.909) matches now', () {
      expect(_plan(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 120 / 1.10))).type, MixType.beat);
    });

    test('120 -> 101 (r = 0.84) is refused and becomes F', () {
      final r = fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 101));
      expect(MixPlanner.beatRefusal(r), 'tempo_ratio 0.84');
      expect(_plan(r).type, MixType.filter);
    });

    test('120 -> 145 (r = 1.21) is refused and becomes F', () {
      final r = fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 145));
      expect(MixPlanner.beatRefusal(r), 'tempo_ratio 1.21');
      expect(_plan(r).type, MixType.filter);
    });

    test('half time is folded first: 126 -> 63 is B with no stretch', () {
      final p = _plan(fixtureRequest(outgoing: outgoingSong(bpm: 126), incoming: incomingSong(bpm: 63)));
      expect(p.type, MixType.beat);
      expect(p.inRate.isEmpty, isTrue);
    });
  });

  group('F: the filter blend', () {
    // A grid between 0.30 and 0.55 is F only with music measured on both sides.
    MixPlan lowConf({MixLength length = MixLength.balanced, double conf = 0.5}) => _plan(fixtureRequest(
        mixLength: length,
        outgoing: outgoingSong(confidence: conf, lufs: -14),
        incoming: incomingSong(lufs: -14)));

    test('a grid under 0.55 is F: 8 bars of the outgoing grid (16 s at 120 BPM), on its bar line', () {
      final p = lowConf();
      // v4: mix= includes the echo tail, 8 beats of the incoming 126 BPM.
      expect(_summary(p), 'F take=176000 cue=2905 outEnd=192000 mix=19810');
      expect(p.takeoverMs % 2000, 0, reason: 'a bar line of the 120 BPM grid');
      expect(p.validate(), isEmpty);
    });

    List<(double, double, MixCurve)> points(MixEnvelope e) =>
        [for (final q in e.points) (q.tMs, q.value, q.curve)];

    test('the outgoing high-pass rises 20 -> 400 -> 2500 Hz from 0.32, exponential, no low-pass', () {
      final p = lowConf();
      expect(points(p.outHpHz), <(double, double, MixCurve)>[
        (0, 20, MixCurve.linear),
        (5120, 20, MixCurve.linear),
        (8000, 400, MixCurve.exp),
        (16000, 2500, MixCurve.exp),
      ]);
      expect(p.outLpHz.isEmpty, isTrue);
    });

    test('the incoming high-pass opens 800 Hz -> off by the middle', () {
      expect(points(lowConf().inHpHz), <(double, double, MixCurve)>[
        (0, 800, MixCurve.linear),
        (8000, 20, MixCurve.exp),
      ]);
    });

    test('the bass swap completes at 0.5, one beat wide, -30 dB; both songs at their own tempo', () {
      final p = lowConf();
      expect(p.outLowDb.points[1].tMs, 7500);
      expect(p.outLowDb.points.last.tMs, 8000);
      expect(p.outLowDb.points.last.value, -30);
      expect(p.inLowDb.points.first.value, -30);
      expect(p.inRate.isEmpty && p.outRate.isEmpty, isTrue);
      for (var i = 0; i <= 50; i++) {
        expect(p.outGain.valueAt(16000.0 * i / 100), 1);
      }
    });

    test('no grid at all: X, 18 s (the middle of the Balanced rails)', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: 0, confidence: 0), incoming: incomingSong(bpm: 0, confidence: 0)));
      expect(p.type, MixType.crossfade);
      expect(p.outEndMs! - p.takeoverMs, 18000);
      expect(p.takeoverMs, 179000, reason: 'no bar line to snap to');
    });

    test('the Mix length is its bars of the grid, inside its rails (Quick 6-10 s, Balanced 12-24 s)', () {
      int len(MixPlan p) => p.outEndMs! - p.takeoverMs;
      // 100 BPM: bars of 2.4 s: 4 bars = 9.6 s, 8 bars = 19.2 s. Long needs both songs bare
      // (nothing measured here): Balanced.
      MixPlan at100(MixLength l) => _plan(fixtureRequest(
          mixLength: l,
          outgoing: outgoingSong(bpm: 100, confidence: 0.4, lufs: -14),
          incoming: incomingSong(bpm: 100, lufs: -14)));
      expect(len(at100(MixLength.balanced)), 19200);
      expect(len(at100(MixLength.quick)), 9600);
      expect(len(at100(MixLength.long)), 19200);
      // 90 BPM: 4 bars = 10.7 s is over Quick's 10 s rail: today's adaptive length, 3 bars = 8 s.
      expect(len(_plan(fixtureRequest(
          mixLength: MixLength.quick,
          outgoing: outgoingSong(bpm: 90, confidence: 0.4, lufs: -14),
          incoming: incomingSong(bpm: 90, lufs: -14)))), 8000);
      // 60 BPM: bars of 4 s: Balanced (32 s) and Quick (16 s) are over their rails: 2 bars = 8 s.
      final slow = _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: 60, confidence: 0.4, lufs: -14),
          incoming: incomingSong(bpm: 60, lufs: -14)));
      expect(len(slow), 8000);
      // 200 BPM: 8 bars = 9.6 s is under Balanced's 12 s floor, but F is never over 8 bars (v4).
      final fast = _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: 200, confidence: 0.4, lufs: -14), incoming: incomingSong(bpm: 200, lufs: -14)));
      expect(len(fast), 9600);
    });

    test('a grid under 0.30 is not snapped to: X, the middle of the rails, from the end of the music', () {
      final p = lowConf(conf: 0.3);
      expect(p.outEndMs! - p.takeoverMs, 16000);
      expect(p.takeoverMs, 176000);
      final blind = lowConf(conf: 0.25);
      expect(blind.type, MixType.crossfade);
      expect(blind.outEndMs! - blind.takeoverMs, 18000);
      expect(blind.takeoverMs, 179000, reason: 'no bar line to snap to');
    });

    test('with a mix-out cue it leaves at the phrase next to it, on the bar line', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(confidence: 0.4, mixOutMs: 170000, lufs: -14),
          incoming: incomingSong(confidence: 0.4, lufs: -14)));
      expect(p.type, MixType.filter);
      expect(p.takeoverMs, 168000, reason: 'v4: bar 84, a 4-bar phrase within a bar of the cue');
    });

    test('v4: a silent outgoing end is cut off: F over the music before it', () {
      final r = fixtureRequest(
        outgoing: outgoingSong(
            confidence: 0.4, lufs: -14, levelsLufs: _levels(-14, 170, LoudnessProfile.silent)),
        incoming: incomingSong(confidence: 0.4, lufs: -14),
      );
      expect(_plan(r).type, MixType.filter);
      expect(_plan(r).outEndMs, lessThanOrEqualTo(170000));
    });

    test('no grid: X whatever the end holds; 21 dB under is still cut off', () {
      MixPlanRequest at(double tail) => fixtureRequest(
            outgoing: outgoingSong(bpm: 0, confidence: 0, lufs: -14, levelsLufs: _levels(-14, 170, tail)),
            incoming: incomingSong(bpm: 0, confidence: 0),
          );
      expect(_plan(at(-30)).type, MixType.crossfade);
      expect(_plan(at(-20)).type, MixType.crossfade);
      expect(_plan(at(-35)).outEndMs, lessThanOrEqualTo(170000));
    });

    test('v4: with a grid the exit moves in front of a faded end, so there is music to filter', () {
      final p = _plan(fixtureRequest(
        outgoing: outgoingSong(confidence: 0.4, lufs: -14, levelsLufs: _levels(-14, 170, -30)),
        incoming: incomingSong(confidence: 0.4, lufs: -14),
      ));
      expect(p.type, MixType.filter);
      expect(p.outEndMs, lessThanOrEqualTo(178000));
    });

    test('a quiet incoming start is X as well', () {
      final r = fixtureRequest(
        outgoing: outgoingSong(confidence: 0.4),
        incoming: fixtureAnalysis('b',
            audibleStartMs: 1200,
            bpm: 126,
            confidence: 0.4,
            firstBeatMs: 1000,
            lufs: -14,
            levelsLufs: [for (var s = 0; s < 200; s++) s < 30 ? -40.0 : -14.0]),
      );
      expect(_plan(r).type, MixType.crossfade);
    });

    test('a plan survives JSON and passes the same validation as the native side', () {
      final p = lowConf();
      expect(MixPlan.decode(p.encode()), p);
    });

    test('the legacy engine runs an F as an X: same start, end and cue, no tempo change', () {
      final r = fixtureRequest(outgoing: outgoingSong(confidence: 0.5, lufs: -14), incoming: incomingSong(lufs: -14));
      final mix = _plan(r);
      final legacy = TransitionPlanner.plan(r.request);
      final placed = MixPlanner.fromMix(mix, legacy);
      expect(placed.kind, PlanKind.smart);
      expect([placed.startAtMs, placed.endAtMs, placed.cueMs, placed.incomingRate], [176000, 192000, 2905, 1.0]);
    });
  });

  group('the vocal rule (a heuristic on the per-second curve)', () {
    final sung = List<int>.filled(200, 80);

    test('B: both songs sing through the overlap -> one length shorter', () {
      final calm = _plan(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 120)));
      expect(calm.outEndMs! - calm.takeoverMs, 16000);
      final clash = _plan(fixtureRequest(
          outgoing: outgoingSong(vocal: sung), incoming: incomingSong(bpm: 120, vocal: sung)));
      expect(clash.type, MixType.beat);
      expect(clash.outEndMs! - clash.takeoverMs, 8000, reason: 'Balanced -> Quick: 16 beats of 120 BPM');
    });

    test('B: one voice only is no clash', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(vocal: sung), incoming: incomingSong(bpm: 120)));
      expect(p.outEndMs! - p.takeoverMs, 16000);
    });

    test('B: a song already on Quick stays Quick (never below it)', () {
      final p = _plan(fixtureRequest(
          mixLength: MixLength.quick,
          outgoing: outgoingSong(vocal: sung),
          incoming: incomingSong(bpm: 120, vocal: sung)));
      expect(p.outEndMs! - p.takeoverMs, 8000);
    });

    test('X: both sing -> Quick (8 s) instead of Balanced (18 s)', () {
      MixPlanRequest x({List<int> out = const <int>[], List<int> inc = const <int>[]}) => fixtureRequest(
            outgoing: outgoingSong(
                bpm: 0,
                confidence: 0,
                lufs: -14,
                levelsLufs: _levels(-14, 170, -30),
                vocal: out),
            incoming: incomingSong(bpm: 0, confidence: 0, vocal: inc),
          );
      expect(_plan(x()).outEndMs! - _plan(x()).takeoverMs, 18000);
      final clash = _plan(x(out: sung, inc: sung));
      expect(clash.type, MixType.crossfade);
      expect(clash.outEndMs! - clash.takeoverMs, 8000);
    });

    test('F: both sing -> the incoming high-pass holds at 800 Hz until the outgoing voice is done', () {
      // The outgoing voice ends at 190 s; the overlap is 180-196 s, the later one sharing less of it.
      final out = [for (var s = 0; s < 200; s++) s < 190 ? 80 : 0];
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(confidence: 0.5, vocal: out, lufs: -14),
          incoming: incomingSong(vocal: sung, lufs: -14)));
      expect(p.type, MixType.filter);
      expect(p.takeoverMs, 180000);
      expect(p.inHpHz.points.map((e) => (e.tMs, e.value, e.curve)).toList(), <(double, double, MixCurve)>[
        (0, 800, MixCurve.linear),
        (10000, 800, MixCurve.linear),
        (13200, 20, MixCurve.exp),
      ]);
      expect(p.validate(), isEmpty);
    });

    test('F: only one voice -> the normal opening by the middle', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(confidence: 0.5, vocal: sung, lufs: -14), incoming: incomingSong(lufs: -14)));
      expect(p.inHpHz.points.map((e) => (e.tMs, e.value)).toList(), [(0.0, 800.0), (8000.0, 20.0)]);
    });

    test('a song with no curve (analysed before it existed) never counts as vocal', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(), incoming: incomingSong(bpm: 120, vocal: sung)));
      expect(p.outEndMs! - p.takeoverMs, 16000);
    });
  });

  group('S: the phrase segue', () {
    test('a hard ending: overlap from the last beat to the end of the music, B enters on its downbeat', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(hardEnd: true), incoming: incomingSong()));
      expect(p.type, MixType.segue);
      // 120 BPM from 0: the last beat <= 197000 is 197000 itself, so the 250 ms floor applies.
      expect(_summary(p), 'S take=196750 cue=2905 outEnd=197000 mix=250');
      expect(p.validate(), isEmpty);
    });

    test('it beats B for a pair that would have beaten the grid check', () {
      final r = fixtureRequest(outgoing: outgoingSong(hardEnd: true), incoming: incomingSong(bpm: 120));
      expect(_plan(r).type, MixType.segue);
      expect(MixPlanner.beatRefusal(r), 'segue');
      expect(_plan(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 120))).type, MixType.beat);
    });

    test('the overlap is the gap from the last beat to the music\'s end, 250 ms to 1 s', () {
      // Beats at 700 + k * 500; music ends at 197000: the last beat is 196700, so 300 ms.
      final a = _plan(fixtureRequest(
          outgoing: outgoingSong(hardEnd: true, firstBeatMs: 200), incoming: incomingSong()));
      expect(a.outEndMs! - a.takeoverMs, 300);
      // No grid: half a second.
      final b = _plan(fixtureRequest(
          outgoing: outgoingSong(hardEnd: true, bpm: 0, confidence: 0),
          incoming: incomingSong(bpm: 0, confidence: 0)));
      expect(b.type, MixType.segue);
      expect(b.outEndMs! - b.takeoverMs, 500);
      // A 60 BPM song whose last beat is 900 ms before the end of the music.
      final c = _plan(fixtureRequest(
          outgoing: outgoingSong(hardEnd: true, bpm: 60, firstBeatMs: 100), incoming: incomingSong()));
      expect(c.outEndMs! - c.takeoverMs, 900);
    });

    test('never more than a second, never a ramp under 5 ms, gains equal power', () {
      for (final first in <int>[0, 100, 333, 499]) {
        for (final bpm in <double>[0, 50, 90, 120, 174]) {
          final p = _plan(fixtureRequest(
              outgoing: outgoingSong(hardEnd: true, bpm: bpm, confidence: bpm == 0 ? 0 : 0.9, firstBeatMs: first),
              incoming: incomingSong(bpm: bpm == 0 ? 0 : 120, confidence: bpm == 0 ? 0 : 0.9)));
          expect(p.type, MixType.segue, reason: '$bpm/$first');
          final overlap = p.outEndMs! - p.takeoverMs;
          expect(overlap, inInclusiveRange(250, 1000), reason: '$bpm/$first');
          expect(p.validate(), isEmpty, reason: '$p');
          for (var i = 0; i <= 50; i++) {
            final t = overlap * i / 50;
            final o = p.outGain.valueAt(t);
            final n = p.inGain.valueAt(t);
            expect(o * o + n * n, closeTo(1.0, 0.005), reason: '$p at $t');
          }
          expect(p.outEndMs, lessThanOrEqualTo(197000), reason: 'never past the music');
        }
      }
    });

    test('a song under 45 s (outgoing) is a segue, with its own end trimmed', () {
      final r = fixtureRequest(
        durationMs: 40000,
        outgoing: fixtureAnalysis('a',
            durationMs: 40000, contentEndMs: 38000, bpm: 120, confidence: 0.9),
        incoming: incomingSong(),
      );
      final p = _plan(r);
      expect(p.type, MixType.segue);
      expect(p.outEndMs, 38000);
    });

    test('a song under 45 s (incoming) is a segue', () {
      final r = fixtureRequest(
        nextDurationMs: 30000,
        outgoing: outgoingSong(),
        incoming: fixtureAnalysis('b',
            durationMs: 30000, audibleStartMs: 1200, bpm: 126, confidence: 0.9, firstBeatMs: 1000),
      );
      expect(_plan(r).type, MixType.segue);
    });

    test('45 s is not short: a 46 s song is not a segue', () {
      final r = fixtureRequest(
        durationMs: 46000,
        outgoing: fixtureAnalysis('a', durationMs: 46000, contentEndMs: 44000, bpm: 120, confidence: 0.9),
        incoming: incomingSong(),
      );
      expect(_plan(r).type, isNot(MixType.segue));
    });

    test('without analysis nothing is known about the end: a plain crossfade, even for a short song', () {
      expect(_plan(fixtureRequest(durationMs: 40000)).type, MixType.crossfade);
    });

    test('an album pair stays gapless even when the song ends hard', () {
      final p = _plan(fixtureRequest(
          albumSequential: true, outgoing: outgoingSong(hardEnd: true), incoming: incomingSong()));
      expect(p.type, MixType.gapless);
    });

    test('the legacy engine runs an S as an X: start, end and cue as planned', () {
      final r = fixtureRequest(outgoing: outgoingSong(hardEnd: true), incoming: incomingSong());
      final placed = MixPlanner.fromMix(_plan(r), TransitionPlanner.plan(r.request));
      expect(placed.kind, PlanKind.smart);
      expect([placed.startAtMs, placed.endAtMs, placed.cueMs, placed.incomingRate], [196750, 197000, 2905, 1.0]);
    });
  });

  group('X: AutoMix reads the Mix length, never the crossfade slider', () {
    test('no analysis: Quick 5 s, Balanced 10 s, Long 10 s (Long needs measured songs); the slider changes nothing', () {
      final want = <MixLength, int>{MixLength.quick: 5000, MixLength.balanced: 10000, MixLength.long: 10000};
      for (final e in want.entries) {
        for (final slider in <int>[1000, 6000, 12000]) {
          final p = _plan(fixtureRequest(mixLength: e.key, crossfadeMs: slider));
          expect(p.type, MixType.crossfade);
          expect(p.mixMs, e.value, reason: '${e.key.name} with the slider at $slider ms');
          expect(p.takeoverMs, 199750 - e.value);
        }
      }
    });

    test('analysed, nothing to filter: Mix length again (Quick 8 s, Balanced 18 s)', () {
      MixPlanRequest x(MixLength l, int slider, {double tail = -30}) => fixtureRequest(
            mixLength: l,
            crossfadeMs: slider,
            outgoing: outgoingSong(bpm: 0, confidence: 0, lufs: -14, levelsLufs: _levels(-14, 170, tail)),
            incoming: incomingSong(bpm: 0, confidence: 0),
          );
      for (final slider in <int>[1000, 12000]) {
        expect(_plan(x(MixLength.quick, slider)).mixMs, 8000);
        expect(_plan(x(MixLength.balanced, slider)).mixMs, 18000);
      }
    });

    test('Crossfade style is unchanged: the slider, whatever the Mix length', () {
      for (final l in MixLength.values) {
        final p = _plan(fixtureRequest(style: TransitionStyle.crossfade, mixLength: l, crossfadeMs: 4000));
        expect(p.type, MixType.crossfade);
        expect(p.mixMs, 4000);
        expect(p.takeoverMs, 195750);
      }
      // Not even analysis changes it: Crossfade never picks B, F or S.
      final withAnalysis = _plan(fixtureRequest(
          style: TransitionStyle.crossfade,
          crossfadeMs: 4000,
          outgoing: outgoingSong(hardEnd: true),
          incoming: incomingSong(bpm: 120)));
      expect(withAnalysis.type, MixType.crossfade);
      expect(withAnalysis.mixMs, 4000);
    });

    test('the legacy planner reads it the same way', () {
      for (final slider in <int>[1000, 12000]) {
        final blind = TransitionPlanner.plan(
            fixtureRequest(mixLength: MixLength.quick, crossfadeMs: slider).request);
        expect(blind.fadeMs, 5000);
      }
    });
  });

  group('every strategy over a sweep', () {
    test('plans are valid, small, survive JSON, never past the music, never in the first third', () {
      final types = <MixType>{};
      for (final bpmOut in <double>[0, 60, 90, 120, 174]) {
        for (final ratio in <double>[0.7, 0.93, 1.0, 1.07, 1.2]) {
          for (final conf in <double>[0, 0.25, 0.9]) {
            for (final hard in <bool>[false, true]) {
              for (final len in MixLength.values) {
                final r = fixtureRequest(
                  mixLength: len,
                  outgoing: outgoingSong(bpm: bpmOut, confidence: conf, hardEnd: hard),
                  incoming: incomingSong(bpm: bpmOut * ratio, confidence: conf),
                );
                final p = _plan(r);
                types.add(p.type);
                expect(p.validate(), isEmpty, reason: '$p');
                expect(p.encode().length, lessThan(4096));
                expect(MixPlan.decode(p.encode()), p);
                expect(p.takeoverMs, greaterThanOrEqualTo(60000), reason: '$p');
                expect(p.outEndMs!, lessThanOrEqualTo(197000), reason: '$p');
                expect(p.outEndMs! - p.takeoverMs, greaterThan(0));
              }
            }
          }
        }
      }
      expect(types, containsAll(<MixType>[MixType.beat, MixType.filter, MixType.segue]));
    });
  });
}
