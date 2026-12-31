import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// AM5-B: APPLE-LENGTH, PHRASE-BASED AUTOMIX OVERLAPS.
///
/// The device log showed our mixes at 4.4 s (B) and 6.5 s (F) where Apple's run 19-21 s. The Mix
/// length is now counted in bars of the outgoing grid: Quick 4 bars (16 beats), Balanced 8 bars
/// (32 beats, the default), Long 16 bars (64 beats), with seconds rails (Quick 6-10 s, Balanced
/// 12-24 s, Long 20-40 s) that decide when a length does not fit the tempo and steps down.
///
/// The fixture songs are the standing ones of mix_planner_fixtures.dart: 200 s long, music until
/// 197 s, a bar line every 2 s at 120 BPM from 0 (so 8-bar phrases every 16 s).

const int _end = 197000; // the last audible ms of the outgoing fixture song

List<double> _levels(double body, int quietFromS, double quiet) =>
    [for (var s = 0; s < 200; s++) s < quietFromS ? body : quiet];

List<double> _introLevels(double body, int introS, double intro) =>
    [for (var s = 0; s < 200; s++) s < introS ? intro : body];

MixPlan _plan(MixPlanRequest r) => MixPlanner.plan(r)!;

int _overlap(MixPlan p) => p.outEndMs! - p.takeoverMs;

String _span(MixPlan p) => '${p.type.code} take=${p.takeoverMs} end=${p.outEndMs} mix=${_overlap(p)}';

/// 120 BPM on both sides, no stretch.
MixPlanRequest _b({
  MixLength length = MixLength.balanced,
  int mixOutMs = 0,
  String outKey = '',
  String inKey = '',
  bool quiet = false,
  List<int> outVocal = const <int>[],
  List<int> inVocal = const <int>[],
}) =>
    fixtureRequest(
      mixLength: length,
      outgoing: outgoingSong(
        mixOutMs: mixOutMs,
        key: outKey,
        vocal: outVocal,
        lufs: quiet ? -14 : null,
        levelsLufs: quiet ? _levels(-14, 170, -20) : null,
      ),
      incoming: incomingSong(
        bpm: 120,
        key: inKey,
        vocal: inVocal,
        lufs: quiet ? -14 : null,
        levelsLufs: quiet ? _introLevels(-14, 20, -20) : null,
      ),
    );

