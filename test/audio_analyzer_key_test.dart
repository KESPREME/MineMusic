import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/audio_analyzer.dart';

import 'musical_key_test.dart' as keytest;

/// THE KEY IN THE ANALYSIS RECORD.

void main() {
  test('is read from the audio', () {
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
  });

  test('a signal with no key leaves it empty (not a wrong one)', () {
    final a = AudioAnalyzer.analyze(Int16List(AudioAnalyzer.sampleRate * 30), trackId: 't', durationMs: 30000);
    expect(a.key, '');
    expect(a.musicalKey, isNull);
  });
}
