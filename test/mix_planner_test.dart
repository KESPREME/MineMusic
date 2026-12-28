import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// T9: THE MIX PLANNER (docs/PLAN-automix-v2.md section 4).
///
/// MixPlanner.plan turns the analysis of two songs into the plan the native renderer
/// plays. Twenty-five fixture pairs pin its output (type, where the takeover is, the
/// overlap, the bass swap, the tempo glide, the level balance); the rest are properties that
/// must hold for every pair: B never below 0.55 grid confidence, G for album pairs, every
/// plan valid and small, the swap one beat wide, both tempos meeting on one curve. The goldens
/// were read against hand calculations (see the comments). B, F and X are docs/PLAN-automix-v4.md.

String _summary(MixPlan? p) {
  if (p == null) return 'null';
  final swapAt = p.outLowDb.isEmpty ? '-' : p.outLowDb.points[1].tMs.toString();
  final rate = p.inRate.isEmpty ? 1.0 : p.inRate.points.first.value;
  final glide = p.inRate.isEmpty
      ? '-'
      : '${p.inRate.points[1].tMs}-${p.inRate.points.last.tMs}';
  return '${p.type.code} take=${p.takeoverMs} cue=${p.cueMs} outEnd=${p.outEndMs} '
      'mix=${p.mixMs} swap=$swapAt rate=$rate glide=$glide level=${p.levelDb} '
      'handoff=${p.handoffMs}';
}

