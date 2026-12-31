// Fixture pairs for the AutoMix v2 planner goldens (mix_planner_test.dart): analysis of two
// songs built the way the analyser reports them, with a perfectly regular grid.
import 'package:music_streaming_app/services/transition/loudness.dart';
import 'package:music_streaming_app/services/transition/track_analysis.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

/// Beats every 60000/bpm ms from [firstBeatMs]; a bar line every fourth. [lufs] gives a
/// flat loudness for the whole song (null = not measured).
TrackAnalysis fixtureAnalysis(
  String id, {
  int durationMs = 200000,
  int audibleStartMs = 0,
  int outroStartMs = 0,
  int contentEndMs = 0,
  int mixOutMs = 0,
  int mixInMs = 0,
  double bpm = 0,
  double confidence = 0,
  int firstBeatMs = 0,
  double? lufs,
  List<double>? levelsLufs,
  String key = '',
  double keyConf = 0.8,
  bool hardEnd = false,
  List<int> vocal = const <int>[],
}) {
  final beats = <int>[];
  final downbeats = <int>[];
  if (bpm > 0) {
    final beatMs = 60000.0 / bpm;
    var i = 0;
    for (var t = firstBeatMs.toDouble(); t < durationMs; t += beatMs, i++) {
      beats.add(t.round());
      if (i % 4 == 0) downbeats.add(t.round());
    }
  }
  return TrackAnalysis(
    trackId: id,
    durationMs: durationMs,
    audibleStartMs: audibleStartMs,
    outroStartMs: outroStartMs,
    contentEndMs: contentEndMs,
    mixOutMs: mixOutMs,
    mixInMs: mixInMs,
    bpm: bpm,
    beatConfidence: confidence,
    beatsMs: beats,
    downbeatsMs: downbeats,
    integratedLufs: lufs ?? LoudnessProfile.silent,
    levelsLufs: levelsLufs ??
        (lufs == null
            ? const <double>[]
            : List<double>.filled((durationMs / 1000).ceil(), lufs)),
    key: key,
    keyConf: key.isEmpty ? 0 : keyConf,
    hardEnd: hardEnd,
    vocal: vocal,
  );
}

MixPlanRequest fixtureRequest({
  int durationMs = 200000,
  int nextDurationMs = 200000,
  TransitionStyle style = TransitionStyle.automix,
  int crossfadeMs = 6000,
  bool crossfadeAlbums = false,
  bool matchTempo = true,
  bool albumSequential = false,
  bool continuous = false,
  MixLength mixLength = MixLength.balanced,
  bool mixEarly = true,
  TrackAnalysis? outgoing,
  TrackAnalysis? incoming,
}) =>
    MixPlanRequest(
      outId: 'a',
      inId: 'b',
      inFile: '/music/b.m4a',
      continuous: continuous,
      request: PlanRequest(
        durationMs: durationMs,
        nextDurationMs: nextDurationMs,
        style: style,
        crossfadeMs: crossfadeMs,
        crossfadeAlbums: crossfadeAlbums,
        matchTempo: matchTempo,
        albumSequential: albumSequential,
        mixLength: mixLength,
        mixEarly: mixEarly,
        outgoing: outgoing,
        incoming: incoming,
      ),
    );

/// A song with a clean outro (music until 197 s, outro from 190 s) at [bpm].
TrackAnalysis outgoingSong({
  double bpm = 120,
  double confidence = 0.9,
  double? lufs,
  int firstBeatMs = 0,
  int mixOutMs = 0,
  List<double>? levelsLufs,
  String key = '',
  bool hardEnd = false,
  List<int> vocal = const <int>[],
}) =>
    fixtureAnalysis('a',
        outroStartMs: 190000,
        contentEndMs: 197000,
        mixOutMs: mixOutMs,
        hardEnd: hardEnd,
        vocal: vocal,
        bpm: bpm,
        confidence: confidence,
        firstBeatMs: firstBeatMs,
        lufs: lufs,
        levelsLufs: levelsLufs,
        key: key);

/// A song whose music starts 1.2 s in, first beat at 1.0 s.
TrackAnalysis incomingSong({
  double bpm = 126,
  double confidence = 0.9,
  double? lufs,
  int mixInMs = 0,
  List<double>? levelsLufs,
  String key = '',
  List<int> vocal = const <int>[],
}) =>
    fixtureAnalysis('b',
        audibleStartMs: 1200,
        mixInMs: mixInMs,
        vocal: vocal,
        bpm: bpm,
        confidence: confidence,
        firstBeatMs: 1000,
        lufs: lufs,
        levelsLufs: levelsLufs,
        key: key);
