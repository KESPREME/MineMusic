import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/loudness.dart';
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
      // The 8-bar boundary 176000 would throw away 13 s of the end (over 12 s), so a 4-bar one.
      expect(_span(_plan(_b(length: MixLength.quick))), 'B take=184000 end=192000 mix=8000');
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
      // 170000 is a bar line before the 176000 default: the overlap starts there and lasts 16 s.
      expect(_span(_plan(_b(mixOutMs: 170000))), 'B take=170000 end=186000 mix=16000');
      // A cue after the latest start (190 s + 16 s is past the music) is not used, and the mix is not shortened.
      expect(_span(_plan(_b(mixOutMs: 190000))), 'B take=176000 end=192000 mix=16000');
    });

    test('a cue that would skip more than min(35 %, 45 s) of the outgoing is not used', () {
      // 100 s + 16 s = 116 s: it would throw away 81 s of the music (cap 45 s).
      expect(_plan(_b(mixOutMs: 100000)).takeoverMs, 176000);
      // 150 s + 16 s: 31 s skipped, inside the cap.
      expect(_plan(_b(mixOutMs: 150000)).takeoverMs, 150000);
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
          outgoing: outgoingSong(bpm: 110, confidence: 0.4), incoming: incomingSong(bpm: 110)));
      expect(p.type, MixType.filter);
      expect(_overlap(p), closeTo(17500, 60));
      final bar = 4 * 60000 / 110;
      expect(p.takeoverMs % bar, anyOf(lessThan(1.5), greaterThan(bar - 1.5)), reason: 'a bar line');
    });

    test('F: the sweeps stretch over the long overlap with the same frequencies; the incoming high-pass is open by 0.6', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: 110, confidence: 0.4), incoming: incomingSong(bpm: 110)));
      final f = _overlap(p).toDouble();
      final lp = p.outLpHz.points;
      expect([lp.first.value, lp[1].value, lp.last.value], [7000, 4800, 300]);
      expect(lp[1].tMs, closeTo(0.35 * f, 1));
      expect(lp.last.tMs, closeTo(f, 1));
      final hp = p.inHpHz.points;
      expect([hp.first.value, hp.last.value], [1200, 20]);
      expect(hp.last.tMs, closeTo(0.6 * f, 1));
    });

    test('X with no grid, Balanced: 18 s, ending at the last audible ms', () {
      final p = _plan(fixtureRequest(
        outgoing: outgoingSong(
            bpm: 0, confidence: 0, lufs: -14, levelsLufs: _levels(-14, 170, LoudnessProfile.silent)),
        incoming: incomingSong(bpm: 0, confidence: 0),
      ));
      expect(p.type, MixType.crossfade);
      expect(_span(p), 'X take=179000 end=197000 mix=18000');
    });

    test('F with no grid: the middle of the rail too (Quick 8 s, Balanced 18 s, Long 30 s when bare)', () {
      MixPlan f(MixLength l) => _plan(fixtureRequest(
            mixLength: l,
            outgoing: outgoingSong(bpm: 0, confidence: 0, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
            incoming: incomingSong(bpm: 0, confidence: 0, lufs: -14, levelsLufs: _introLevels(-14, 20, -20)),
          ));
      expect(f(MixLength.quick).type, MixType.filter);
      expect(_overlap(f(MixLength.quick)), 8000);
      expect(_overlap(f(MixLength.balanced)), 18000);
      expect(_overlap(f(MixLength.long)), 30000);
    });

    test('a grid trusted only to 0.2 places on bars; under it the start is the last audible ms minus the length', () {
      MixPlan x(double conf) => _plan(fixtureRequest(
            outgoing: outgoingSong(
                confidence: conf, lufs: -14, levelsLufs: _levels(-14, 170, LoudnessProfile.silent)),
            incoming: incomingSong(confidence: conf),
          ));
      expect(x(0.2).takeoverMs % 2000, 0);
      expect(_overlap(x(0.2)), 16000);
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

    test('equal power, the outgoing near full for the first 40 %, the incoming under it until 0.5', () {
      final o = p.outGain, n = p.inGain;
      final f = _overlap(p).toDouble();
      for (var i = 0; i <= 400; i++) {
        final t = f * i / 400;
        expect(o.valueAt(t) * o.valueAt(t) + n.valueAt(t) * n.valueAt(t), closeTo(1.0, 0.005), reason: 'at $t');
      }
      expect(o.valueAt(0.4 * f), greaterThan(0.85), reason: 'near full: under 1.4 dB down');
      expect(n.valueAt(0.4 * f), lessThan(0.55));
      for (var u = 0.02; u < 0.49; u += 0.02) {
        expect(n.valueAt(u * f), lessThan(o.valueAt(u * f)), reason: 'B arrives quietly at $u');
      }
      expect(n.valueAt(0.5 * f), closeTo(o.valueAt(0.5 * f), 0.01), reason: 'they meet at the handoff');
      expect(o.valueAt(f), 0);
      expect(n.valueAt(f), closeTo(1, 1e-6));
    });

    test('the bass swap sits on the bar line nearest 0.5-0.6 of the overlap, one beat wide', () {
      final swapAt = p.outLowDb.points[1].tMs;
      final f = _overlap(p).toDouble();
      expect(swapAt / f, inInclusiveRange(0.5, 0.6));
      expect(swapAt % 2000, 0, reason: 'a bar line of the 120 BPM grid');
      expect(p.outLowDb.points.last.tMs - swapAt, closeTo(500, 0.2));
    });

    test('the plan stays valid, small and survives JSON for every length', () {
      for (final l in MixLength.values) {
        final q = _plan(_b(length: l, quiet: true));
        expect(q.validate(), isEmpty, reason: '$q');
        expect(q.encode().length, lessThan(4096), reason: '${l.name}');
        expect(MixPlan.decode(q.encode()), q);
      }
    });
  });

  group('B: the stretch is held for the whole overlap, then glides back', () {
    final r = fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong());
    final p = _plan(r);
    final f = _overlap(p).toDouble();

    test('120 -> 126: rate 0.9524 from the first sample to the end of the overlap', () {
      expect(p.type, MixType.beat);
      final pts = p.inRate.points;
      expect(pts.first.value, closeTo(0.9524, 1e-4));
      expect(pts[1].value, pts.first.value);
      expect(pts[1].tMs, f, reason: 'held for the whole overlap');
      expect(pts.last.value, 1.0);
      // 4.76 % at 0.75 %/beat is 6.35 beats = 3175 ms of glide after the overlap.
      expect(pts.last.tMs - f, closeTo(3175, 5));
      for (var u = 0.0; u <= 1.0; u += 0.05) {
        expect(p.inRate.valueAt(u * f), closeTo(0.9524, 1e-4));
      }
    });

    test('the incoming stays within +-8 % over the overlap', () {
      for (final bpm in <double>[111.2, 112, 120, 126, 129.5]) {
        final q = _plan(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: bpm)));
        if (q.type != MixType.beat || q.inRate.isEmpty) continue;
        for (final pt in q.inRate.points) {
          expect(pt.value, inInclusiveRange(0.92, 1.08));
        }
      }
    });

    test('a slow pair whose glide would overrun by more than 8 s starts it earlier (but not before the outgoing is 10 dB down)', () {
      // 60 -> 64.4 BPM: r = 0.932, a glide of 9.1 beats = 9.1 s (the overlap itself is two bars
      // of 4 s: 60 BPM bars are too long for the Balanced and Quick rails).
      final q = _plan(fixtureRequest(
          outgoing: outgoingSong(bpm: 60), incoming: incomingSong(bpm: 64.4)));
      expect(q.type, MixType.beat);
      final f2 = _overlap(q).toDouble();
      final glideStart = q.inRate.points[1].tMs;
      expect(q.inRate.points.last.tMs - f2, lessThanOrEqualTo(8000 + 1));
      expect(glideStart, lessThan(f2), reason: 'started early to stay inside the 8 s overrun');
      expect(q.outGain.valueAt(glideStart), lessThanOrEqualTo(math.pow(10, -10 / 20) + 0.01));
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
