import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/loudness.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// AM2: THE MIX STARTS WHERE A DJ WOULD LEAVE THE SONG, NOT AT ITS VERY END.
///
/// The analysis carries `mixOutMs` (see audio_analyzer_mix_cue_test.dart). Both planners now
/// begin the overlap there and let it run for the chosen length (Quick / Balanced / Long),
/// pulled back only when the overlap would run past the last audible moment. Every fixture
/// song here is the standing one of mix_planner_fixtures.dart: 200 s long, music until 197 s,
/// an outro from 190 s, and now a mix-out cue at 170 s (an 85th bar line at 120 BPM).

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
/// join, so the outgoing song's analysis here has a silent tail from 170 s (unless [outLevels] says
/// otherwise): nothing to filter, hence X.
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
          levelsLufs: outLevels ?? _levels(-14, 170, LoudnessProfile.silent)),
      incoming: incomingSong(
          bpm: 0,
          confidence: 0,
          mixInMs: mixInMs,
          lufs: inLevels == null ? null : -14,
          levelsLufs: inLevels),
    );

void main() {
  group('MixPlanner: B (beat-matched) starts at the mix-out cue', () {
    final cases = <(String, MixPlanRequest, String)>[
      (
        // 120 -> 120, Balanced: 16 beats = 8 s. The cue is bar line 85, so that is the start;
        // the old rule put it at 184000 (14 s later). Swap: bar nearest 0.65 * 8 s = 3 bars.
        'Balanced: 16 beats from the cue',
        _beatPair(),
        'B take=170000 cue=3000 outEnd=178000 mix=8000 swap=6000.0 level=0.0 handoff=4000'
      ),
      (
        'Quick: 8 beats = 4 s',
        _beatPair(length: MixLength.quick),
        'B take=170000 cue=3000 outEnd=174000 mix=4000 swap=2000.0 level=0.0 handoff=2000'
      ),
      (
        // Long needs both sides instrumental enough, and nothing here is measured: Balanced.
        'Long with no loudness to say the songs are instrumental: Balanced',
        _beatPair(length: MixLength.long),
        'B take=170000 cue=3000 outEnd=178000 mix=8000 swap=6000.0 level=0.0 handoff=4000'
      ),
      (
        // The cue is 192 s: 192 + 8 passes the last audible moment (197 s), so this is the old
        // placement (latest 4-bar line that fits), not a start 3 s from the end.
        'a cue too close to the end gives today\'s placement',
        fixtureRequest(
          outgoing: outgoingSong(mixOutMs: 192000),
          incoming: incomingSong(bpm: 120),
        ),
        'B take=184000 cue=3000 outEnd=192000 mix=8000 swap=6000.0 level=0.0 handoff=4000'
      ),
      (
        'mixEarly off (analysis too late to use) is today\'s placement',
        _beatPair(early: false),
        'B take=184000 cue=3000 outEnd=192000 mix=8000 swap=6000.0 level=0.0 handoff=4000'
      ),
      (
        'a song without a cue still gets the chosen length, ending at its last audible moment',
        fixtureRequest(
          mixLength: MixLength.quick,
          outgoing: outgoingSong(),
          incoming: incomingSong(bpm: 120),
        ),
        'B take=192000 cue=3000 outEnd=196000 mix=4000 swap=2000.0 level=0.0 handoff=2000'
      ),
    ];
    for (final c in cases) {
      test(c.$1, () => expect(_summary(MixPlanner.plan(c.$2)), c.$3));
    }

    test('Long: 32 beats = 16 s when the outro and the intro are both quiet', () {
      // The outgoing song's last 30 s sit 6 dB under its body, the incoming one's first 20 s
      // 6 dB under its own: no lead vocal on either side of the join.
      final r = fixtureRequest(
        mixLength: MixLength.long,
        outgoing: outgoingSong(
            mixOutMs: _mixOut, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
        incoming: incomingSong(
            bpm: 120, lufs: -14, levelsLufs: _introLevels(-14, 20, -20)),
      );
      expect(_summary(MixPlanner.plan(r)),
          'B take=170000 cue=3000 outEnd=186000 mix=16000 swap=10000.0 level=0.0 handoff=8000');
    });

    test('Long falls back to Balanced when the incoming song opens at full voice', () {
      final r = fixtureRequest(
        mixLength: MixLength.long,
        outgoing: outgoingSong(
            mixOutMs: _mixOut, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
        incoming: incomingSong(bpm: 120, lufs: -14, levelsLufs: _levels(-14, 999, -14)),
      );
      final p = MixPlanner.plan(r)!;
      expect(p.outEndMs! - p.takeoverMs, 8000,
          reason: 'the overlap; mixMs also counts the level release after it');
    });
  });

  group('MixPlanner: X (smart crossfade) starts at the mix-out cue', () {
    final cases = <(String, MixPlanRequest, String)>[
      (
        // No grid: Balanced is 8-12 s, the middle, 10 s. Before: take=190000 (the outro's own
        // length, ending at the last audible moment).
        'Balanced, no grid: 10 s from the cue',
        _plainPair(),
        'X take=170000 cue=1200 outEnd=180000 mix=10000 swap=6000.0 level=0.0 handoff=5000'
      ),
      (
        'Quick, no grid: 5 s',
        _plainPair(length: MixLength.quick),
        'X take=170000 cue=1200 outEnd=175000 mix=5000 swap=3000.0 level=0.0 handoff=2500'
      ),
      (
        'Long, no grid and nothing known about the voice: Balanced',
        _plainPair(length: MixLength.long),
        'X take=170000 cue=1200 outEnd=180000 mix=10000 swap=6000.0 level=0.0 handoff=5000'
      ),
      (
        'a cue so late that the overlap would pass the music: it ends at the last audible ms',
        _plainPair(mixOutMs: 192000),
        'X take=187000 cue=1200 outEnd=197000 mix=10000 swap=6000.0 level=0.0 handoff=5000'
      ),
      (
        // Before AM4-B the fade here was the outro's own length (190 s -> 197 s = 7 s); the
        // length is now the Mix length (10 s) whether or not the song has a cue.
        'mixEarly off: the Mix length, ending at the last audible ms (10 s)',
        _plainPair(early: false),
        'X take=187000 cue=1200 outEnd=197000 mix=10000 swap=6000.0 level=0.0 handoff=5000'
      ),
      (
        'the incoming song enters at its mix-in cue when the analysis has one',
        _plainPair(mixInMs: 2500),
        'X take=170000 cue=2500 outEnd=180000 mix=10000 swap=6000.0 level=0.0 handoff=5000'
      ),
    ];
    for (final c in cases) {
      test(c.$1, () => expect(_summary(MixPlanner.plan(c.$2)), c.$3));
    }

    test('F takes the same placement when the outgoing song still has music at the join', () {
      // A grid trusted only to 0.4: the filter blend, 12 beats of 120 BPM = 6 s from the cue's
      // bar line (it was an 8 s X of 16 beats before AM4-B).
      final r = fixtureRequest(
        outgoing: outgoingSong(confidence: 0.4, mixOutMs: _mixOut),
        incoming: incomingSong(confidence: 0.4),
      );
      expect(_summary(MixPlanner.plan(r)),
          'F take=170000 cue=2905 outEnd=176000 mix=6000 swap=3000.0 level=0.0 handoff=3000');
    });

    test('Long: 16 s when the outro and the intro are both quiet', () {
      // Both ends sit 21 dB under their songs' body: bare enough for Long, too quiet for F.
      final r = _plainPair(
        length: MixLength.long,
        outLevels: _levels(-14, 170, -35),
        inLevels: _introLevels(-14, 20, -35),
      );
      expect(_summary(MixPlanner.plan(r)),
          'X take=170000 cue=1200 outEnd=186000 mix=16000 swap=9600.0 level=0.0 handoff=8000');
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
            // A cue is honoured when it leaves room for the overlap (to the bar line at or
            // before it, with a grid), and one within 3 s of the end is not a cue at all.
            if (cue > 0 && cue < 194000 && cue + (p.outEndMs! - p.takeoverMs) <= 197000) {
              expect(p.takeoverMs, beats ? inInclusiveRange(cue - 3000, cue) : cue);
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
      expect([p.startAtMs, p.endAtMs, p.cueMs], [170000, 180000, 1200]);
    });

    test('smart: Quick is 5 s, a late cue ends at the last audible moment', () {
      final quick = TransitionPlanner.plan(request(
        length: MixLength.quick,
        out: outgoingSong(bpm: 0, confidence: 0, mixOutMs: _mixOut),
        inc: incomingSong(bpm: 0, confidence: 0),
      ));
      expect(quick.fadeMs, 5000);
      final late = TransitionPlanner.plan(request(
        out: outgoingSong(bpm: 0, confidence: 0, mixOutMs: 192000),
        inc: incomingSong(bpm: 0, confidence: 0),
      ));
      expect([late.startAtMs, late.endAtMs], [187000, 197000]);
    });

    test('smart: without a cue, or with mixEarly off, the fade ends at the last audible moment', () {
      // Before AM4-B this was the outro's own length (7 s); it is the Mix length now (10 s).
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
        expect([p.startAtMs, p.endAtMs], [187000, 197000]);
      }
    });

    test('beat-matched: whole bars from the cue bar line', () {
      final p = TransitionPlanner.plan(request(
        out: outgoingSong(mixOutMs: _mixOut),
        inc: incomingSong(bpm: 121),
      ));
      expect(p.kind, PlanKind.beatmatched);
      expect(p.startAtMs, 170000);
      expect(p.fadeMs, 8000, reason: '16 beats of a 120 BPM song = 4 bars');
    });

    test('beat-matched: Long is 8 bars when both sides are quiet at the join', () {
      final p = TransitionPlanner.plan(request(
        length: MixLength.long,
        out: outgoingSong(mixOutMs: _mixOut, lufs: -14, levelsLufs: _levels(-14, 170, -20)),
        inc: incomingSong(bpm: 121, lufs: -14, levelsLufs: _introLevels(-14, 20, -20)),
      ));
      expect([p.startAtMs, p.fadeMs], [170000, 16000]);
    });
  });

  group('how much earlier (the point of AM2)', () {
    int takeover(MixPlanRequest r) => MixPlanner.plan(r)!.takeoverMs;

    test('B 120 -> 120: 14 s earlier', () {
      expect(takeover(_beatPair(early: false)) - takeover(_beatPair()), 14000);
    });

    test('X without an outro rule: 17 s earlier (the fade is the Mix length, 10 s, not the outro)', () {
      expect(takeover(_plainPair(early: false)) - takeover(_plainPair()), 17000);
    });

    test('the overlap is longer than before, never shorter than 4 s', () {
      for (final length in MixLength.values) {
        final p = MixPlanner.plan(_plainPair(length: length))!;
        expect(p.outEndMs! - p.takeoverMs, greaterThanOrEqualTo(4000));
      }
    });

  });
}