void main() {
  group('goldens: twenty-five fixture pairs', () {
    // name, request, expected summary.
    // v4: for B, F and X, swap= is where the one-beat bass ramp starts (it completes on the swap
    // bar line, which is handoff=); glide= runs from the end of B's first tempo hold to the end of
    // the mix; mix= includes an echo tail or a level release after the overlap.
    final cases = <(String, MixPlanRequest, String)>[
      (
        'an album pair is gapless even with analysis',
        fixtureRequest(albumSequential: true, outgoing: outgoingSong(), incoming: incomingSong()),
        'G take=200000 cue=0 outEnd=null mix=0 swap=- rate=1.0 glide=- level=0.0 handoff=0'
      ),
      (
        'a continuous pair is gapless',
        fixtureRequest(continuous: true),
        'G take=200000 cue=0 outEnd=null mix=0 swap=- rate=1.0 glide=- level=0.0 handoff=0'
      ),
      (
        'plain crossfade ends 250 ms before the file does',
        fixtureRequest(style: TransitionStyle.crossfade),
        'X take=193750 cue=0 outEnd=199750 mix=6000 swap=3600.0 rate=1.0 glide=- level=0.0 handoff=3000'
      ),
      (
        // v4: an AutoMix X swaps in the middle (it was 0.6).
        // Changed by AM4-B: AutoMix never reads the 6 s slider, its length is the Mix length
        // (Balanced: 10 s), so this is no longer the same crossfade as the line above. An
        // unanalysed pair keeps this short fade after AM5-B too (no content end to place a long
        // mix against).
        'automix with no analysis: the Mix length (10 s), not the slider',
        fixtureRequest(),
        'X take=189750 cue=0 outEnd=199750 mix=10000 swap=4500.0 rate=1.0 glide=- level=0.0 handoff=5000'
      ),
      (
        // v4: F always has an echo tail, 8 beats of 500 ms (no tempo known) after the overlap.
        // Changed by AM5-B (was F, 8 s): no grid is the middle of the Balanced rails, 18 s, ending
        // at the last audible ms: 197000 - 18000 = 179000, incoming at its first sound.
        'no beats: F, 18 s, incoming at its first sound',
        fixtureRequest(
            outgoing: outgoingSong(bpm: 0, confidence: 0),
            incoming: incomingSong(bpm: 0, confidence: 0)),
        'F take=179000 cue=1200 outEnd=197000 mix=22000 swap=8500.0 rate=1.0 glide=- level=0.0 handoff=9000'
      ),
      (
        // v4: 32 beats at the mean tempo are 2 * 16000 * 476.19 / 976.19 = 15610 ms; beat 16 (the
        // swap) falls after the middle, the first half being the slower one.
        // AM5-B: Balanced = 8 bars = 16 s (it was 16 beats = 8 s, start 184000). Latest start
        // 197000 - 16000 = 181000; the 8-bar (16 s) boundary at or before is 176000 (5 s of the
        // end skipped), the overlap 176000 -> 192000 sits on bar lines at both ends.
        // Incoming: first bar line after 1200 ms of a 126 BPM grid from 1000 ms = 2905.
        // Swap: bar nearest 0.55 * 16000 = 8800 -> 4 bars = 8000. The stretch (0.9524) is held to
        // the end of the overlap; the glide back takes 6.35 beats = 3173 ms after it.
        'B 120 -> 126: 8-bar phrase start, bass swap on bar 4, one tempo curve, nothing after it',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong()),
        'B take=176000 cue=2905 outEnd=192000 mix=15610 swap=7450.0 rate=0.952375 glide=3121.9-15609.7 level=0.0 handoff=7938'
      ),
      (
        'B 120 -> 120: no stretch, no glide',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 120)),
        'B take=176000 cue=3000 outEnd=192000 mix=16000 swap=7500.0 rate=1.0 glide=- level=0.0 handoff=8000'
      ),
      (
        // 1875 ms bars: 8 bars = 15000; 180000 = bar 96 = an 8-bar boundary, 2 s before the latest
        // start (182000). The overlap ends at 195000, a bar line.
        'B 128 -> 124: speeding up by 3.2 %, 8-bar start',
        fixtureRequest(outgoing: outgoingSong(bpm: 128), incoming: incomingSong(bpm: 124)),
        'B take=180000 cue=2935 outEnd=195000 mix=15238 swap=7058.7 rate=1.032267 glide=3047.6-15238.2 level=0.0 handoff=7534'
      ),
      (
        // F: 8 bars of 100 BPM = 19.2 s (it was 12 beats = 7.2 s); 8-bar boundary 172800.
        'tempo gap 100 -> 112 (r = 1.12) is inside 0.86-1.16 since v4: B (it was F)',
        fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: incomingSong(bpm: 112)),
        'B take=172800 cue=3143 outEnd=192000 mix=18113 swap=8849.2 rate=0.892865 glide=3622.7-18113.3 level=0.0 handoff=9415'
      ),
      (
        // v4: at most 8 bars for F: 9.6 s, under Balanced's 12 s floor (it was 10 bars = 12 s).
        // 8-bar boundary 182400; the echo tail is 8 beats of the incoming 166.7 BPM = 2.88 s.
        'r = 1.2 at 200 BPM is outside the window: F, 8 bars = 9.6 s',
        fixtureRequest(outgoing: outgoingSong(bpm: 200), incoming: incomingSong(bpm: 200 / 1.2)),
        'F take=182400 cue=2440 outEnd=192000 mix=12480 swap=4500.0 rate=1.0 glide=- level=0.0 handoff=4800'
      ),
      (
        'tempo gap 120 -> 132 (r = 1.1): B since v4 (it was F)',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 132)),
        'B take=176000 cue=2818 outEnd=192000 mix=15238 swap=7396.6 rate=0.909125 glide=3047.7-15238.4 level=0.0 handoff=7873'
      ),
      (
        // v4: r = 0.9 is inside the window (it was F).
        '120 -> 108 (r = 0.9): B',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 108)),
        'B take=176000 cue=3222 outEnd=192000 mix=16842 swap=7588.1 rate=1.111125 glide=3368.4-16842.2 level=0.0 handoff=8111'
      ),
      // v4: F's echo tail is 8 beats of the incoming 126 BPM = 3.81 s after the 16 s overlap.
      (
        'outgoing grid confidence 0.5: never beat-matched, F instead',
        fixtureRequest(outgoing: outgoingSong(confidence: 0.5), incoming: incomingSong()),
        'F take=176000 cue=2905 outEnd=192000 mix=19810 swap=7500.0 rate=1.0 glide=- level=0.0 handoff=8000'
      ),
      (
        'incoming grid confidence 0.54: never beat-matched, F instead',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(confidence: 0.54)),
        'F take=176000 cue=2905 outEnd=192000 mix=19810 swap=7500.0 rate=1.0 glide=- level=0.0 handoff=8000'
      ),
      (
        'matching tempo is off and the songs are 5 % apart: F (both at their own tempo)',
        fixtureRequest(matchTempo: false, outgoing: outgoingSong(), incoming: incomingSong()),
        'F take=176000 cue=2905 outEnd=192000 mix=19810 swap=7500.0 rate=1.0 glide=- level=0.0 handoff=8000'
      ),
      (
        // v4: the exit is scored: the 8-bar phrase (+1.0, 14.1 s skipped: -0.31) beats the 4-bar one
        // (+0.5, 6.5 s: -0.14). The old rule refused to skip more than 12 s for a phrase.
        // 126 BPM bars are 1904.76 ms: 8 bars = 15238; the 8-bar boundary 167619 would throw away
        // 14 s (over 12 s), so the 4-bar boundary 175238 (6.5 s).
        'half time counts as the same tempo: 126 -> 63 needs no stretch',
        fixtureRequest(outgoing: outgoingSong(bpm: 126), incoming: incomingSong(bpm: 63)),
        'B take=167619 cue=4810 outEnd=182857 mix=15238 swap=7142.8 rate=1.0 glide=- level=0.0 handoff=7619'
      ),
      (
        // 90 BPM bars are 2667 ms: 8 bars = 21.3 s, inside the 12-24 s rail.
        'B 90 -> 95: slow songs get a long overlap (8 bars = 21.3 s)',
        fixtureRequest(outgoing: outgoingSong(bpm: 90), incoming: incomingSong(bpm: 95)),
        'B take=170667 cue=3526 outEnd=192000 mix=20757 swap=9925.5 rate=0.947405 glide=4151.4-20756.8 level=0.0 handoff=10575'
      ),
      (
        // v4: 9 bars have no middle bar line: the swap is the later of the two nearest (bar 5).
        // 180 BPM: 8 bars = 10.7 s is under the 12 s rail: 9 bars = 12 s.
        'B 180 -> 186: fast songs get whole bars up to the 12 s floor (9 bars)',
        fixtureRequest(outgoing: outgoingSong(bpm: 180), incoming: incomingSong(bpm: 186)),
        'B take=181333 cue=2290 outEnd=193333 mix=11803 swap=6296.9 rate=0.96775 glide=2360.7-11803.3 level=0.0 handoff=6624'
      ),
      (
        'B 200 -> 204: 8 bars = 9.6 s is under the 12 s floor: 10 bars = 12 s',
        fixtureRequest(outgoing: outgoingSong(bpm: 200), incoming: incomingSong(bpm: 204)),
        'B take=182400 cue=2176 outEnd=194400 mix=11881 swap=5684.7 rate=0.980417 glide=2376.3-11881.3 level=0.0 handoff=5982'
      ),
      (
        'F starts on a bar line when the grid is only half trusted (0.4)',
        fixtureRequest(
            outgoing: outgoingSong(confidence: 0.4), incoming: incomingSong(confidence: 0.4)),
        'F take=176000 cue=2905 outEnd=192000 mix=19810 swap=7500.0 rate=1.0 glide=- level=0.0 handoff=8000'
      ),
      (
        // -14 LUFS into -20 LUFS: the incoming is boosted 3 dB (6 before v4) and released over 8 s.
        'B with a quieter incoming song: +3 dB, released over 8 s',
        fixtureRequest(outgoing: outgoingSong(lufs: -14), incoming: incomingSong(lufs: -20)),
        'B take=176000 cue=2905 outEnd=192000 mix=23610 swap=7450.0 rate=0.952375 glide=3121.9-15609.7 level=3.0 handoff=7938'
      ),
      (
        'B with a louder incoming song: -8 dB, released over 8 s',
        fixtureRequest(outgoing: outgoingSong(lufs: -20), incoming: incomingSong(lufs: -12)),
        'B take=176000 cue=2905 outEnd=192000 mix=23610 swap=7450.0 rate=0.952375 glide=3121.9-15609.7 level=-8.0 handoff=7938'
      ),
      (
        // v4: no glide after the mix, so nothing can overrun (it was F). 50 BPM bars are 4.8 s:
        // 2 bars. The 8-bar phrase at 153600 beats 34 s of skipped music by the scoring weights.
        '50 -> 46.5 BPM: B, 2 bars',
        fixtureRequest(outgoing: outgoingSong(bpm: 50), incoming: incomingSong(bpm: 46.5)),
        'B take=153600 cue=6161 outEnd=163200 mix=9948 swap=3615.5 rate=1.075313 glide=1989.7-9948.4 level=0.0 handoff=4848'
      ),
      (
        '60 -> 55.8 BPM: B, 2 bars',
        fixtureRequest(outgoing: outgoingSong(bpm: 60), incoming: incomingSong(bpm: 55.8)),
        'B take=160000 cue=5301 outEnd=168000 mix=8290 swap=3012.9 rate=1.07525 glide=1658.0-8290.1 level=0.0 handoff=4040'
      ),
      (
        // Grid starts at 700 ms: 8-bar boundaries are 700 + 16000k, the latest 176700.
        'B on a grid that does not start at zero: phrases count from the first bar',
        fixtureRequest(outgoing: outgoingSong(firstBeatMs: 700), incoming: incomingSong()),
        'B take=176700 cue=2905 outEnd=192700 mix=15610 swap=7450.0 rate=0.952375 glide=3121.9-15609.7 level=0.0 handoff=7938'
      ),
    ];

    for (final c in cases) {
      test(c.$1, () {
        expect(_summary(MixPlanner.plan(c.$2)), c.$3);
      });
    }
    test('there are twenty-five of them', () => expect(cases.length, 25));

    test('a song under six seconds is not mixed', () {
      expect(MixPlanner.plan(fixtureRequest(durationMs: 5000)), isNull);
    });
  });

  group('why a pair is not beat-matched (the decision log\'s noB)', () {
    String why(MixPlanRequest r) => MixPlanner.beatRefusal(r);

    test('no analysis, one side or both', () {
      expect(why(fixtureRequest()), 'no_analysis both');
      expect(why(fixtureRequest(outgoing: outgoingSong())), 'no_analysis in');
      expect(why(fixtureRequest(incoming: incomingSong())), 'no_analysis out');
    });

    test('no beats on a side', () {
      expect(why(fixtureRequest(outgoing: outgoingSong(bpm: 0, confidence: 0), incoming: incomingSong())),
          'no_beats out');
      expect(why(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 0, confidence: 0))),
          'no_beats in');
    });

    test('a grid that is not trusted names both confidences', () {
      expect(why(fixtureRequest(outgoing: outgoingSong(confidence: 0.5), incoming: incomingSong())),
          'low_conf 0.50/0.90');
      expect(why(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(confidence: 0.54))),
          'low_conf 0.90/0.54');
    });

    test('tempos too far apart, tempo matching off', () {
      // v4: the ratio is incoming over outgoing tempo, the window 0.86-1.16.
      expect(why(fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: incomingSong(bpm: 120))),
          'tempo_ratio 1.20');
      expect(why(fixtureRequest(matchTempo: false, outgoing: outgoingSong(), incoming: incomingSong())),
          'tempo_match_off 1.05');
      expect(why(fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: incomingSong(bpm: 85))),
          'tempo_ratio 0.85');
    });

    test('empty when the pair is beat-matched, or when beat-matching is not tried', () {
      expect(why(fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong())), '');
      expect(why(fixtureRequest(style: TransitionStyle.crossfade)), '');
      expect(why(fixtureRequest(albumSequential: true, outgoing: outgoingSong(), incoming: incomingSong())), '');
    });

    test('agrees with the planner: a reason exactly when the plan is not B', () {
      for (final r in <MixPlanRequest>[
        fixtureRequest(),
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong()),
        fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: incomingSong(bpm: 112)),
        fixtureRequest(outgoing: outgoingSong(confidence: 0.5), incoming: incomingSong()),
      ]) {
        expect(why(r).isEmpty, MixPlanner.plan(r)!.type == MixType.beat);
      }
    });
  });

  group('properties over many pairs', () {
    /// A deterministic spread of (bpm, bpm, confidence, confidence, style) pairs.
    Iterable<MixPlanRequest> sweep() sync* {
      for (final bpmOut in <double>[64, 80, 90, 100, 110, 120, 126, 128, 140, 160, 174, 200]) {
        for (final ratio in <double>[0.8, 0.9, 0.93, 0.97, 1.0, 1.01, 1.04, 1.08, 1.12, 1.2, 2.0, 0.5]) {
          for (final conf in <double>[0.2, 0.31, 0.54, 0.55, 0.9]) {
            yield fixtureRequest(
              outgoing: outgoingSong(bpm: bpmOut, confidence: conf),
              incoming: incomingSong(bpm: bpmOut * ratio, confidence: conf),
            );
          }
        }
      }
    }

    test('never beat-matched below 0.55 grid confidence on either side', () {
      var checked = 0;
      for (final conf in <double>[0.0, 0.2, 0.3, 0.5, 0.549]) {
        for (final r in <MixPlanRequest>[
          fixtureRequest(outgoing: outgoingSong(confidence: conf), incoming: incomingSong()),
          fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(confidence: conf)),
          fixtureRequest(
              outgoing: outgoingSong(confidence: conf), incoming: incomingSong(confidence: conf)),
        ]) {
          expect(MixPlanner.plan(r)!.type, isNot(MixType.beat), reason: 'confidence $conf');
          checked++;
        }
      }
      expect(checked, 15);
    });

    test('every plan is valid, well under 4 KB, and survives JSON', () {
      var n = 0;
      var b = 0;
      for (final r in sweep()) {
        final p = MixPlanner.plan(r)!;
        expect(p.validate(), isEmpty, reason: '$p');
        final text = p.encode();
        expect(utf8.encode(text).length, lessThan(4096), reason: '$p');
        expect(MixPlan.decode(text), p);
        if (p.type == MixType.beat) b++;
        n++;
      }
      expect(n, 12 * 12 * 5);
      expect(b, greaterThan(50), reason: 'the sweep must reach B for this to mean anything');
    });

    /// How much of a song a rate envelope consumes in [0, end] (1.0 when empty).
    double consumed(MixEnvelope rate, double end) {
      if (rate.isEmpty) return end;
      var sum = 0.0;
      for (var t = 0.0; t < end; t += 1) {
        final dt = math.min(1.0, end - t);
        sum += rate.valueAt(t + dt / 2) * dt;
      }
      return sum;
    }

    test('B only inside the 0.86-1.16 tempo window, overlap inside the rails (3-24 s), no rate after the mix', () {
      for (final r in sweep()) {
        final p = MixPlanner.plan(r)!;
        if (p.type != MixType.beat) continue;
        final out = r.request.outgoing!;
        final inc = r.request.incoming!;
        final ratio = TransitionPlanner.alignTempoOctave(out.bpm, inc.bpm) / out.bpm;
        expect(ratio, inInclusiveRange(0.86, 1.16), reason: '$p');
        // Balanced 12-24 s, Quick 6-10 s, Long (not asked for here) 20-40 s; a very slow song
        // falls to today's adaptive 3-8 s. Counted in the outgoing song's time.
        expect(p.outEndMs! - p.takeoverMs, inInclusiveRange(3000, 24000), reason: '$p');
        // Phrase alignment: the takeover is a bar line of the outgoing grid.
        expect(out.downbeatsMs, contains(p.takeoverMs), reason: '$p');
        if (p.inRate.isNotEmpty) {
          expect(p.outRate.points.first.value, 1.0);
          expect(p.outRate.points.last.value, closeTo(ratio, 1e-3), reason: '$p');
          expect(p.inRate.points.first.value, closeTo(1 / ratio, 1e-3), reason: '$p');
          expect(p.inRate.points.last.value, 1.0);
          expect(p.inRate.endMs, p.outGain.endMs, reason: '$p');
          expect(p.outRate.endMs, p.outGain.endMs, reason: '$p');
        }
      }
    });

    test('S stays equal power; B, F and X hold the outgoing to the middle, the incoming full from 0.55', () {
      for (final r in sweep().take(120)) {
        final p = MixPlanner.plan(r)!;
        final overlap = p.outGain.endMs;
        for (var i = 0; i <= 200; i++) {
          final t = overlap * i / 200;
          final o = p.outGain.valueAt(t);
          final n = p.inGain.valueAt(t);
          if (p.type == MixType.segue) {
            expect(o * o + n * n, closeTo(1.0, 0.005), reason: '$p at $t');
          } else {
            if (i <= 100) expect(o, closeTo(1.0, 1e-3), reason: '$p at $t');
            if (i >= 110) expect(n, closeTo(1.0, 1e-3), reason: '$p at $t');
          }
        }
      }
    });

    test('the bass swap: incoming starts shelved, one low band at a time, one beat wide', () {
      for (final r in sweep()) {
        final p = MixPlanner.plan(r)!;
        if (p.type == MixType.gapless) continue;
        final depth = p.type == MixType.segue ? -12.0 : -30.0;
        final overlap = p.outGain.endMs;
        final out = r.request.outgoing;
        // The swap points: out [0 at 0, 0 at s, depth at e], in the mirror.
        final o = p.outLowDb.points;
        final i = p.inLowDb.points;
        expect(o[0].value, 0.0);
        expect(i[0].value, depth, reason: 'the incoming song enters with its low end cut');
        expect(o[1].value, 0.0);
        expect(o.last.value, depth);
        expect(i.last.value, 0.0);
        expect(o[1].tMs, i[1].tMs);
        expect(o.last.tMs, i.last.tMs);
        expect(o.last.tMs, lessThanOrEqualTo(overlap + 0.1), reason: '$p');
        final width = o.last.tMs - o[1].tMs;
        if (p.type == MixType.beat) {
          // One beat of the shared tempo curve: between the two songs' own.
          final a = 60000.0 / out!.bpm;
          final b = 60000.0 / TransitionPlanner.alignTempoOctave(out.bpm, r.request.incoming!.bpm);
          expect(width, inInclusiveRange(math.min(a, b) - 1, math.max(a, b) + 1), reason: 'one beat: $p');
          // Complete on a bar line of the outgoing song.
          final at = p.takeoverMs + consumed(p.outRate, o.last.tMs);
          expect(out.downbeatsMs.any((d) => (d - at).abs() <= 3), isTrue, reason: '$p');
        }
        // Never both low bands within 6 dB of full at once outside the swap.
        for (var k = 0; k <= 100; k++) {
          final t = overlap * k / 100;
          if (t > o[1].tMs && t < o.last.tMs) continue;
          final lowOut = p.outLowDb.valueAt(t);
          final lowIn = p.inLowDb.valueAt(t);
          expect(lowOut < -6 || lowIn < -6, isTrue, reason: '$p at $t');
        }
      }
    });

    test('album pairs are gapless whatever the analysis says', () {
      for (final r in sweep().take(60)) {
        final album = fixtureRequest(
          albumSequential: true,
          outgoing: r.request.outgoing,
          incoming: r.request.incoming,
        );
        final p = MixPlanner.plan(album)!;
        expect(p.type, MixType.gapless);
        expect(p.mixMs, 0);
        expect(p.takeoverMs, 200000);
      }
      // Unless the listener asked for album crossfades.
      final crossed = MixPlanner.plan(fixtureRequest(
        albumSequential: true,
        crossfadeAlbums: true,
        outgoing: outgoingSong(),
        incoming: incomingSong(),
      ))!;
      expect(crossed.type, MixType.beat);
    });

    test('a beat-matched plan is never mid-song and never past the music', () {
      for (final r in sweep()) {
        final p = MixPlanner.plan(r)!;
        if (p.type == MixType.gapless) continue;
        expect(p.takeoverMs, greaterThanOrEqualTo((200000 * 0.3).floor()), reason: '$p');
        expect(p.outEndMs!, lessThanOrEqualTo(197000 + 10), reason: '$p');
      }
    });

    test('a level difference is released to unity at the end of the mix', () {
      final p = MixPlanner.plan(fixtureRequest(
        outgoing: outgoingSong(lufs: -14),
        incoming: incomingSong(lufs: -20),
      ))!;
      expect(p.levelDb, 3.0, reason: 'v4 caps the boost at 3 dB');
      final end = p.inGain.points.last;
      expect(end.curve, MixCurve.exp);
      // static level (+3 dB) x envelope = 0 dB at the end.
      expect(math.pow(10, p.levelDb / 20) * end.value, closeTo(1.0, 1e-4));
      expect(end.tMs, p.outGain.endMs + MixPlanner.levelReleaseMs);
      // Inside the dead band nothing is done.
      final close = MixPlanner.plan(fixtureRequest(
        outgoing: outgoingSong(lufs: -14),
        incoming: incomingSong(lufs: -15),
      ))!;
      expect(close.levelDb, 0.0);
      expect(close.inGain.endMs, close.outGain.endMs, reason: 'no release point inside the dead band');
    });
  });
}
