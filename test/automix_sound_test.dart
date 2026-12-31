import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// How a mix sounds (docs/PLAN-automix-v4.md, "Sound"): confidence, entry, voices, length, bass, echo.

MixPlan _plan(TrackAnalysis out, TrackAnalysis inc, {MixLength? length}) => MixPlanner.plan(MixPlanRequest(
      outId: 'a',
      inId: 'b',
      inFile: '/music/b.m4a',
      request: PlanRequest(
        durationMs: 200000,
        nextDurationMs: 200000,
        style: TransitionStyle.automix,
        crossfadeMs: 6000,
        matchTempo: true,
        mixLength: length,
        outgoing: out,
        incoming: inc,
      ),
    ))!;

int _overlap(MixPlan p) => p.outEndMs! - p.takeoverMs;

/// A curve of [seconds] seconds, voiced in [fromS, toS).
List<int> _voice(int fromS, [int toS = 200, int seconds = 200]) =>
    [for (var s = 0; s < seconds; s++) s >= fromS && s < toS ? 80 : 0];

TrackAnalysis _in({
  double bpm = 120,
  double confidence = 0.9,
  double? lufs,
  List<double>? levels,
  List<int> vocal = const <int>[],
  String key = '',
}) =>
    fixtureAnalysis('b', bpm: bpm, confidence: confidence, lufs: lufs, levelsLufs: levels, vocal: vocal, key: key);

void main() {
  group('confidence', () {
    for (final c in <(double, double)>[(0.2, 0.9), (0.9, 0.2)]) {
      test('${c.$1}/${c.$2}: a short X, on no bar line, with no echo', () {
        final p = _plan(
          outgoingSong(confidence: c.$1, lufs: -14),
          incomingSong(bpm: 120, confidence: c.$2, lufs: -14),
        );
        expect(p.type, MixType.crossfade);
        expect(_overlap(p), lessThanOrEqualTo(8000));
        expect(p.takeoverMs, 197000 - _overlap(p), reason: 'the end of the music, not a bar line');
        expect(p.cueMs, 1200, reason: 'the first sound, not the bar line after it');
        expect(p.echoMs, 0);
        expect(p.outEcho.isEmpty, isTrue);
      });
    }

    test('0.30 to 0.55: F only with music measured on both sides', () {
      expect(_plan(outgoingSong(confidence: 0.4), _in()).type, MixType.crossfade);
      expect(_plan(outgoingSong(confidence: 0.4, lufs: -14), _in()).type, MixType.crossfade);
      expect(_plan(outgoingSong(confidence: 0.4, lufs: -14), _in(lufs: -14)).type, MixType.filter);
    });

    test('no ride when the incoming curve covers only part of its window', () {
      MixPlan p(List<int> inVocal) => _plan(
            outgoingSong(key: '8A', vocal: _voice(0)),
            _in(key: '9A', vocal: inVocal),
            length: MixLength.balanced,
          );
      expect(MixPlanner.isVocalRide(p(_voice(200))), isTrue);
      // 10 s measured: 2 s of the second half (8-16 s).
      expect(MixPlanner.isVocalRide(p(_voice(200, 200, 10))), isFalse);
    });

    test('unknown keys: nothing above 16 s', () {
      TrackAnalysis out(String key) => outgoingSong(mixOutMs: 164000, key: key);
      TrackAnalysis inc(String key) => _in(vocal: _voice(32), key: key);
      expect(_overlap(_plan(out('8A'), inc('8A'))), greaterThan(16000));
      expect(_overlap(_plan(out(''), inc(''))), lessThanOrEqualTo(16500));
      expect(_overlap(_plan(out('8A'), inc(''))), lessThanOrEqualTo(16500));
    });
  });
}
