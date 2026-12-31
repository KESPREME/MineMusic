import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// AM2: THE MIX STARTS WHERE A DJ WOULD LEAVE THE SONG, NOT AT ITS VERY END.
///
/// The analysis carries `mixOutMs` (see audio_analyzer_mix_cue_test.dart). Both planners
/// begin the overlap there when it is earlier than the phrase-aligned start and let it run for
/// the chosen length (Quick / Balanced / Long: 4 / 8 / 16 bars since AM5-B), pulled back only when
/// the overlap would run past the last audible moment or the cue would skip more than
/// min(35 %, 45 s) of the outgoing song. Every fixture song here is the standing one of
/// mix_planner_fixtures.dart: 200 s long, music until 197 s, an outro from 190 s, and a mix-out
/// cue at 170 s (an 85th bar line at 120 BPM).

const int _mixOut = 170000;

/// Seconds of loudness for a 200 s song: [body] dB up to [quietFromS], [quiet] after it.
List<double> _levels(double body, int quietFromS, double quiet) =>
    [for (var s = 0; s < 200; s++) s < quietFromS ? body : quiet];

/// The same, with a quiet stretch at the head (an intro) of [introS] seconds.
List<double> _introLevels(double body, int introS, double intro) =>
    [for (var s = 0; s < 200; s++) s < introS ? intro : body];

String _summary(MixPlan? p) {
  if (p == null) return 'null';
  final swapAt = p.outLowDb.isEmpty ? '-' : p.outLowDb.points[1].tMs.toString();
  return '${p.type.code} take=${p.takeoverMs} cue=${p.cueMs} outEnd=${p.outEndMs} '
      'mix=${p.mixMs} swap=$swapAt level=${p.levelDb} handoff=${p.handoffMs}';
}

/// A pair whose outgoing song has an outro cue, with a trusted grid on both sides.
MixPlanRequest _beatPair({MixLength length = MixLength.balanced, bool early = true}) =>
    fixtureRequest(
      mixLength: length,
      mixEarly: early,
      outgoing: outgoingSong(mixOutMs: _mixOut),
      incoming: incomingSong(bpm: 120),
    );

/// No grid at all: a smart crossfade. F (the filter blend) takes every pair that has music at the
/// join, so the outgoing song's analysis here has a quiet bed from 170 s, 16 dB under it (unless
/// [outLevels] says otherwise): nothing to filter, hence X. (A silent tail did this before v4; a
/// mix now ends before one.)
MixPlanRequest _plainPair({
  MixLength length = MixLength.balanced,
  bool early = true,
  int mixOutMs = _mixOut,
  int mixInMs = 0,
  List<double>? outLevels,
  List<double>? inLevels,
}) =>
    fixtureRequest(
      mixLength: length,
      mixEarly: early,
      outgoing: outgoingSong(
          bpm: 0,
          confidence: 0,
          mixOutMs: mixOutMs,
          lufs: -14,
          levelsLufs: outLevels ?? _levels(-14, 170, -30)),
      incoming: incomingSong(
          bpm: 0,
          confidence: 0,
          mixInMs: mixInMs,
          lufs: inLevels == null ? null : -14,
          levelsLufs: inLevels),
    );

