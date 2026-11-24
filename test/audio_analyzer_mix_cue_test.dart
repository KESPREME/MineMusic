import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/audio_analyzer.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';

import 'audio_analyzer_test.dart' show join, tone;

/// WHERE A DJ LEAVES A SONG (AM2).
///
/// The cue is read from the song's level curve (dBFS per 50 ms hop), so every case here is a
/// curve built from segments: the answer is known by construction. What these cannot say is how
/// the cue lands on a recording; that is a listening question, not a unit test.

/// A level curve from `(seconds, startDb, endDb)` segments, 20 hops per second. A segment ramps
/// linearly in dB; [wobble] adds a slow +-dB swing (verse and chorus) so the body is not flat.
List<double> curve(List<(double, double, double)> segments,
    {double wobble = 0, double phase = 0}) {
  final out = <double>[];
  var t = 0.0;
  for (final s in segments) {
    final n = (s.$1 * 20).round();
    for (var i = 0; i < n; i++) {
      final u = n == 1 ? 0.0 : i / (n - 1);
      final base = s.$2 + (s.$3 - s.$2) * u;
      out.add(base + wobble * math.sin(2 * math.pi * (t + i / 20 + phase) / 24));
    }
    t += s.$1;
  }
  return out;
}

/// Bar lines every [barMs] from 0.
List<int> bars(double bpm, int durationMs) {
  final barMs = 4 * 60000.0 / bpm;
  return [for (var t = 0.0; t < durationMs; t += barMs) t.round()];
}

int cue(
  List<double> levels, {
  required int durationMs,
  int contentEndMs = 0,
  int audibleStartMs = 0,
  List<int> downbeats = const <int>[],
  double bpm = 0,
  double confidence = 0,
}) =>
    AudioAnalyzer.mixOutCue(
      levels,
      audibleStartMs: audibleStartMs,
      contentEndMs: contentEndMs == 0 ? durationMs : contentEndMs,
      durationMs: durationMs,
      downbeatsMs: downbeats,
      bpm: bpm,
      beatConfidence: confidence,
    );

