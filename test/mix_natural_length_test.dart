import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// AutoMix has no length setting: the pair decides. The outgoing song's outro and the incoming
/// one's intro are the room a mix has, and the shorter of the two sets its length.

List<int> _voiceFrom(int s) => [for (var i = 0; i < 200; i++) i >= s ? 80 : 0];

MixPlan _plan(TrackAnalysis out, TrackAnalysis inc) => MixPlanner.plan(MixPlanRequest(
      outId: 'a',
      inId: 'b',
      inFile: '/music/b.m4a',
      request: PlanRequest(
        durationMs: 200000,
        nextDurationMs: 200000,
        style: TransitionStyle.automix,
        crossfadeMs: 6000,
        matchTempo: true,
        outgoing: out,
        incoming: inc,
      ),
    ))!;

int _overlap(MixPlan p) => p.outEndMs! - p.takeoverMs;

void main() {
  group('naturalMs', () {
    test('is the shorter of the outro and the intro', () {
      expect(MixPlanner.naturalMs(outroMs: 24000, introMs: 12000), 12000);
      expect(MixPlanner.naturalMs(outroMs: 14000, introMs: 30000), 14000);
      expect(MixPlanner.naturalMs(outroMs: 14000), MixPlanner.oneBoundaryMaxMs, reason: 'one boundary');
    });
    test('stays between a short blend and half a minute', () {
      expect(MixPlanner.naturalMs(outroMs: 1000, introMs: 500), MixPlanner.naturalMinMs);
      expect(MixPlanner.naturalMs(outroMs: 90000, introMs: 60000), MixPlanner.naturalMaxMs);
    });
    test('a pair that says nothing gets the default', () {
      expect(MixPlanner.naturalMs(), MixPlanner.naturalDefaultMs);
    });
    test('clashing keys are held together for less', () {
      expect(MixPlanner.naturalMs(outroMs: 20000, keyClash: true), lessThan(20000));
    });
  });

  group('the plan', () {
    TrackAnalysis inc(int voice) =>
        fixtureAnalysis('b', bpm: 120, confidence: 0.9, vocal: _voiceFrom(voice), key: '8A');

    test('a long intro into a long outro mixes for longer than a song that sings at once', () {
      final out = outgoingSong(mixOutMs: 164000, key: '8A');
      final long = _overlap(_plan(out, inc(32)));
      final short = _overlap(_plan(out, inc(8)));
      expect(long, greaterThanOrEqualTo(24000));
      expect(short, lessThanOrEqualTo(16000));
      expect(short, lessThan(long));
    });

    test('a beat mix is whole bars', () {
      final p = _plan(outgoingSong(mixOutMs: 172000), inc(16));
      expect(p.type, MixType.beat);
      expect(_overlap(p) % 2000, 0, reason: '120 BPM: a bar is 2 s');
    });

    test('songs without a grid still get a length inside the rails', () {
      final p = _plan(outgoingSong(bpm: 0, confidence: 0), fixtureAnalysis('b'));
      expect(_overlap(p), inInclusiveRange(MixPlanner.naturalFloorMs, MixPlanner.naturalCeilingMs));
    });
  });
}
