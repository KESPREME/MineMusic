// lib/services/transition/beat_logits_source.dart
//
// The Beat This! network, as the analysis job sees it: give it the audio file of a song, get back a
// beat logit and a downbeat logit for every 20 ms frame - or a reason why not.
//
// The network runs natively (android/.../BeatAnalysis.java, ONNX Runtime) behind the analysis
// MethodChannel; everything after the logits (picking beats, the tempo, the confidence, the cues)
// is Dart, in an isolate (audio_analyzer.dart). This file is the seam, so the analysis service is
// tested with a fake network and the real one is only reached on Android with the model on disk.

import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'beat_model_store.dart';
import 'beat_this_postprocess.dart';

/// What asking the network for one song came to.
class BeatLogitsResult {
  const BeatLogitsResult._(this.logits, this.refusal);

  /// The network answered.
  factory BeatLogitsResult.ok(BeatLogits logits) => BeatLogitsResult._(logits, '');

  /// It did not: [why] is the native error code (BUSY, THERMAL, STOPPED, MODEL_LOAD, MODEL_RUN,
  /// TOO_LONG, DECODE, OOM, MODEL, ...) or 'unavailable'.
  factory BeatLogitsResult.refused(String why) => BeatLogitsResult._(null, why);

  final BeatLogits? logits;
  final String refusal;

  bool get isOk => logits != null;

  /// A refusal that is about the moment, not the song: a native mix was running, or the phone was
  /// hot. Worth asking again soon.
  bool get retrySoon => refusal == 'BUSY' || refusal == 'THERMAL' || refusal == 'STOPPED';
}

abstract class BeatLogitsSource {
  /// The model is on this device and the network can be asked.
  bool get isReady;

  /// The logits of the song in [audioPath] (a file the platform can decode), or why not. Never throws.
  Future<BeatLogitsResult> logitsFor(String audioPath, {int maxSeconds = 0});
}

/// The real thing: the analysis channel's `analyzeBeats`, with the model files [store] fetched.
class NativeBeatLogitsSource implements BeatLogitsSource {
  NativeBeatLogitsSource(this.store, {MethodChannel? channel, bool? supported})
      : _channel = channel ?? const MethodChannel('mine_music/audio_decode'),
        _supported = supported ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  final BeatModelStore store;
  final MethodChannel _channel;
  final bool _supported;

  @override
  bool get isReady => _supported && store.isReady;

  @override
  Future<BeatLogitsResult> logitsFor(String audioPath, {int maxSeconds = 0}) async {
    final dir = store.modelDirectory;
    if (!isReady || dir == null) return BeatLogitsResult.refused('unavailable');
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('analyzeBeats', <String, Object?>{
        'path': audioPath,
        'logmelPath': p.join(dir, BeatModelSpec.logmel.name),
        'beatPath': p.join(dir, BeatModelSpec.beat.name),
        if (maxSeconds > 0) 'maxSeconds': maxSeconds,
      });
      final beat = r?['beat'];
      final down = r?['downbeat'];
      if (beat is! List || down is! List || beat.isEmpty || beat.length != down.length) {
        return BeatLogitsResult.refused('MODEL_RUN');
      }
      if (kDebugMode) {
        debugPrint('BeatLogitsSource: ${beat.length} frames, decode ${r?['decodeMs']} ms, '
            'logmel ${r?['logmelMs']} ms, network ${r?['modelMs']} ms');
      }
      return BeatLogitsResult.ok(BeatLogits(
        beat.cast<double>(),
        down.cast<double>(),
      ));
    } on PlatformException catch (e) {
      if (kDebugMode) debugPrint('BeatLogitsSource: ${e.code}: ${e.message}');
      // The files are there but ONNX Runtime cannot read them, or they vanished: fetch them again.
      if (e.code == 'MODEL_LOAD' || e.code == 'MODEL') unawaited(store.markCorrupt());
      return BeatLogitsResult.refused(e.code);
    } on MissingPluginException {
      return BeatLogitsResult.refused('unavailable');
    } catch (e) {
      if (kDebugMode) debugPrint('BeatLogitsSource: $e');
      return BeatLogitsResult.refused('error');
    }
  }
}