void main() {
  group('MixPlanner: B (beat-matched) starts at the mix-out cue', () {
    // v4: swap= is where the one-beat bass ramp starts; it completes at handoff=. The exit is
    // scored, so the cue (170 s, bar 85, no phrase) loses to bar 84 (168 s): a 4-bar phrase
    // within a bar of the cue.
    final cases = <(String, MixPlanRequest, String)>[
      (
        // 120 -> 120, Balanced: 8 bars = 16 s. The cue is bar line 85, 6 s before the 8-bar
        // phrase start (176000), so that is the start (the 16 s are kept; the outgoing song's last
        // 11 s are skipped, inside the 45 s cap). Swap: bar nearest 0.55 * 16 s = 4 bars.
        'Balanced: 8 bars from the cue',
        _beatPair(),
        'B take=168000 cue=3000 outEnd=184000 mix=16000 swap=7920.0 level=0.0 handoff=8000'
      ),
      (
        'Quick: 4 bars = 8 s',
        _beatPair(length: MixLength.quick),
        'B take=168000 cue=3000 outEnd=176000 mix=8000 swap=3920.0 level=0.0 handoff=4000'
      ),
      (
        // Long needs both sides instrumental enough, and nothing here is measured: Balanced.
        'Long with no loudness to say the songs are instrumental: Balanced',
        _beatPair(length: MixLength.long),
        'B take=168000 cue=3000 outEnd=184000 mix=16000 swap=7920.0 level=0.0 handoff=8000'
      ),
      (
        // The cue is 192 s: 192 + 16 passes the last audible moment (197 s), so the cue is not
        // used and the mix is not shortened: the phrase start (176 s), not a start 3 s from the end.
        'a cue too close to the end gives the phrase placement, not a shorter mix',
        fixtureRequest(
          outgoing: outgoingSong(mixOutMs: 192000),
          incoming: incomingSong(bpm: 120),
        ),
        'B take=176000 cue=3000 outEnd=192000 mix=16000 swap=7920.0 level=0.0 handoff=8000'
      ),
      (
        'mixEarly off (analysis too late to use) is the phrase placement',
        _beatPair(early: false),
        'B take=176000 cue=3000 outEnd=192000 mix=16000 swap=7920.0 level=0.0 handoff=8000'
      ),
      (
        // v4: the 8-bar phrase at 176 s (13 s skipped) scores over the 4-bar one at 184 s.
        'a song without a cue still gets the chosen length, ending on a bar line at its last audible moment',
        fixtureRequest(
          mixLength: MixLength.quick,
          outgoing: outgoingSong(),
          incoming: incomingSong(bpm: 120),
        ),
        'B take=176000 cue=3000 outEnd=184000 mix=8000 swap=3920.0 level=0.0 handoff=4000'
      ),
    ];
    for (final c in cases) {
      test(c.$1, () => expect(_summary(MixPlanner.plan(c.$2)), c.$3));
    }

    test('Long: 64 beats = 32 s when the outro and the intro are both quiet', () {
      // The outgoing song's last 30 s sit 6 dB under its body, the incoming one's first 20 s
      // 6 dB under its own: no lead vocal on either side of the join.
      final r = fixtureRequest(
        mixLength: MixLength.long,
        outgoing: outgoingSong(
            mixOutMs: _mixOut, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
        incoming: incomingSong(
            bpm: 120, lufs: -14, levelsLufs: _introLevels(-14, 20, -20)),
      );
      // 160 s is the 8-bar boundary under the latest start (165 s); the cue (170 s) is later, so
      // it does not shorten the mix. The 8 s level release (-2.2 dB) follows the overlap.
      expect(_summary(MixPlanner.plan(r)),
          'B take=160000 cue=3000 outEnd=192000 mix=36000 swap=15920.0 level=0.0 handoff=16000');
    });

    test('Long falls back to Balanced when the incoming song opens at full voice', () {
      final r = fixtureRequest(
        mixLength: MixLength.long,
        outgoing: outgoingSong(
            mixOutMs: _mixOut, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
        incoming: incomingSong(bpm: 120, lufs: -14, levelsLufs: _levels(-14, 999, -14)),
      );
      final p = MixPlanner.plan(r)!;
      expect(p.outEndMs! - p.takeoverMs, 16000,
          reason: 'Balanced, 8 bars; mixMs also counts the level release after it');
    });
  });

  group('MixPlanner: X (smart crossfade) starts at the mix-out cue', () {
    // v4: an AutoMix X swaps in the middle (it was 0.6), over 500 ms without a tempo.
    final cases = <(String, MixPlanRequest, String)>[
      (
        // No grid: Balanced is 12-24 s, the middle, 18 s. Before AM5-B: 10 s (8-12 s).
        'Balanced, no grid: 18 s from the cue',
        _plainPair(),
        'X take=170000 cue=1200 outEnd=188000 mix=18000 swap=8920.0 level=0.0 handoff=9000'
      ),
      (
        'Quick, no grid: 8 s (the middle of 6-10 s)',
        _plainPair(length: MixLength.quick),
        'X take=170000 cue=1200 outEnd=178000 mix=8000 swap=3920.0 level=0.0 handoff=4000'
      ),
      (
        'Long, no grid and nothing known about the voice: Balanced',
        _plainPair(length: MixLength.long),
        'X take=170000 cue=1200 outEnd=188000 mix=18000 swap=8920.0 level=0.0 handoff=9000'
      ),
      (
        'a cue so late that the overlap would pass the music: it ends at the last audible ms',
        _plainPair(mixOutMs: 192000),
        'X take=179000 cue=1200 outEnd=197000 mix=18000 swap=8920.0 level=0.0 handoff=9000'
      ),
      (
        // Before AM4-B the fade here was the outro's own length (190 s -> 197 s = 7 s); the
        // length is the Mix length (10 s, 18 s since AM5-B) whether or not the song has a cue.
        'mixEarly off: the Mix length, ending at the last audible ms (18 s)',
        _plainPair(early: false),
        'X take=179000 cue=1200 outEnd=197000 mix=18000 swap=8920.0 level=0.0 handoff=9000'
      ),
      (
        'the incoming song enters at its mix-in cue when the analysis has one',
        _plainPair(mixInMs: 2500),
        'X take=170000 cue=2500 outEnd=188000 mix=18000 swap=8920.0 level=0.0 handoff=9000'
      ),
    ];
    for (final c in cases) {
      test(c.$1, () => expect(_summary(MixPlanner.plan(c.$2)), c.$3));
    }

    test('F takes the same placement when the outgoing song still has music at the join', () {
      // A grid trusted only to 0.4: the filter blend, 8 bars of 120 BPM = 16 s from the cue's
      // bar line (it was 6 s before AM5-B, an 8 s X before AM4-B).
      final r = fixtureRequest(
        outgoing: outgoingSong(confidence: 0.4, mixOutMs: _mixOut, lufs: -14),
        incoming: incomingSong(confidence: 0.4, lufs: -14),
      );
      // v4: bar 84 as above; mix= includes the echo tail, 8 beats of the incoming 126 BPM.
      expect(_summary(MixPlanner.plan(r)),
          'F take=168000 cue=2905 outEnd=184000 mix=19810 swap=7920.0 level=0.0 handoff=8000');
    });

    test('Long: 30 s when the outro and the intro are both quiet', () {
      // Both ends sit 16 dB under their songs' body: bare enough for Long, too quiet for F. The
      // overlap (30 s, the middle of 20-40 s) starts at 167 s, before the cue, so the quiet
      // stretch has to cover it: it starts at 160 s.
      final r = _plainPair(
        length: MixLength.long,
        outLevels: _levels(-14, 160, -30),
        inLevels: _introLevels(-14, 40, -30),
      );
      expect(_summary(MixPlanner.plan(r)),
          'X take=167000 cue=1200 outEnd=197000 mix=30000 swap=14920.0 level=0.0 handoff=15000');
    });
  });

  group('invariants for every length and cue', () {
    for (final length in MixLength.values) {
      for (final cue in <int>[0, 120000, 160000, 170000, 185000, 190000, 193000, 196000]) {
        for (final beats in <bool>[false, true]) {
          test('${length.name}, cue $cue, ${beats ? 'grid' : 'no grid'}', () {
            final r = fixtureRequest(
              mixLength: length,
              outgoing: beats
                  ? outgoingSong(mixOutMs: cue)
                  : outgoingSong(bpm: 0, confidence: 0, mixOutMs: cue),
              incoming: beats ? incomingSong(bpm: 120) : incomingSong(bpm: 0, confidence: 0),
            );
            final p = MixPlanner.plan(r)!;
            // The mix is never after the music, never in the first third, and hands off in
            // the middle of what is heard.
            expect(p.outEndMs!, lessThanOrEqualTo(197000));
            expect(p.takeoverMs, greaterThanOrEqualTo(200000 * 0.3));
            expect(p.handoffMs * 2, closeTo(p.outEndMs! - p.takeoverMs, 1));
            // The outgoing song is faded to nothing by the end of the overlap (what is left of it
            // after that is never heard alone), and the incoming one is at full level.
            expect(p.outGain.points.last.value, 0);
            expect(p.inGain.points.firstWhere((q) => q.tMs >= p.outEndMs! - p.takeoverMs).value, 1);
            // The outgoing song's rest after the overlap (never heard) is at most 45 s.
            expect(197000 - p.outEndMs!, lessThanOrEqualTo(45000));
            // A cue is honoured when it is earlier than the phrase start, leaves room for the
            // overlap and would skip no more than min(35 %, 45 s) of the rest (to the bar line at
            // or before it, with a grid); a cue within 3 s of the end is not a cue at all. A cue
            // later than the phrase start never moves the mix later.
            final overlap = p.outEndMs! - p.takeoverMs;
            if (cue >= 200000 * 0.3 && cue < 194000 && cue + overlap <= 197000 && 197000 - (cue + overlap) <= 45000) {
              expect(p.takeoverMs, lessThanOrEqualTo(cue));
              if (p.takeoverMs > cue - 3000) {
                expect(p.takeoverMs, beats ? inInclusiveRange(cue - 3000, cue) : cue);
              }
            }
          });
        }
      }
    }
  });

  group('TransitionPlanner (the two-deck engine) reads the same cue', () {
    PlanRequest request({
      MixLength length = MixLength.balanced,
      bool early = true,
      TrackAnalysis? out,
      TrackAnalysis? inc,
      bool matchTempo = true,
    }) =>
        PlanRequest(
          durationMs: 200000,
          nextDurationMs: 200000,
          style: TransitionStyle.automix,
          crossfadeMs: 6000,
          matchTempo: matchTempo,
          mixLength: length,
          mixEarly: early,
          outgoing: out,
          incoming: inc,
        );

    test('smart: the fade starts at the cue and lasts the chosen length', () {
      final p = TransitionPlanner.plan(request(
        out: outgoingSong(bpm: 0, confidence: 0, mixOutMs: _mixOut),
        inc: incomingSong(bpm: 0, confidence: 0),
      ));
      expect(p.kind, PlanKind.smart);
      expect([p.startAtMs, p.endAtMs, p.cueMs], [170000, 188000, 1200]);
    });

    test('smart: Quick is 8 s, a late cue ends at the last audible moment', () {
      final quick = TransitionPlanner.plan(request(
        length: MixLength.quick,
        out: outgoingSong(bpm: 0, confidence: 0, mixOutMs: _mixOut),
        inc: incomingSong(bpm: 0, confidence: 0),
      ));
      expect(quick.fadeMs, 8000);
      final late = TransitionPlanner.plan(request(
        out: outgoingSong(bpm: 0, confidence: 0, mixOutMs: 192000),
        inc: incomingSong(bpm: 0, confidence: 0),
      ));
      expect([late.startAtMs, late.endAtMs], [179000, 197000]);
    });

    test('smart: without a cue, or with mixEarly off, the fade ends at the last audible moment', () {
      // Before AM4-B this was the outro's own length (7 s); the Mix length (10 s) until AM5-B,
      // now 18 s (the middle of Balanced's 12-24 s rails).
      for (final p in [
        TransitionPlanner.plan(request(
          out: outgoingSong(bpm: 0, confidence: 0),
          inc: incomingSong(bpm: 0, confidence: 0),
        )),
        TransitionPlanner.plan(request(
          early: false,
          out: outgoingSong(bpm: 0, confidence: 0, mixOutMs: _mixOut),
          inc: incomingSong(bpm: 0, confidence: 0),
        )),
      ]) {
        expect([p.startAtMs, p.endAtMs], [179000, 197000]);
      }
    });

    test('beat-matched: whole bars from the cue bar line', () {
      final p = TransitionPlanner.plan(request(
        out: outgoingSong(mixOutMs: _mixOut),
        inc: incomingSong(bpm: 121),
      ));
      expect(p.kind, PlanKind.beatmatched);
      expect(p.startAtMs, 170000);
      expect(p.fadeMs, 16000, reason: '32 beats of a 120 BPM song = 8 bars');
    });

    test('beat-matched: Long is 16 bars when both sides are quiet at the join', () {
      final p = TransitionPlanner.plan(request(
        length: MixLength.long,
        out: outgoingSong(mixOutMs: _mixOut, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
        inc: incomingSong(bpm: 121, lufs: -14, levelsLufs: _introLevels(-14, 20, -20)),
      ));
      expect([p.startAtMs, p.fadeMs], [160000, 32000]);
    });
  });

  group('how much earlier (the point of AM2)', () {
    int takeover(MixPlanRequest r) => MixPlanner.plan(r)!.takeoverMs;

    test('B 120 -> 120: 8 s earlier than the phrase start (the phrase at the cue)', () {
      expect(takeover(_beatPair(early: false)) - takeover(_beatPair()), 8000);
    });

    test('X without an outro rule: 9 s earlier (the fade is the Mix length, 18 s, not the outro)', () {
      expect(takeover(_plainPair(early: false)) - takeover(_plainPair()), 9000);
    });

    test('the overlap is longer than before, never shorter than 4 s', () {
      for (final length in MixLength.values) {
        final p = MixPlanner.plan(_plainPair(length: length))!;
        expect(p.outEndMs! - p.takeoverMs, greaterThanOrEqualTo(4000));
      }
    });

  });
}
