import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/audio_analyzer.dart';
import 'package:music_streaming_app/services/transition/beat_this_postprocess.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';

import 'audio_analyzer_test.dart' show decay, drums, join, tone;
import 'musical_key_test.dart' as keytest;

/// WHAT THE ANALYSER DOES WITH THE BEAT THIS! NETWORK'S ANSWER (AM3).
///
/// The network itself is native and is not run here; its output is, a logit per 20 ms frame, so
/// logits are built here (a pulse at the beats, a stronger one on the bar lines) and the analyser is
/// asked what it makes of them. The Dart tracker stays the answer whenever there are none.

const int rate = AudioAnalyzer.sampleRate;

/// Logits for a steady grid: beats every [beatMs], a bar line every 4th, from [firstMs].
BeatLogits steadyLogits(double beatMs, double seconds, {double firstMs = 400}) {
  final frames = (seconds * 50).round();
  final beat = List<double>.filled(frames, -6);
  final down = List<double>.filled(frames, -6);
  var k = 0;
  for (var t = firstMs; t < seconds * 1000 - 100; t += beatMs, k++) {
    final f = (t / 20).round();
    if (f >= frames) break;
    beat[f] = 6;
    if (k % 4 == 0) down[f] = 5;
  }
  return BeatLogits(beat, down);
}

void main() {
  // 60 s of drums then a 30 s outro that dies away: a song with somewhere to leave it.
  Int16List song() => join([drums(bpm: 124, seconds: 60), decay(30)]);

  test('without the network the Dart tracker answers, and says so', () {
    final a = AudioAnalyzer.analyze(drums(bpm: 120, seconds: 45), trackId: 't', durationMs: 45000);
    expect(a.src, TrackAnalysis.srcDsp);
    expect(a.bpm, closeTo(120, 1));
    expect(a.fromBeatModel, isFalse);
  });

  test("with the network's logits the beat grid is theirs", () {
    final a = AudioAnalyzer.analyze(drums(bpm: 120, seconds: 45),
        trackId: 't', durationMs: 45000, beatLogits: steadyLogits(500, 45));
    expect(a.src, TrackAnalysis.srcBeatThis);
    expect(a.fromBeatModel, isTrue);
    expect(a.bpm, closeTo(120, 0.3));
    expect(a.beatConfidence, greaterThanOrEqualTo(0.8));
    expect(a.beatsMs.length, closeTo(88, 2));
    expect(a.downbeatsMs.length, closeTo(22, 1));
    expect(a.downbeatsMs.first, closeTo(400, 25));
    expect(a.hasBeats, isTrue);
  });

  test('a grid the network gives that the tracker would not find is used all the same', () {
    // Silence has no onsets for the Dart tracker; the network's grid is taken as it stands.
    final a = AudioAnalyzer.analyze(tone(45),
        trackId: 't', durationMs: 45000, beatLogits: steadyLogits(500, 45));
    expect(a.src, TrackAnalysis.srcBeatThis);
    expect(a.bpm, closeTo(120, 0.3));
    final dsp = AudioAnalyzer.analyze(tone(45), trackId: 't', durationMs: 45000);
    expect(dsp.bpm, 0);
  });

  test('the network found no beat: that is the answer (no tempo), and it is not measured again', () {
    final none = BeatLogits(List<double>.filled(2250, -8), List<double>.filled(2250, -8));
    final a = AudioAnalyzer.analyze(drums(bpm: 120, seconds: 45),
        trackId: 't', durationMs: 45000, beatLogits: none);
    expect(a.src, TrackAnalysis.srcBeatThis);
    expect(a.bpm, 0);
    expect(a.beatConfidence, 0);
    expect(a.beatsMs, isEmpty);
    expect(a.hasBeats, isFalse);
  });

  test("the mix cues snap to the network's bar lines, not the tracker's", () {
    // The network's bars sit 160 ms later than where the drums put them. The cue must be on
    // one of the network's bar lines.
    final logits = steadyLogits(60000 / 124, 90, firstMs: 560);
    final a = AudioAnalyzer.analyze(song(), trackId: 't', durationMs: 90000, beatLogits: logits);
    expect(a.src, TrackAnalysis.srcBeatThis);
    expect(a.mixOutMs, greaterThan(0), reason: 'the song has an outro to leave from');
    expect(a.downbeatsMs.any((d) => (d - a.mixOutMs).abs() <= 1), isTrue,
        reason: 'mixOut ${a.mixOutMs} is on one of the network bars');
    expect(a.downbeatsMs.any((d) => (d - a.mixInMs).abs() <= 1) || a.mixInMs == a.audibleStartMs, isTrue);
  });

  test('a song too short for a beat gets none from the network either', () {
    final a = AudioAnalyzer.analyze(drums(bpm: 120, seconds: 10),
        trackId: 't', durationMs: 10000, beatLogits: steadyLogits(500, 10));
    expect(a.src, TrackAnalysis.srcDsp);
    expect(a.bpm, 0);
  });

  group('key', () {
    test('is read from the audio, with or without the network', () {
      final pcm = keytest.loop([
        [57, 60, 64],
        [62, 65, 69],
        [52, 56, 59],
        [57, 60, 64],
      ]);
      final a = AudioAnalyzer.analyze(pcm, trackId: 't', durationMs: 40000);
      expect(a.key, '8A');
      expect(a.keyConf, greaterThanOrEqualTo(0.5));
      expect(a.musicalKey!.camelot, '8A');
      final b = AudioAnalyzer.analyze(pcm,
          trackId: 't', durationMs: 40000, beatLogits: steadyLogits(500, 40));
      expect(b.key, '8A');
    });

    test('a signal with no key leaves it empty (not a wrong one)', () {
      final a = AudioAnalyzer.analyze(Int16List(rate * 30), trackId: 't', durationMs: 30000);
      expect(a.key, '');
      expect(a.musicalKey, isNull);
    });
  });
}
