import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/mix_landmarks.dart';
import 'package:music_streaming_app/services/transition/mix_plan.dart';
import 'package:music_streaming_app/services/transition/native_mix_port.dart';
import 'package:music_streaming_app/services/transition/native_mixer.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

import 'mix_planner_fixtures.dart';

/// AutoMix v4 planner (docs/PLAN-automix-v4.md), one table per rule on built TrackAnalysis values.
/// Nothing here is listened to: these pin the plan's numbers, not how it sounds.

List<double> _levels(List<(int, double)> spans, {int seconds = 200}) => [
      for (var s = 0; s < seconds; s++) spans.lastWhere((e) => s >= e.$1).$2,
    ];

List<int> _voice(int fromS, [int toS = 200]) => [for (var s = 0; s < 200; s++) s >= fromS && s < toS ? 80 : 0];

/// A song whose bar lines are [downbeats]; four equal beats to the bar.
TrackAnalysis _grid(String id, double bpm, List<int> downbeats, {int durationMs = 200000}) => TrackAnalysis(
      trackId: id,
      durationMs: durationMs,
      bpm: bpm,
      beatConfidence: 0.9,
      downbeatsMs: downbeats,
      beatsMs: [
        for (var i = 0; i + 1 < downbeats.length; i++)
          for (var k = 0; k < 4; k++) downbeats[i] + k * (downbeats[i + 1] - downbeats[i]) ~/ 4,
      ],
    );

TrackAnalysis _in(double bpm, {List<int> vocal = const <int>[], List<double>? levels, double? lufs, String key = ''}) =>
    fixtureAnalysis('b', bpm: bpm, confidence: 0.9, vocal: vocal, levelsLufs: levels, lufs: lufs, key: key);

MixPlan _plan(MixPlanRequest r) => MixPlanner.plan(r)!;

/// Mix time the two songs are overlapped: the outgoing gain reaches 0 there.
double _d(MixPlan p) => p.outGain.endMs;

/// How much of a song a rate envelope consumes in [0, end] (1.0 when empty).
double _consumed(MixEnvelope rate, double end) {
  if (rate.isEmpty) return end;
  var sum = 0.0;
  const step = 1.0;
  for (var t = 0.0; t < end; t += step) {
    final dt = math.min(step, end - t);
    sum += rate.valueAt(t + dt / 2) * dt;
  }
  return sum;
}

bool _onBar(TrackAnalysis a, double ms) => a.downbeatsMs.any((d) => (d - ms).abs() <= 2);

List<(double, double)> _points(MixEnvelope e) => [for (final p in e.points) (p.tMs, p.value)];

