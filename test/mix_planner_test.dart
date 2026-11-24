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
/// plays. Twenty-four fixture pairs pin its output (type, where the takeover is, the
/// overlap, the bass swap, the tempo glide, the level balance); the rest are properties that
/// must hold for every pair: B never below 0.55 grid confidence, G for album pairs, every
/// plan valid and small, equal power, the swap one beat wide, the glide no steeper than
/// 0.75 %/beat. The goldens were read against hand calculations (see the comments).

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
  group('goldens: twenty-four fixture pairs', () {
    // name, request, expected summary.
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
        // Changed by AM4-B: AutoMix never reads the 6 s slider, its length is the Mix length
        // (Balanced: 10 s), so this is no longer the same crossfade as the line above.
        'automix with no analysis: the Mix length (10 s), not the slider',
        fixtureRequest(),
        'X take=189750 cue=0 outEnd=199750 mix=10000 swap=6000.0 rate=1.0 glide=- level=0.0 handoff=5000'
      ),
      (
        // Changed by AM4-B (was X, 7 s over the outro): no beats and music at the join is F, 8 s
        // without a grid, 197000 - 8000 = 189000, incoming at its first sound.
        'no beats: F, 8 s, incoming at its first sound',
        fixtureRequest(
            outgoing: outgoingSong(bpm: 0, confidence: 0),
            incoming: incomingSong(bpm: 0, confidence: 0)),
        'F take=189000 cue=1200 outEnd=197000 mix=8000 swap=4000.0 rate=1.0 glide=- level=0.0 handoff=4000'
      ),
      (
        // contentEnd 197000, overlap 16 beats = 8000, latest start 189000. 8-bar phrases (16 s)
        // from 0: 176000 is 13 s early (> 12 s), so the 4-bar boundary 184000 (5 s early).
        // Incoming: first bar line after 1200 ms of a 126 BPM grid from 1000 ms = 2905.
        // Swap: bar nearest 0.65 * 8000 = 5200 -> 3 bars = 6000. Glide starts where cos
        // falls to -10 dB (0.795 * 8000 = 6361) and takes 6.35 beats = 3173 ms.
        'B 120 -> 126: 4-bar start, bass swap on bar 3, glide past the overlap',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong()),
        'B take=184000 cue=2905 outEnd=192000 mix=9535 swap=6000.0 rate=0.9524 glide=6361.3-9534.6 level=0.0 handoff=4000'
      ),
      (
        'B 120 -> 120: no stretch, no glide',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 120)),
        'B take=184000 cue=3000 outEnd=192000 mix=8000 swap=6000.0 rate=1.0 glide=- level=0.0 handoff=4000'
      ),
      (
        // 1875 ms bars; 180000 = bar 96 = an 8-bar boundary, 9.5 s before the latest start.
        'B 128 -> 124: speeding up by 3.2 %, 8-bar start',
        fixtureRequest(outgoing: outgoingSong(bpm: 128), incoming: incomingSong(bpm: 124)),
        'B take=180000 cue=2935 outEnd=187500 mix=7983 swap=5625.0 rate=1.0323 glide=5963.8-7982.6 level=0.0 handoff=3750'
      ),
      (
        'tempo gap 100 -> 112 (r = 0.893) is outside 0.926-1.08: F, 12 beats = 7.2 s, bar-snapped',
        fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: incomingSong(bpm: 112)),
        'F take=189600 cue=3143 outEnd=196800 mix=7200 swap=3600.0 rate=1.0 glide=- level=0.0 handoff=3600'
      ),
      (
        // r = 1.15 is over the 1.12 window even though a 200 BPM glide would still fit in 8 s.
        'r = 1.15 at 200 BPM is outside the window: F, 12 beats = 3.6 s clamped to 6 s',
        fixtureRequest(outgoing: outgoingSong(bpm: 200), incoming: incomingSong(bpm: 200 / 1.15)),
        'F take=190800 cue=2380 outEnd=196800 mix=6000 swap=3000.0 rate=1.0 glide=- level=0.0 handoff=3000'
      ),
      (
        'tempo gap 120 -> 132 (r = 0.909): F, 12 beats = 6 s',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 132)),
        'F take=190000 cue=2818 outEnd=196000 mix=6000 swap=3000.0 rate=1.0 glide=- level=0.0 handoff=3000'
      ),
      (
        // r = 1.111, more than 7 % off: 8 beats = 4 s, the minimum. 8-bar start 192000.
        // The glide of 14.8 beats runs 6.6 s past the overlap (limit 8 s).
        '120 -> 108 (r = 1.111) is outside 0.926-1.08 now (it was a B at +11 %): F',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(bpm: 108)),
        'F take=190000 cue=3222 outEnd=196000 mix=6000 swap=3000.0 rate=1.0 glide=- level=0.0 handoff=3000'
      ),
      (
        'outgoing grid confidence 0.5: never beat-matched, F instead',
        fixtureRequest(outgoing: outgoingSong(confidence: 0.5), incoming: incomingSong()),
        'F take=190000 cue=2905 outEnd=196000 mix=6000 swap=3000.0 rate=1.0 glide=- level=0.0 handoff=3000'
      ),
      (
        'incoming grid confidence 0.54: never beat-matched, F instead',
        fixtureRequest(outgoing: outgoingSong(), incoming: incomingSong(confidence: 0.54)),
        'F take=190000 cue=2905 outEnd=196000 mix=6000 swap=3000.0 rate=1.0 glide=- level=0.0 handoff=3000'
      ),
      (
        'matching tempo is off and the songs are 5 % apart: F (both at their own tempo)',
        fixtureRequest(matchTempo: false, outgoing: outgoingSong(), incoming: incomingSong()),
        'F take=190000 cue=2905 outEnd=196000 mix=6000 swap=3000.0 rate=1.0 glide=- level=0.0 handoff=3000'
      ),
      (
        'half time counts as the same tempo: 126 -> 63 needs no stretch',
        fixtureRequest(outgoing: outgoingSong(bpm: 126), incoming: incomingSong(bpm: 63)),
        'B take=182857 cue=4810 outEnd=190476 mix=7619 swap=5714.3 rate=1.0 glide=- level=0.0 handoff=3810'
      ),
      (
        'B 90 -> 95: slow songs get a long overlap (16 beats = 10.7 s)',
        fixtureRequest(outgoing: outgoingSong(bpm: 90), incoming: incomingSong(bpm: 95)),
        'B take=181333 cue=3526 outEnd=192000 mix=13157 swap=8000.0 rate=0.9474 glide=8481.8-13157.4 level=0.0 handoff=5333'
      ),
      (
        'B 180 -> 186: fast songs a short one (5.3 s)',
        fixtureRequest(outgoing: outgoingSong(bpm: 180), incoming: incomingSong(bpm: 186)),
        'B take=181333 cue=2290 outEnd=186666 mix=5677 swap=4000.0 rate=0.9677 glide=4240.9-5676.5 level=0.0 handoff=2667'
      ),
      (
        'B 200 -> 204: 16 beats = 4.8 s, still over the 4 s floor',
        fixtureRequest(outgoing: outgoingSong(bpm: 200), incoming: incomingSong(bpm: 204)),
        'B take=192000 cue=2176 outEnd=196800 mix=4800 swap=3600.0 rate=0.9804 glide=3816.8-4600.8 level=0.0 handoff=2400'
      ),
      (
        'F starts on a bar line when the grid is only half trusted (0.4)',
        fixtureRequest(
            outgoing: outgoingSong(confidence: 0.4), incoming: incomingSong(confidence: 0.4)),
        'F take=190000 cue=2905 outEnd=196000 mix=6000 swap=3000.0 rate=1.0 glide=- level=0.0 handoff=3000'
      ),
      (
        // -14 LUFS into -20 LUFS: the incoming is boosted 6 dB and released over 8 s.
        'B with a quieter incoming song: +6 dB, released over 8 s',
        fixtureRequest(outgoing: outgoingSong(lufs: -14), incoming: incomingSong(lufs: -20)),
        'B take=184000 cue=2905 outEnd=192000 mix=16000 swap=6000.0 rate=0.9524 glide=6361.3-9534.6 level=6.0 handoff=4000'
      ),
      (
        'B with a louder incoming song: -8 dB, released over 8 s',
        fixtureRequest(outgoing: outgoingSong(lufs: -20), incoming: incomingSong(lufs: -12)),
        'B take=184000 cue=2905 outEnd=192000 mix=16000 swap=6000.0 rate=0.9524 glide=6361.3-9534.6 level=-8.0 handoff=4000'
      ),
      (
        // 60 -> 55.8 BPM (r = 1.075, inside the window): 8 beats = 8 s and a glide of 10 beats
        // (10 s) that starts at 6.4 s would end 8.4 s past the overlap (limit 8 s). F: 12 beats of
        // 60 BPM = 12 s, bar line 184000.
        'a glide that would overrun by more than 8 s is not beat-matched',
        fixtureRequest(outgoing: outgoingSong(bpm: 60), incoming: incomingSong(bpm: 55.8)),
        'F take=184000 cue=5301 outEnd=196000 mix=12000 swap=6000.0 rate=1.0 glide=- level=0.0 handoff=6000'
      ),
      (
        // Grid starts at 700 ms: 8-bar boundaries are 700 + 16000k, the latest 176700 is
        // 12.3 s early, so the 4-bar boundary 184700.
        'B on a grid that does not start at zero: phrases count from the first bar',
        fixtureRequest(outgoing: outgoingSong(firstBeatMs: 700), incoming: incomingSong()),
        'B take=184700 cue=2905 outEnd=192700 mix=9535 swap=6000.0 rate=0.9524 glide=6361.3-9534.6 level=0.0 handoff=4000'
      ),
    ];

    for (final c in cases) {
      test(c.$1, () {
        expect(_summary(MixPlanner.plan(c.$2)), c.$3);
      });
    }
    test('there are twenty-four of them', () => expect(cases.length, 24));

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

    test('tempos too far apart, tempo matching off, a glide that overruns', () {
      expect(why(fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: incomingSong(bpm: 112))),
          'tempo_ratio 0.89');
      expect(why(fixtureRequest(matchTempo: false, outgoing: outgoingSong(), incoming: incomingSong())),
          'tempo_match_off 0.95');
      expect(why(fixtureRequest(outgoing: outgoingSong(bpm: 60), incoming: incomingSong(bpm: 55.8))),
          'glide_overrun');
      expect(why(fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: incomingSong(bpm: 89.3))),
          'tempo_ratio 1.12', reason: 'beyond +-8 % it is the tempo that refuses');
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

    test('B only inside the 0.926-1.08 tempo window (+-8 %), overlap 4-16 s, glide <= 0.75 %/beat', () {
      for (final r in sweep()) {
        final p = MixPlanner.plan(r)!;
        if (p.type != MixType.beat) continue;
        final out = r.request.outgoing!;
        final inc = r.request.incoming!;
        final rate = out.bpm / TransitionPlanner.alignTempoOctave(out.bpm, inc.bpm);
        expect(rate, inInclusiveRange(0.926, 1.08), reason: '$p');
        final overlap = p.outGain.endMs;
        expect(overlap, inInclusiveRange(4000, 16000), reason: '$p');
        // Phrase alignment: the takeover is a bar line of the outgoing grid.
        expect(out.downbeatsMs, contains(p.takeoverMs), reason: '$p');
        // The glide.
        if (p.inRate.isNotEmpty) {
          final pts = p.inRate.points;
          expect(pts.first.value, closeTo(rate, 1e-4));
          expect(pts.last.value, 1.0);
          final beatMs = 60000.0 / out.bpm;
          final perBeat = (pts.last.value - pts[1].value).abs() /
              ((pts.last.tMs - pts[1].tMs) / beatMs);
          expect(perBeat, lessThanOrEqualTo(0.0075 + 1e-4), reason: '$p');
          // It starts once the outgoing song is 10 dB down.
          expect(p.outGain.valueAt(pts[1].tMs), closeTo(math.pow(10, -10 / 20), 0.01), reason: '$p');
          expect(pts.last.tMs - overlap, lessThanOrEqualTo(8000), reason: '$p');
        }
      }
    });

    test('gains are equal power: out^2 + in^2 stays within 0.5 % of 1', () {
      for (final r in sweep().take(120)) {
        final p = MixPlanner.plan(r)!;
        final overlap = p.outGain.endMs;
        for (var i = 0; i <= 200; i++) {
          final t = overlap * i / 200;
          final o = p.outGain.valueAt(t);
          final n = p.inGain.valueAt(t);
          expect(o * o + n * n, closeTo(1.0, 0.005), reason: '$p at $t');
        }
      }
    });

    test('the bass swap: incoming starts shelved, one low band at a time, one beat wide', () {
      for (final r in sweep()) {
        final p = MixPlanner.plan(r)!;
        if (p.type == MixType.gapless) continue;
        final depth = switch (p.type) {
          MixType.beat => -18.0,
          MixType.filter => -30.0,
          _ => -12.0,
        };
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
          expect(width, closeTo(60000.0 / out!.bpm, 0.1), reason: 'one beat: $p');
          // On a bar line of the outgoing grid.
          final barMs = 4 * 60000.0 / out.bpm;
          final bars = o[1].tMs / barMs;
          expect((bars - bars.round()).abs() * barMs, lessThan(0.2), reason: '$p');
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
      expect(p.levelDb, 6.0);
      final end = p.inGain.points.last;
      expect(end.curve, MixCurve.exp);
      // static level (+6 dB) x envelope = 0 dB at the end.
      expect(math.pow(10, p.levelDb / 20) * end.value, closeTo(1.0, 1e-4));
      expect(end.tMs, p.outGain.endMs + MixPlanner.levelReleaseMs);
      // Inside the dead band nothing is done.
      final close = MixPlanner.plan(fixtureRequest(
        outgoing: outgoingSong(lufs: -14),
        incoming: incomingSong(lufs: -15),
      ))!;
      expect(close.levelDb, 0.0);
      expect(close.mixMs, lessThan(10000));
    });
  });
}
