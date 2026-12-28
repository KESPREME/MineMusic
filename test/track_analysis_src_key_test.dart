import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';

/// THE ANALYSIS RECORD AFTER BEAT THIS! (AM3): `src` and the key are new, version stays 3, and
/// every row already on a phone still reads.
void main() {
  test('a version-3 row written before src and key existed reads as a dsp row with no key', () {
    const old = '{"v":3,"id":"a","dur":200000,"as":0,"os":0,"ce":190000,"mo":150000,"mi":0,'
        '"bpm":124.0,"bc":0.8,"b":[0,484,968,1452,1936,2420,2904,3388],"db":[0,1936],"lu":-14.0,"lv":[-14]}';
    final a = TrackAnalysis.decode(old)!;
    expect(a.version, 3);
    expect(a.isUsable, isTrue, reason: 'it still plans a mix');
    expect(a.src, TrackAnalysis.srcDsp);
    expect(a.fromBeatModel, isFalse);
    expect(a.key, '');
    expect(a.keyConf, 0);
    expect(a.musicalKey, isNull);
    expect(a.bpm, 124.0);
    expect(a.mixOutMs, 150000);
  });

  test('a version-2 row still reads (it is stale, as before: not usable)', () {
    const v2 = '{"v":2,"id":"a","dur":200000,"bpm":100.0,"bc":0.9,"b":[],"db":[],"lu":-14.0,"lv":[]}';
    final a = TrackAnalysis.decode(v2)!;
    expect(a.version, 2);
    expect(a.isUsable, isFalse);
    expect(a.src, TrackAnalysis.srcDsp);
    expect(a.bpm, 100.0);
  });

  test('src and key survive encode and decode', () {
    const a = TrackAnalysis(
      trackId: 'a',
      durationMs: 200000,
      bpm: 128,
      beatConfidence: 0.91,
      src: TrackAnalysis.srcBeatThis,
      key: '8A',
      keyConf: 0.8123456,
    );
    final b = TrackAnalysis.decode(a.encode())!;
    expect(b.src, TrackAnalysis.srcBeatThis);
    expect(b.fromBeatModel, isTrue);
    expect(b.key, '8A');
    expect(b.keyConf, closeTo(0.812, 1e-9), reason: 'stored to a thousandth');
    expect(b.musicalKey!.camelot, '8A');
    expect(b.version, TrackAnalysis.currentVersion);
    expect(TrackAnalysis.currentVersion, 3);
  });

  test('a row without a key adds nothing for one to the JSON', () {
    const a = TrackAnalysis(trackId: 'a', durationMs: 1000);
    final m = jsonDecode(a.encode()) as Map<String, dynamic>;
    expect(m.containsKey('k'), isFalse);
    expect(m.containsKey('kc'), isFalse);
    expect(m['src'], 'dsp');
  });

  test('a weak key is stored but not acted on', () {
    const weak = TrackAnalysis(trackId: 'a', durationMs: 1000, key: '5B', keyConf: 0.3);
    expect(weak.key, '5B');
    expect(weak.musicalKey, isNull);
    const sure = TrackAnalysis(trackId: 'a', durationMs: 1000, key: '5B', keyConf: 0.5);
    expect(sure.musicalKey!.camelot, '5B');
  });

  test('an unknown src or a bad key code is read as dsp / no key, never a crash', () {
    final a = TrackAnalysis.decode(
        '{"v":3,"id":"a","dur":1000,"src":"future","k":"99Z","kc":0.9}')!;
    expect(a.src, TrackAnalysis.srcDsp);
    expect(a.musicalKey, isNull);
  });
}