void main() {
  group('landmarks: the incoming song\'s anchor', () {
    // 120 BPM from 0: a bar is 2 s.
    final rows = <(String, TrackAnalysis, int?)>[
      ('no vocal, no loudness', _in(120), null),
      ('first vocal at 26 s', _in(120, vocal: _voice(26)), 26000),
      ('a vocal onset is snapped to the nearest bar line', _in(120, vocal: _voice(27, 60)), 26000),
      ('a cold vocal start', _in(120, vocal: _voice(0)), null),
      ('singing from the second bar is a cold start too', _in(120, vocal: _voice(3)), null),
      ('a one-second blip is not an onset', _in(120, vocal: _voice(20, 21)), null),
      ('a vocal after 60 s is too late', _in(120, vocal: _voice(64)), null),
      (
        'an energy step at 24 s, on its own bar line (not a bar early)',
        _in(120, lufs: -14, levels: _levels([(0, -24), (24, -13)])),
        24000
      ),
      ('a step of under 4 dB is none', _in(120, lufs: -14, levels: _levels([(0, -17.5), (24, -14)])), null),
      ('a step that stays under the song\'s body is none', _in(120, lufs: -14, levels: _levels([(0, -30), (24, -20)])), null),
      ('full level from the first bar has no anchor', _in(120, lufs: -14, levels: _levels([(0, -14), (20, -24), (40, -13)])), null),
      (
        'the earlier of the two: the step',
        _in(120, lufs: -14, levels: _levels([(0, -24), (16, -13)]), vocal: _voice(30)),
        16000
      ),
      (
        'the earlier of the two: the voice',
        _in(120, lufs: -14, levels: _levels([(0, -24), (40, -13)]), vocal: _voice(30)),
        30000
      ),
    ];
    for (final c in rows) {
      test(c.$1, () => expect(MixLandmarks.anchorMs(c.$2), c.$3));
    }
  });

  group('the incoming cue', () {
    MixPlan at(TrackAnalysis inc, {MixLength length = MixLength.balanced, int nextMs = 200000}) =>
        _plan(fixtureRequest(mixLength: length, nextDurationMs: nextMs, outgoing: outgoingSong(), incoming: inc));

    test('the user\'s pair, 100 -> 93 BPM with B\'s vocal at 19 s: the vocal lands as A leaves, both edges on bars', () {
      final out = outgoingSong(bpm: 100);
      final inc = _in(93, vocal: _voice(19));
      final p = _plan(fixtureRequest(outgoing: out, incoming: inc));
      expect(p.type, MixType.beat);
      final end = p.cueMs + _consumed(p.inRate, _d(p));
      expect((end - 19000).abs(), lessThanOrEqualTo(4 * 60000 / 93), reason: 'the vocal within a bar of the end');
      expect(_onBar(out, p.takeoverMs.toDouble()), isTrue);
      expect(_onBar(out, p.outEndMs!.toDouble()), isTrue);
      expect(_onBar(inc, p.cueMs.toDouble()), isTrue);
      expect(_onBar(inc, end), isTrue);
    });

    test('a 26 s intro: the cue is one overlap before the voice', () {
      expect(at(_in(120, vocal: _voice(26))).cueMs, 10000);
    });

    test('a cold vocal start keeps the first bar', () {
      expect(at(_in(120, vocal: _voice(0))).cueMs, 0);
    });

    test('an anchor in the second half of the overlap keeps the first bar and the length', () {
      final p = at(_in(120, vocal: _voice(10)));
      expect(p.cueMs, 0);
      expect(p.outEndMs! - p.takeoverMs, 16000);
    });

    test('an anchor in the first half takes the next shorter length', () {
      final p = at(_in(120, vocal: _voice(6)));
      expect(p.cueMs, 0);
      expect(p.outEndMs! - p.takeoverMs, 8000);
    });

    test('a skip of more than a quarter of the song is no anchor', () {
      // 25 % of 90 s is 22.5 s; the cue for a vocal at 40 s would skip 24 s.
      final inc = fixtureAnalysis('b', durationMs: 90000, bpm: 120, confidence: 0.9, vocal: _voice(40, 80));
      expect(at(inc, nextMs: 90000).cueMs, 0);
      expect(at(_in(120, vocal: _voice(40))).cueMs, 24000);
    });

    test('budget: an anchor the head fetch cannot reach is given up', () {
      // Vocal at 58 s + the 8 s level release = 66 s, over the 63 s budget.
      final inc = _in(120, lufs: -20, vocal: _voice(58), levels: _levels([(0, -20)]));
      final p = _plan(fixtureRequest(outgoing: outgoingSong(lufs: -14), incoming: inc));
      expect(p.levelDb, greaterThan(0));
      expect(p.cueMs, 0);
    });

    test('budget: a length whose cue + mix + release overflow steps down', () {
      // Long at 100 -> 87 BPM: 13 s cue + 44.1 s of B + 8 s release = 65.1 s.
      final out = outgoingSong(bpm: 100, lufs: -14, levelsLufs: _levels([(0, -14), (150, -20)]));
      MixPlan from(int firstBeat) => _plan(fixtureRequest(
            mixLength: MixLength.long,
            outgoing: out,
            incoming: fixtureAnalysis('b',
                audibleStartMs: 8000,
                bpm: 87,
                confidence: 0.9,
                firstBeatMs: firstBeat,
                lufs: -14,
                levelsLufs: _levels([(0, -22), (100, -14)])),
          ));
      expect(from(8000).outEndMs! - from(8000).takeoverMs, 38400, reason: '8 s cue fits');
      expect(from(13000).outEndMs! - from(13000).takeoverMs, 19200, reason: 'Balanced');
    });
  });

  group('the outgoing exit', () {
    test('a 12 s near-silent outro: the mix is not over it', () {
      final p = _plan(fixtureRequest(
        outgoing: outgoingSong(lufs: -14, levelsLufs: _levels([(0, -14), (185, -45)])),
        incoming: incomingSong(),
      ));
      expect(p.type, MixType.beat);
      expect(p.outEndMs!, lessThanOrEqualTo(185000));
    });

    test('the same without a grid: the end moves before the dead tail', () {
      final p = _plan(fixtureRequest(
        outgoing: outgoingSong(bpm: 0, confidence: 0, lufs: -14, levelsLufs: _levels([(0, -14), (185, -45)])),
        incoming: incomingSong(bpm: 0, confidence: 0),
      ));
      expect(p.outEndMs, 185000);
    });

    test('it does not leave in the middle of a sung line', () {
      // The voice stops at 184 s and the next phrase end is 192 s.
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(vocal: _voice(188, 196)), incoming: incomingSong()));
      expect(p.outEndMs, isNot(192000));
    });

    test('a release in the level is preferred', () {
      final flat = _plan(fixtureRequest(outgoing: outgoingSong(), incoming: _in(120)));
      expect(flat.outEndMs, 192000, reason: 'the 8-bar phrase');
      final drop = _plan(fixtureRequest(
          outgoing: outgoingSong(lufs: -14, levelsLufs: _levels([(0, -14), (170, -20)])), incoming: _in(120)));
      expect(drop.outEndMs, 176000, reason: 'ends where the chorus drops away');
    });

    test('it does not leave over a song that has already sunk: nothing would fill the hole', () {
      // The song sinks at 178 s; a start at 176 s would leave 12 s of it under a waiting intro.
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(lufs: -14, levelsLufs: _levels([(0, -14), (178, -22)])), incoming: _in(120)));
      final middle = (p.takeoverMs + p.outEndMs!) / 2;
      expect(middle, lessThanOrEqualTo(180000));
    });

    test('a mix-out cue that is not on a phrase still wins when the rest is equal', () {
      // Bar 84 (168 s) opens a 4-bar phrase: 0.5 + outro 1.0 beats the 8-bar start at 176 s.
      final p = _plan(fixtureRequest(outgoing: outgoingSong(mixOutMs: 168000), incoming: _in(120)));
      expect(p.takeoverMs, 168000);
    });

    test('mixEarly off stays within 12 s of the end', () {
      final p = _plan(fixtureRequest(
          mixEarly: false, outgoing: outgoingSong(mixOutMs: 150000, vocal: _voice(180)), incoming: _in(120)));
      expect(197000 - p.outEndMs!, lessThanOrEqualTo(12000));
    });
  });

  group('the level of the incoming song', () {
    double level(double tail, double inc) => _plan(fixtureRequest(
          outgoing: outgoingSong(
              bpm: 0, confidence: 0, lufs: -14, levelsLufs: _levels([(0, -14), (180, tail)])),
          incoming: _in(0, lufs: inc, levels: _levels([(0, inc)])),
        )).levelDb;
    test('is not cut to follow a dying tail', () {
      expect(level(-26, -10), greaterThanOrEqualTo(-14 - MixPlanner.levelFollowDb + 10));
    });
    test('is not boosted because the song before it was loud', () => expect(level(-26, -26), 0));
  });

  group('a missed mix, re-placed at the end (mixEarly off)', () {
    // The engine turns mixEarly off once the planned overlap is behind the playhead: an end moved
    // back over a silent tail would be behind it too, and the pair would not be mixed at all.
    for (final bpm in <double>[120, 0]) {
      test(bpm == 0 ? 'without a grid' : 'on a grid', () {
        final p = _plan(fixtureRequest(
          mixEarly: false,
          outgoing: outgoingSong(
              bpm: bpm, confidence: bpm == 0 ? 0 : 0.9, lufs: -14, levelsLufs: _levels([(0, -14), (150, -60)])),
          incoming: _in(bpm),
        ));
        expect(197000 - p.outEndMs!, lessThanOrEqualTo(12000));
      });
    }
  });

  group('type B: one tempo curve', () {
    final rows = <(String, double, double, MixType)>[
      ('0.87 is beat-matched now', 100, 87, MixType.beat),
      ('1.15 too', 100, 115, MixType.beat),
      ('0.85 is not', 100, 85, MixType.filter),
      ('1.17 is not', 100, 117, MixType.filter),
    ];
    for (final c in rows) {
      test(c.$1, () {
        final r = fixtureRequest(outgoing: outgoingSong(bpm: c.$2), incoming: _in(c.$3));
        expect(_plan(r).type, c.$4);
      });
    }

    test('both songs follow one curve: hold, glide, hold; D is N beats at the mean tempo', () {
      final p = _plan(fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: _in(93)));
      final d = 32 * 60000 / 96.5;
      expect(_d(p), closeTo(d, 0.2));
      // The local tempo, read off bar lines rounded to the millisecond.
      expect(p.outRate.points.map((e) => e.value).toList(), [1, 1, closeTo(0.93, 1e-4), closeTo(0.93, 1e-4)]);
      expect(p.inRate.points.map((e) => e.value).toList(),
          [closeTo(100 / 93, 1e-4), closeTo(100 / 93, 1e-4), 1, 1]);
      for (final e in [p.outRate, p.inRate]) {
        expect(e.points[1].tMs, closeTo(0.2 * d, 0.2));
        expect(e.points[2].tMs, closeTo(0.8 * d, 0.2));
        expect(e.points[3].tMs, closeTo(d, 0.2));
      }
      expect(p.outEndMs! - p.takeoverMs, 32 * 600);
      expect(_consumed(p.outRate, _d(p)), closeTo(32 * 600, 2));
      expect(_consumed(p.inRate, _d(p)), closeTo(32 * 60000 / 93, 2));
    });

    test('tempos that agree get no rates', () {
      final p = _plan(fixtureRequest(outgoing: outgoingSong(), incoming: _in(120)));
      expect(p.outRate.isEmpty, isTrue);
      expect(p.inRate.isEmpty, isTrue);
    });

    test('tempo matching off: within 1 % is blended with no rates, further apart is not', () {
      final p = _plan(fixtureRequest(matchTempo: false, outgoing: outgoingSong(), incoming: _in(120.8)));
      expect(p.type, MixType.beat);
      expect(p.outRate.isEmpty && p.inRate.isEmpty, isTrue);
      expect(_plan(fixtureRequest(matchTempo: false, outgoing: outgoingSong(), incoming: _in(122))).type,
          MixType.filter);
    });

    test('the legacy engine gets one constant rate, or none past 8 %', () {
      TransitionPlan legacy(double bpm) {
        final r = fixtureRequest(outgoing: outgoingSong(bpm: 100), incoming: _in(bpm));
        return MixPlanner.fromMix(_plan(r), TransitionPlanner.plan(r.request));
      }

      expect(legacy(93).incomingRate, closeTo(100 / 93, 1e-4));
      expect(legacy(87).incomingRate, 1.0);
    });

    test('a drifting grid within 1 %: the local tempo, so both edges stay on bar lines', () {
      // Each bar 0.02 % longer than the one before: 2000 ms at the start, 0.6 % slow at the exit.
      final bars = <int>[0];
      for (var i = 0; bars.last < 200000; i++) {
        bars.add(bars.last + (2000 * (1 + 0.00007 * i)).round());
      }
      final out = _grid('a', 120, bars);
      final p = _plan(fixtureRequest(outgoing: out, incoming: _in(110)));
      expect(p.type, MixType.beat);
      expect(_onBar(out, p.takeoverMs.toDouble()), isTrue);
      expect(_onBar(out, p.outEndMs!.toDouble()), isTrue);
      expect(_consumed(p.outRate, _d(p)), closeTo(p.outEndMs! - p.takeoverMs, 2));
    });

    test('a grid more than 1 % off its bpm falls back to the bpm', () {
      final out = _grid('a', 120, [for (var i = 0; i < 100; i++) i * 2050]);
      final p = _plan(fixtureRequest(outgoing: out, incoming: _in(120)));
      expect(p.type, MixType.beat);
      expect(p.outEndMs! - p.takeoverMs, 16000);
    });
  });

  group('B and X curves', () {
    MixPlan b() => _plan(fixtureRequest(outgoing: outgoingSong(), incoming: _in(120)));

    test('gains: A full to the middle, B full from just after it', () {
      final p = b();
      final d = _d(p);
      double s(double x) => x <= 0 ? 0 : (x >= 1 ? 1 : 3 * x * x - 2 * x * x * x);
      for (var i = 0; i <= 100; i++) {
        final u = i / 100;
        expect(p.outGain.valueAt(u * d), closeTo(math.cos(math.pi / 2 * s((u - 0.5) / 0.5)), 0.003), reason: '$u');
        expect(p.inGain.valueAt(u * d), closeTo(math.sin(math.pi / 2 * s(u / 0.55)), 0.003), reason: '$u');
      }
      expect(p.outGain.points.last.value, 0);
      expect(p.outGain.points.length, lessThanOrEqualTo(33));
      expect(p.inGain.points.length, lessThanOrEqualTo(33));
    });

    test('bass, mids and highs change hands separately; the handoff is the swap', () {
      final p = b();
      expect(p.handoffMs, 8000);
      // 80 ms of equal power ending on the swap, floored at the shelved depth.
      expect(_points(p.outLowDb).take(2), [(0.0, 0.0), (7920.0, 0.0)]);
      expect(_points(p.inLowDb).take(2), [(0.0, -30.0), (7920.0, -30.0)]);
      expect(p.outLowDb.valueAt(7960), closeTo(-3.01, 0.01));
      expect(p.inLowDb.valueAt(7960), closeTo(-3.01, 0.01));
      expect(_points(p.outLowDb).last, (8000.0, -30.0));
      expect(_points(p.inLowDb).last, (8000.0, 0.0));
      expect(p.outLowDb.points.length, 2 + MixPlanner.bassCrossSteps);
      expect(_points(p.outMidDb), [(0.0, 0.0), (4000.0, 0.0), (8000.0, -5.0)]);
      expect(_points(p.inMidDb), [(0.0, -6.0), (3200.0, -6.0), (8000.0, 0.0)]);
      expect(_points(p.inHighDb), [(0.0, -4.0), (4000.0, 0.0)]);
      expect(_points(p.outHighDb), [(0.0, 0.0), (8000.0, 0.0), (13600.0, -10.0)]);
      expect(MixPlanner.isVocalRide(p), isFalse);
    });

    test('an odd number of bars swaps on a bar line, not between two', () {
      final p = _plan(fixtureRequest(outgoing: outgoingSong(bpm: 180), incoming: _in(180)));
      expect(p.outEndMs! - p.takeoverMs, 12000, reason: '9 bars');
      expect(p.handoffMs % (4 * 60000 ~/ 180), lessThanOrEqualTo(2));
    });

    test('a song still playing at its exit leaves a tail in the echo', () {
      final p = _plan(fixtureRequest(
          outgoing: outgoingSong(lufs: -14, vocal: _voice(200)), incoming: _in(120, vocal: _voice(200))));
      expect(p.echoMs, 500);
      expect(p.echoFeedback, 0.28);
      final d = _d(p);
      expect(_points(p.outEcho), [(0.0, 0.0), (d - 1000, 0.0), (d - 250, 0.18), (d, 0.0), (d + 2000, 0.0)]);
      // Quiet (13 dB under): no echo.
      final faded = _plan(fixtureRequest(
          outgoing: outgoingSong(lufs: -14, levelsLufs: _levels([(0, -14), (100, -27)]), vocal: _voice(200)),
          incoming: _in(120, vocal: _voice(200))));
      expect(faded.outEcho.isEmpty, isTrue);
    });

    test('a quiet incoming song is boosted by 3 dB at most; Crossfade keeps 6', () {
      MixPlan at(TransitionStyle style) => _plan(
          fixtureRequest(style: style, outgoing: outgoingSong(lufs: -14), incoming: incomingSong(lufs: -22)));
      expect(at(TransitionStyle.automix).levelDb, 3.0);
      expect(at(TransitionStyle.crossfade).levelDb, 6.0);
      expect(at(TransitionStyle.automix).inGain.endMs, greaterThan(_d(at(TransitionStyle.automix))));
    });

    test('Crossfade style and S carry none of the new bands', () {
      for (final p in [
        _plan(fixtureRequest(style: TransitionStyle.crossfade, outgoing: outgoingSong(), incoming: incomingSong())),
        _plan(fixtureRequest(outgoing: outgoingSong(hardEnd: true), incoming: incomingSong())),
      ]) {
        expect(p.outMidDb.isEmpty && p.inMidDb.isEmpty && p.outHighDb.isEmpty && p.inHighDb.isEmpty, isTrue);
        expect(p.outEcho.isEmpty && p.outRate.isEmpty && p.outWidth.isEmpty, isTrue);
      }
    });

    test('an AutoMix pair with no analysis gets the EQ too, and no echo', () {
      final p = _plan(fixtureRequest());
      expect(p.type, MixType.crossfade);
      expect(p.outMidDb.isNotEmpty, isTrue);
      expect(p.outEcho.isEmpty, isTrue);
      expect(p.outLowDb.points.last.value, -30);
      expect(p.handoffMs, 5000);
    });
  });

  group('F: the two kicks are never heard together', () {
    MixPlan f({MixLength length = MixLength.balanced, double bpm = 140}) => _plan(
        fixtureRequest(mixLength: length, outgoing: outgoingSong(), incoming: _in(bpm)));

    test('A is high-passed away, B comes in high-passed, low ends change hands at the middle', () {
      final p = f();
      expect(p.type, MixType.filter);
      final d = _d(p);
      final cross = 0.5 * d - 80;
      expect(_points(p.outHpHz), [(0.0, 20.0), (cross, 20.0), (cross + 0.18 * d, 400.0), (d, 1200.0)]);
      expect(p.outHpHz.points.skip(2).every((e) => e.curve == MixCurve.exp), isTrue);
      expect(_points(p.inHpHz), [(0.0, 800.0), (cross, 20.0)]);
      expect(p.outLpHz.isEmpty, isTrue);
      expect(p.outLowDb.points.last.tMs, 0.5 * d);
      expect(p.outLowDb.points.last.value, -30);
      expect(p.inLowDb.points.last.tMs, 0.5 * d);
      expect(p.inLowDb.points.first.value, -30);
      expect(_points(p.outHighDb), [(0.0, 0.0), (d, 0.0)]);
      expect(p.outMidDb.isEmpty && p.inMidDb.isEmpty && p.inHighDb.isEmpty, isTrue);
      expect(p.outEcho.isEmpty, isTrue, reason: 'nothing was measured about the exit');
    });

    test('at most 8 bars', () {
      expect(f(length: MixLength.long).outEndMs! - f(length: MixLength.long).takeoverMs, 16000);
    });
  });

  group('the vocal ride', () {
    MixPlan p({String inKey = '9A', List<int> outVocal = const <int>[], List<int> inVocal = const <int>[]}) =>
        _plan(fixtureRequest(
            outgoing: outgoingSong(key: '8A', vocal: outVocal.isEmpty ? _voice(0) : outVocal),
            incoming: _in(120, key: inKey, vocal: inVocal.isEmpty ? _voice(120) : inVocal)));

    test('A sings, B does not, near keys: A loses bass, top and sides at the swap and rides on', () {
      final ride = p();
      expect(MixPlanner.isVocalRide(ride), isTrue);
      final d = _d(ride);
      final swap = ride.handoffMs.toDouble();
      expect(ride.outLowDb.points.last.value, -36);
      expect(ride.outLowDb.points.last.tMs, swap);
      expect(_points(ride.outWidth), [(0.0, 1.0), (swap, 1.0), (swap + 1000, 0.15)]);
      expect(_points(ride.outHighDb), [(0.0, 0.0), (swap - 500, 0.0), (swap, -6.0)]);
      expect(ride.outMidDb.valueAt(swap + 1000), 0);
      expect(ride.outGain.valueAt(0.8 * d), 1);
      expect(ride.outGain.points.last.value, 0);
      expect(ride.inMidDb.valueAt(0.8 * d), -4);
      expect(ride.inMidDb.valueAt(d), 0);
      expect(ride.validate(), isEmpty);
    });

    test('not with far or unknown keys, two voices, or a quiet second half of A', () {
      expect(MixPlanner.isVocalRide(p(inKey: '11A')), isFalse);
      expect(MixPlanner.isVocalRide(p(inKey: '')), isFalse);
      expect(MixPlanner.isVocalRide(p(inVocal: _voice(0))), isFalse);
      expect(MixPlanner.isVocalRide(p(outVocal: _voice(0, 100))), isFalse);
    });
  });

  test('a half-time incoming song: the overlap, and the swap, fall on its bar lines', () {
    // 180 BPM against 90: Balanced's 9 bars would end half way through a bar of the slow song.
    final inc = _in(90);
    final p = _plan(fixtureRequest(outgoing: outgoingSong(bpm: 180), incoming: inc));
    expect(p.type, MixType.beat);
    expect(_onBar(inc, p.cueMs + _d(p)), isTrue);
    expect(_onBar(inc, p.cueMs + p.handoffMs.toDouble()), isTrue);
  });

  test('500 random pairs: every plan holds the invariants', () {
    final rng = math.Random(20261228);
    final types = <MixType>{};
    var rides = 0, anchored = 0, stretched = 0;

    TrackAnalysis song(String id, int durationMs, double bpm) {
      final body = -8.0 - rng.nextInt(10);
      final intro = rng.nextInt(50), outro = rng.nextInt(40);
      final secs = durationMs ~/ 1000;
      final voiceFrom = rng.nextInt(60);
      // Some outros are a quiet bed: nothing to filter, yet not silent enough to be cut off.
      final faded = rng.nextInt(8) == 0;
      return fixtureAnalysis(
        id,
        durationMs: durationMs,
        audibleStartMs: rng.nextInt(3000),
        contentEndMs: durationMs - rng.nextInt(6000),
        mixOutMs: rng.nextBool() ? durationMs - 5000 - rng.nextInt(40000) : 0,
        bpm: bpm,
        confidence: bpm == 0 ? 0 : const [0.1, 0.4, 0.9, 0.9, 0.9][rng.nextInt(5)],
        firstBeatMs: rng.nextInt(2000),
        lufs: rng.nextInt(8) == 0 ? null : body,
        levelsLufs: rng.nextInt(8) == 0
            ? null
            : [
                for (var s = 0; s < secs; s++)
                  s < intro ? body - 9 : (s >= secs - outro ? body - (faded ? 18 : rng.nextInt(30)) : body - rng.nextInt(3)),
              ],
        key: rng.nextBool() ? const ['8A', '9A', '2B'][rng.nextInt(3)] : '',
        hardEnd: rng.nextInt(20) == 0,
        vocal: rng.nextBool()
            ? const <int>[]
            : [for (var s = 0; s < secs; s++) s >= voiceFrom && (s % 40 < 32) ? 80 : 10],
      );
    }

    for (var n = 0; n < 500; n++) {
      final aMs = 60000 + rng.nextInt(240000), bMs = 60000 + rng.nextInt(240000);
      final bpm = rng.nextInt(10) == 0 ? 0.0 : 70 + rng.nextInt(110) + rng.nextDouble();
      final ratio = const [1.0, 1.0, 0.87, 0.93, 1.07, 1.15, 0.5, 2.0, 1.4][rng.nextInt(9)];
      final out = song('a', aMs, bpm);
      final inc = song('b', bMs, bpm * ratio * (1 + (rng.nextDouble() - 0.5) / 100));
      final r = fixtureRequest(
        durationMs: aMs,
        nextDurationMs: bMs,
        mixLength: MixLength.values[rng.nextInt(3)],
        matchTempo: rng.nextInt(5) != 0,
        mixEarly: rng.nextInt(5) != 0,
        outgoing: out,
        incoming: inc,
      );
      final p = _plan(r);
      final why = '#$n $p';
      expect(p.validate(), isEmpty, reason: why);
      expect(MixPlan.decode(p.encode()), p, reason: why);
      types.add(p.type);
      if (p.type == MixType.gapless || p.type == MixType.segue) continue;

      final d = _d(p);
      for (var k = 0; k <= 400; k++) {
        final t = d * k / 400;
        if (t > p.handoffMs - 81 && t < p.handoffMs + 1) continue;
        expect(p.outLowDb.valueAt(t) > -12 && p.inLowDb.valueAt(t) > -12, isFalse, reason: '$why at $t');
      }
      // Inside the crossover the two shelves together never pass one full low end by much.
      for (var t = p.handoffMs - 80.0; t <= p.handoffMs; t += 1) {
        final power = math.pow(10, p.outLowDb.valueAt(t) / 10) + math.pow(10, p.inLowDb.valueAt(t) / 10);
        expect(power, lessThanOrEqualTo(1.05), reason: '$why at $t');
      }
      expect(p.outGain.points.last.value, 0, reason: why);
      expect(p.takeoverMs, greaterThanOrEqualTo((aMs * 0.3).floor()), reason: why);
      final usedA = _consumed(p.outRate, d), usedB = _consumed(p.inRate, d);
      expect(usedA, closeTo(p.outEndMs! - p.takeoverMs, 2), reason: why);
      expect(p.cueMs + usedB + 5000, lessThanOrEqualTo(bMs + 2), reason: why);
      expect(p.cueMs + NativeMixer.regionMsFor(p) + TransitionEngine.headMarginMs, lessThanOrEqualTo(kHeadMs),
          reason: why);
      if (p.inRate.isNotEmpty) {
        stretched++;
        // Both edges of the incoming song on its own bar lines: N beats of B.
        expect(_onBar(inc, p.cueMs.toDouble()), isTrue, reason: why);
        expect(inc.downbeatsMs.any((x) => (x - p.cueMs - usedB).abs() < 0.011 * usedB), isTrue, reason: why);
      }
      if (MixPlanner.isVocalRide(p)) rides++;
      if (p.cueMs > 12000) anchored++;
    }
    expect(types, containsAll(<MixType>[MixType.beat, MixType.filter, MixType.segue, MixType.crossfade]));
    expect(stretched, greaterThan(40), reason: 'the sweep must reach the tempo curve');
    expect(anchored, greaterThan(0), reason: 'and an anchored cue');
    // ignore: avoid_print
    print('types $types, stretched $stretched, anchored $anchored, rides $rides');
  });
}