void main() {
  group('mix-out cue', () {
    test('a song with a 30 s outro is left where the outro starts', () {
      final levels = curve([(170, -14, -14), (30, -25, -25)], wobble: 2);
      final at = cue(levels, durationMs: 200000);
      expect(at, inInclusiveRange(168500, 171500),
          reason: 'the sustained 11 dB drop at 170 s, found to within the 3 s window');
    });

    test('on a trusted grid it lands on the phrase, not beside it', () {
      final levels = curve([(170, -14, -14), (30, -25, -25)], wobble: 2);
      final at = cue(levels,
          durationMs: 200000,
          downbeats: bars(120, 200000),
          bpm: 120,
          confidence: 0.9);
      // 120 BPM: a bar is 2 s. 8 bars are 16 s (160 s and 176 s, both farther than 2 bars from
      // 170 s); 4 bars are 8 s (168 s, 2 s away). So the 4-bar line wins.
      expect(at, 168000);
    });

    test('an 8-bar phrase line close enough is preferred over a 4-bar one', () {
      final levels = curve([(176, -14, -14), (24, -25, -25)], wobble: 2);
      final at = cue(levels,
          durationMs: 200000,
          downbeats: bars(120, 200000),
          bpm: 120,
          confidence: 0.9);
      expect(at, 176000, reason: '176 s is a 8-bar line (88 bars in) and 0-1 s from the drop');
    });

    test('a grid that is not trusted does not move the cue', () {
      final levels = curve([(170, -14, -14), (30, -25, -25)], wobble: 2);
      final plain = cue(levels, durationMs: 200000);
      final weak = cue(levels,
          durationMs: 200000,
          downbeats: bars(120, 200000),
          bpm: 120,
          confidence: 0.2);
      expect(weak, plain);
    });

    test('a fade-out is left where the fade starts', () {
      final levels = curve([(188, -14, -14), (12, -14, -70)], wobble: 1);
      final at = cue(levels, durationMs: 200000, contentEndMs: 197000);
      expect(at, inInclusiveRange(187000, 189500));
    });

    test('a hard ending keeps today\'s end placement (no cue)', () {
      final levels = curve([(200, -14, -14)], wobble: 2);
      expect(cue(levels, durationMs: 200000), 0);
    });

    test('a quiet ending that is only a few seconds is not an outro', () {
      final levels = curve([(195, -14, -14), (5, -25, -25)], wobble: 2);
      expect(cue(levels, durationMs: 200000), 0,
          reason: 'a drop that lasts under 8 s is the song ending, not an outro to leave');
    });

    test('a dip in the middle that the song recovers from is not an outro', () {
      final levels = curve([(100, -14, -14), (30, -26, -26), (70, -14, -14)], wobble: 2);
      expect(cue(levels, durationMs: 200000), 0);
    });

    test('never skips more than 45 s of a long song', () {
      final levels = curve([(300, -14, -14), (100, -26, -26)], wobble: 2);
      final at = cue(levels, durationMs: 400000);
      expect(at, 400000 - 45000, reason: 'the outro starts at 300 s; min(35 % = 140 s, 45 s) wins');
    });

    test('never skips more than 35 % of a short song', () {
      final levels = curve([(40, -14, -14), (60, -26, -26)], wobble: 2);
      final at = cue(levels, durationMs: 100000);
      expect(at, 100000 - 35000, reason: 'the outro starts at 40 s; 35 % of 100 s is 35 s');
    });

    test('a song that steps down gently ends its last full-energy section', () {
      // Two steps of 2.5 dB: neither is a drop (< 4 dB) and there is no fade, so the last
      // section near the song's loud level is the best leaving point there is.
      final levels = curve([(150, -12, -12), (25, -14.5, -14.5), (25, -17, -17)]);
      final at = cue(levels, durationMs: 200000);
      expect(at, inInclusiveRange(174000, 178000));
    });
    test('the verdicts do not depend on where the verse and chorus swing falls', () {
      for (var phase = 0.0; phase < 24; phase += 2) {
        final outro = curve([(170, -14, -14), (30, -25, -25)], wobble: 2.5, phase: phase);
        expect(cue(outro, durationMs: 200000), inInclusiveRange(168000, 172000),
            reason: 'outro, phase $phase');
        final hard = curve([(200, -14, -14)], wobble: 2.5, phase: phase);
        expect(cue(hard, durationMs: 200000), 0, reason: 'hard ending, phase $phase');
        final quiet = curve([(195, -14, -14), (5, -25, -25)], wobble: 2.5, phase: phase);
        expect(cue(quiet, durationMs: 200000), 0, reason: 'short quiet end, phase $phase');
        final dip = curve([(100, -14, -14), (30, -26, -26), (70, -14, -14)],
            wobble: 2.5, phase: phase);
        expect(cue(dip, durationMs: 200000), 0, reason: 'dip, phase $phase');
        final fade = curve([(188, -14, -14), (12, -14, -70)], wobble: 1.5, phase: phase);
        expect(cue(fade, durationMs: 200000, contentEndMs: 197000), inInclusiveRange(186000, 190000),
            reason: 'fade, phase $phase');
      }
    });
    test('silence and nothing give no cue', () {
      expect(cue(const <double>[], durationMs: 0), 0);
      expect(cue(List<double>.filled(400, -120), durationMs: 20000), 0);
    });
  });

  group('mix-in cue', () {
    test('the first bar line at or after the first sound', () {
      final at = AudioAnalyzer.mixInCue(
        audibleStartMs: 1200,
        downbeatsMs: [for (var t = 1000; t < 60000; t += 2000) t],
        bpm: 120,
        beatConfidence: 0.9,
      );
      expect(at, 3000);
    });

    test('a bar line that is far away is not worth waiting for', () {
      final at = AudioAnalyzer.mixInCue(
        audibleStartMs: 1000,
        downbeatsMs: [for (var t = 9000; t < 60000; t += 2000) t],
        bpm: 120,
        beatConfidence: 0.9,
      );
      expect(at, 1000, reason: '8 s away is more than two bars');
    });

    test('without a trusted grid it is the first sound', () {
      expect(
          AudioAnalyzer.mixInCue(
              audibleStartMs: 1200,
              downbeatsMs: [for (var t = 1000; t < 60000; t += 2000) t],
              bpm: 120,
              beatConfidence: 0.2),
          1200);
      expect(
          AudioAnalyzer.mixInCue(
              audibleStartMs: 700, downbeatsMs: const <int>[], bpm: 0, beatConfidence: 0),
          700);
    });
  });

  group('the analysis carries the cues', () {
    test('analyze() reports a mix-out for a song with an outro', () {
      // 100 s of tone, then 20 s 14 dB quieter: a plain level drop.
      final a = AudioAnalyzer.analyze(
        join([tone(100, level: 0.6), tone(20, level: 0.12)]),
        trackId: 't',
        durationMs: 120000,
      );
      expect(a.version, TrackAnalysis.currentVersion);
      expect(a.mixOutMs, inInclusiveRange(98500, 101500));
      expect(a.mixOutMs, lessThan(a.contentEndMs));
    });

    test('a song with no outro has none', () {
      final a = AudioAnalyzer.analyze(tone(60, level: 0.5), trackId: 't', durationMs: 60000);
      expect(a.mixOutMs, 0);
    });

    test('the cues survive the cache', () {
      const a = TrackAnalysis(
          trackId: 'x', durationMs: 200000, mixOutMs: 170000, mixInMs: 1200);
      final b = TrackAnalysis.decode(a.encode())!;
      expect(b.mixOutMs, 170000);
      expect(b.mixInMs, 1200);
      expect(b.isUsable, isTrue);
    });

    test('a row saved before the cues existed still reads, and is measured again', () {
      const old = '{"v":2,"id":"x","dur":200000,"as":0,"os":190000,"ce":197000,'
          '"bpm":0,"bc":0,"b":[],"db":[],"lu":-14.0,"lv":[]}';
      final a = TrackAnalysis.decode(old)!;
      expect(a.mixOutMs, 0);
      expect(a.contentEndMs, 197000);
      expect(a.isUsable, isFalse, reason: 'version 2: the analysis service measures it again');
    });
  });
}