void main() {
  group('B: the overlap is bars of the outgoing grid, both edges on it', () {
    test('Balanced: 32 beats = 16 s, ending on a downbeat at or before the last audible ms, starting on an 8-bar phrase', () {
      final r = _b();
      final p = _plan(r);
      // Latest start 197000 - 16000 = 181000; the 8-bar (16 s) boundary at or before is 176000.
      expect(_span(p), 'B take=176000 end=192000 mix=16000');
      expect(p.takeoverMs % 16000, 0, reason: 'an 8-bar boundary counted from the first bar');
      expect(r.request.outgoing!.downbeatsMs, contains(p.outEndMs), reason: 'the end is a bar line too');
      expect(p.outEndMs!, lessThanOrEqualTo(_end));
      expect(p.handoffMs, 8000, reason: 'the title switches at 0.5 of the overlap');
    });

    test('Long: 64 beats = 32 s (both songs bare at the join)', () {
      expect(_span(_plan(_b(length: MixLength.long, quiet: true))), 'B take=160000 end=192000 mix=32000');
    });

    test('Quick: 16 beats = 8 s', () {
      // v4: the exit is scored: the 8-bar boundary 176000 (13 s skipped) beats the 4-bar 184000.
      expect(_span(_plan(_b(length: MixLength.quick))), 'B take=176000 end=184000 mix=8000');
    });

    test('70 BPM Long: 64 beats = 55 s is over the 40 s rail, so it steps down; nothing longer than the rails comes out', () {
      final r = fixtureRequest(
        mixLength: MixLength.long,
        outgoing: outgoingSong(bpm: 70, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
        incoming: incomingSong(bpm: 70, lufs: -14, levelsLufs: _introLevels(-14, 20, -20)),
      );
      final p = _plan(r);
      expect(p.type, MixType.beat);
      // Balanced (8 bars = 27.4 s, over its 24 s rail) and Quick (4 bars = 13.7 s, over its 10 s
      // rail) do not fit either: today's adaptive length, 2 bars = 6.9 s.
      expect(_overlap(p), closeTo(6857, 2));
    });

    test('Balanced at 90 BPM (21.3 s) fits its rail; at 75 BPM (25.6 s) it steps down to Quick (12.8 s is over 10 s: 2 bars)', () {
      MixPlan at(double bpm) => _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: bpm), incoming: incomingSong(bpm: bpm)));
      expect(_overlap(at(90)), closeTo(21333, 2));
      expect(_overlap(at(75)), lessThanOrEqualTo(MixLength.quick.maxMs));
    });

    test('a fast song gets whole bars up to the length\'s own floor: Balanced at 200 BPM is 10 bars = 12 s', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: 200), incoming: incomingSong(bpm: 200)));
      expect(_overlap(p), 12000);
    });

    test('the mix-out cue moves the start earlier (a phrase before the end), never makes the mix shorter', () {
      // v4: bar 84 (168000) is a 4-bar phrase within a bar of the 170000 cue, and lasts 16 s.
      expect(_span(_plan(_b(mixOutMs: 170000))), 'B take=168000 end=184000 mix=16000');
      // A cue after the latest start (190 s + 16 s is past the music) is not used, and the mix is not shortened.
      expect(_span(_plan(_b(mixOutMs: 190000))), 'B take=176000 end=192000 mix=16000');
    });

    test('a cue that would skip more than min(35 %, 45 s) of the outgoing is not used', () {
      // 100 s + 16 s = 116 s: it would throw away 81 s of the music (cap 45 s).
      expect(_plan(_b(mixOutMs: 100000)).takeoverMs, 176000);
      // 160 s + 16 s: 21 s skipped, inside the cap. (v4: the cue is one term of the score, so it is
      // checked on a phrase; off one, a phrase nearer the end can outscore it.)
      expect(_plan(_b(mixOutMs: 160000)).takeoverMs, 160000);
    });

    test('never starts before 30 % of the song', () {
      final p = _plan(_b(mixOutMs: 50000));
      expect(p.takeoverMs, greaterThanOrEqualTo(60000));
    });
  });

  group('the key and vocal rules step the length down one', () {
    test('Camelot distance 6 on Balanced: Quick (8 s), not 8 beats = 4 s', () {
      final p = _plan(_b(outKey: '8A', inKey: '2A'));
      expect(p.type, MixType.beat);
      expect(_overlap(p), 8000);
    });

    test('distance 3 is no clash: Balanced stays', () {
      expect(_overlap(_plan(_b(outKey: '8A', inKey: '11A'))), 16000);
    });

    test('Long on distance 6 is Balanced (one step), and Quick stays Quick', () {
      expect(_overlap(_plan(_b(length: MixLength.long, quiet: true, outKey: '8A', inKey: '2A'))), 16000);
      expect(_overlap(_plan(_b(length: MixLength.quick, outKey: '8A', inKey: '2A'))), 8000);
    });

    test('both songs sing through the overlap: one step down, never below Quick', () {
      final sung = List<int>.filled(200, 80);
      expect(_overlap(_plan(_b(outVocal: sung, inVocal: sung))), 8000, reason: 'Balanced -> Quick');
      expect(_overlap(_plan(_b(length: MixLength.quick, outVocal: sung, inVocal: sung))), 8000);
      expect(_overlap(_plan(_b(outVocal: sung))), 16000, reason: 'one voice is no clash');
    });
  });

  group('F and X share the placement', () {
    test('F at 110 BPM, Balanced: 8 bars = 17.5 s, on a bar line', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: 110, confidence: 0.4, lufs: -14), incoming: incomingSong(bpm: 110, lufs: -14)));
      expect(p.type, MixType.filter);
      expect(_overlap(p), closeTo(17500, 60));
      final bar = 4 * 60000 / 110;
      expect(p.takeoverMs % bar, anyOf(lessThan(1.5), greaterThan(bar - 1.5)), reason: 'a bar line');
    });

    test('F: the sweeps stretch over the long overlap; the incoming high-pass is open before the bass changes hands', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: 110, confidence: 0.4, lufs: -14), incoming: incomingSong(bpm: 110, lufs: -14)));
      final f = _overlap(p).toDouble();
      final out = p.outHpHz.points;
      expect([for (final q in out) q.value], [20, 20, 400, 1200]);
      expect(out[1].tMs, closeTo(0.5 * f - MixPlanner.bassCrossMs, 1));
      expect(out[2].tMs, closeTo(0.5 * f - MixPlanner.bassCrossMs + MixPlanner.filterHpOutRamp * f, 1));
      expect(out.last.tMs, closeTo(f, 1));
      final hp = p.inHpHz.points;
      expect([hp.first.value, hp.last.value], [800, 20]);
      expect(hp.last.tMs, closeTo(0.5 * f - MixPlanner.bassCrossMs, 1));
    });

    test('X with no grid, Balanced: 18 s, ending at the last audible ms', () {
      final p = _plan(fixtureRequest(
        outgoing: outgoingSong(
            bpm: 0, confidence: 0, lufs: -14, levelsLufs: _levels(-14, 170, -30)),
        incoming: incomingSong(bpm: 0, confidence: 0),
      ));
      expect(p.type, MixType.crossfade);
      expect(_span(p), 'X take=179000 end=197000 mix=18000');
    });

    test('no grid is X, the middle of the rail too (Quick 8 s, Balanced 18 s)', () {
      MixPlan f(MixLength l) => _plan(fixtureRequest(
            mixLength: l,
            outgoing: outgoingSong(bpm: 0, confidence: 0, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
            incoming: incomingSong(bpm: 0, confidence: 0, lufs: -14, levelsLufs: _introLevels(-14, 20, -20)),
          ));
      expect(f(MixLength.quick).type, MixType.crossfade);
      expect(_overlap(f(MixLength.quick)), 8000);
      expect(_overlap(f(MixLength.balanced)), 18000);
      expect(_overlap(f(MixLength.long)), 30000, reason: 'bare ends: a pinned Long is X\'s, it was F\'s 18 s');
    });

    test('a grid under 0.30 is not placed on: the start is the last audible ms minus the length', () {
      MixPlan x(double conf) => _plan(fixtureRequest(
            outgoing: outgoingSong(
                confidence: conf, lufs: -14, levelsLufs: _levels(-14, 170, -30)),
            incoming: incomingSong(confidence: conf),
          ));
      expect(x(0.3).takeoverMs % 2000, 0);
      expect(_overlap(x(0.3)), 16000);
      expect(_overlap(x(0.2)), 18000);
      expect(_overlap(x(0.1)), 18000);
      expect(x(0.1).takeoverMs, 179000);
    });
  });

  group('when the length does not fit it steps down instead of refusing', () {
    MixPlanRequest short({int outMs = 46000, int inMs = 200000}) => fixtureRequest(
          durationMs: outMs,
          nextDurationMs: inMs,
          outgoing: fixtureAnalysis('a', durationMs: outMs, contentEndMs: outMs - 2000, bpm: 120, confidence: 0.9),
          incoming: inMs == 200000
              ? incomingSong(bpm: 120)
              : fixtureAnalysis('b',
                  durationMs: inMs, audibleStartMs: 1200, bpm: 120, confidence: 0.9, firstBeatMs: 1000),
        );

    test('a 46 s song: Balanced (16 s) is over a third of it, Quick (8 s) fits', () {
      final p = _plan(short());
      expect(p.type, MixType.beat);
      expect(_overlap(p), 8000);
      expect(p.takeoverMs, greaterThanOrEqualTo(46000 * 0.3));
    });

    test('an incoming song this short steps down too', () {
      final p = _plan(short(outMs: 200000 - 0, inMs: 46000));
      expect(_overlap(p), 8000);
    });

    test('a 40 s song is still a segue, not a mix', () {
      expect(_plan(short(outMs: 40000)).type, MixType.segue);
    });
  });

  group('gains and bass swap over a long overlap', () {
    final p = _plan(_b());

    test('v4: EQ makes the room: the outgoing is full to the middle, the incoming from just after it', () {
      final o = p.outGain, n = p.inGain;
      final f = _overlap(p).toDouble();
      for (var u = 0.0; u <= 0.5; u += 0.02) {
        expect(o.valueAt(u * f), closeTo(1, 1e-6), reason: 'at $u');
      }
      for (var u = 0.56; u <= 1.0; u += 0.02) {
        expect(n.valueAt(u * f), closeTo(1, 1e-6), reason: 'at $u');
      }
      expect(o.valueAt(f), 0);
      expect(n.valueAt(0), 0);
    });

    test('the bass swap completes on the bar line at the middle, 80 ms wide', () {
      final swapAt = p.outLowDb.points.last.tMs;
      final f = _overlap(p).toDouble();
      expect(swapAt / f, inInclusiveRange(0.5, 0.6));
      expect(swapAt % 2000, 0, reason: 'a bar line of the 120 BPM grid');
      expect(swapAt - p.outLowDb.points[1].tMs, closeTo(MixPlanner.bassCrossMs, 0.2));
    });

    test('the plan stays valid, small and survives JSON for every length', () {
      for (final l in MixLength.values) {
        final q = _plan(_b(length: l, quiet: true));
        expect(q.validate(), isEmpty, reason: '$q');
        expect(q.encode().length, lessThan(4096), reason: l.name);
        expect(MixPlan.decode(q.encode()), q);
      }
    });
  });

  group('B: one tempo curve, nothing after the mix (v4)', () {
    final r = fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong());
    final p = _plan(r);
    final d = p.outGain.endMs;

    test('120 -> 126: the incoming starts at 0.9524 and is at its own speed from 0.8 of the overlap', () {
      expect(p.type, MixType.beat);
      final pts = p.inRate.points;
      expect(pts.first.value, closeTo(0.9524, 1e-4));
      expect(pts[1].value, pts.first.value);
      expect(pts[1].tMs, closeTo(0.2 * d, 0.2));
      expect(pts[2].tMs, closeTo(0.8 * d, 0.2));
      expect([pts[2].value, pts.last.value, pts.last.tMs], [1.0, 1.0, d]);
    });

    test('both rates stay within the window over the overlap', () {
      for (final bpm in <double>[104, 111.2, 120, 126, 138]) {
        final q = _plan(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: bpm)));
        expect(q.type, MixType.beat);
        for (final pt in [...q.inRate.points, ...q.outRate.points]) {
          expect(pt.value, inInclusiveRange(1 / 1.16, 1.16));
        }
      }
    });
  });

  group('Crossfade style is unchanged', () {
    test('the slider decides, the Mix length and the grid do not', () {
      for (final l in MixLength.values) {
        final p = _plan(fixtureRequest(
          style: TransitionStyle.crossfade,
          mixLength: l,
          crossfadeMs: 4000,
          outgoing: outgoingSong(),
          incoming: incomingSong(bpm: 120),
        ));
        expect(p.type, MixType.crossfade);
        expect(p.mixMs, 4000);
        expect(p.takeoverMs, 195750);
        final plain = p.outGain.valueAt(2000);
        expect(plain, closeTo(math.cos(math.pi / 4), 1e-3), reason: 'plain equal power, not shaped');
      }
    });
  });

  group('the legacy planner places the same pair in the same place', () {
    PlanRequest legacy({MixLength l = MixLength.balanced, bool quiet = false}) => PlanRequest(
          durationMs: 200000,
          nextDurationMs: 200000,
          style: TransitionStyle.automix,
          crossfadeMs: 6000,
          matchTempo: true,
          mixLength: l,
          outgoing: outgoingSong(
              lufs: quiet ? -14 : null, levelsLufs: quiet ? _levels(-14, 170, -20) : null),
          incoming: incomingSong(
              bpm: 121,
              lufs: quiet ? -14 : null,
              levelsLufs: quiet ? _introLevels(-14, 20, -20) : null),
        );

    test('beat-matched Balanced: 8 bars from an 8-bar phrase', () {
      final p = TransitionPlanner.plan(legacy());
      expect(p.kind, PlanKind.beatmatched);
      expect([p.startAtMs, p.endAtMs], [176000, 192000]);
    });

    test('Quick and Long', () {
      expect(TransitionPlanner.plan(legacy(l: MixLength.quick)).fadeMs, 8000);
      expect(TransitionPlanner.plan(legacy(l: MixLength.long, quiet: true)).fadeMs, 32000);
    });

    test('smart (no grid): 18 s ending at the last audible ms', () {
      final p = TransitionPlanner.plan(PlanRequest(
        durationMs: 200000,
        nextDurationMs: 200000,
        style: TransitionStyle.automix,
        crossfadeMs: 6000,
        outgoing: outgoingSong(bpm: 0, confidence: 0),
        incoming: incomingSong(bpm: 0, confidence: 0),
      ));
      expect(p.kind, PlanKind.smart);
      expect([p.startAtMs, p.endAtMs], [179000, 197000]);
    });

    test('MixPlanner.fromMix hands the legacy engine the planner\'s own placement', () {
      final r = _b();
      final placed = MixPlanner.fromMix(_plan(r), TransitionPlanner.plan(r.request));
      expect([placed.startAtMs, placed.endAtMs], [176000, 192000]);
    });
  });
}
