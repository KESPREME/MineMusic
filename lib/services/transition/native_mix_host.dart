// lib/services/transition/native_mix_host.dart
//
// The engine's native collaborator wired to the real parts: the player (AudioService) for the
// window and the audio session, the mixer channel for the renderer, and the app for "where is
// this song's file".

import 'package:flutter/foundation.dart';

import '../audio_service.dart';
import 'mix_plan.dart';
import 'native_mix_port.dart';
import 'native_mixer.dart';

class NativeMixHost implements NativeMixPort {
  NativeMixHost({
    required AudioService audio,
    required NativeMixer mixer,
    required Future<String?> Function(String trackId) fileFor,
    required Future<NativePrefetch> Function(String trackId, Duration? timeout) prefetchFor,
  })  : _audio = audio,
        _mixer = mixer,
        _fileFor = fileFor,
        _prefetchFor = prefetchFor;

  final AudioService _audio;
  final NativeMixer _mixer;
  final Future<String?> Function(String trackId) _fileFor;
  final Future<NativePrefetch> Function(String trackId, Duration? timeout) _prefetchFor;

  /// The flag, on Android (the sink hook and the renderer are Android's).
  @override
  bool get enabled =>
      kAutomixNative && _audio.nativeMix && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  int? get sessionId => _audio.audioSessionId;

  @override
  Future<String?> incomingFile(String trackId) => _fileFor(trackId);

  @override
  Future<NativePrefetch> prefetchIncoming(String trackId, {Duration? timeout}) =>
      _prefetchFor(trackId, timeout);

  @override
  String? get lastArmFailure => _mixer.lastArmFailure;

  @override
  Future<NativeArmResult?> arm(MixPlan plan, {required int sessionId, required String inFile}) =>
      _mixer.arm(plan, sessionId: sessionId, inFile: inFile);

  @override
  Future<void> abort({required int sessionId, String reason = 'abort'}) =>
      _mixer.abort(sessionId: sessionId, reason: reason);

  @override
  Stream<NativeMixEvent> get events => _mixer.events;

  @override
  Future<bool> clipNext({required String nextId, required String file, required Duration start}) =>
      _audio.clipNextForNativeMix(nextId: nextId, file: file, start: start);

  @override
  Future<void> restoreNext() => _audio.restoreNextAfterNativeMix();
}
