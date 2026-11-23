// lib/services/transition/native_mixer.dart
//
// Dart side of AutoMix v2's native mixer: the `mine_music/mixer` channel
// (MixerChannel.java) in front of the audio-sink hook that lives in the vendored
// just_audio plugin (packages/just_audio, see PATCHES.md there).
//
// P1a only carries the switches and the liveness checks. The mix itself arrives
// in P1b.
//
// Everything is guarded. Off Android, or when the host has no such channel, or
// when the platform throws, a call does nothing and reads as "not available":
// the legacy two-deck engine keeps working exactly as before, so no caller needs
// a try/catch and no failure here can reach playback.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What `ping` reports.
@immutable
class MixerInfo {
  const MixerInfo({
    required this.apiVersion,
    required this.nativeLoaded,
    required this.nativeVersion,
    required this.autoMixMode,
    required this.dump,
    required this.sessions,
  });

  /// The channel contract version (MixerChannel.API_VERSION).
  final int apiVersion;

  /// Whether libminemix.so loaded on this device.
  final bool nativeLoaded;

  /// The library's version string, null when it is not loaded.
  final String? nativeVersion;

  /// Whether offload is currently held off for AutoMix.
  final bool autoMixMode;

  /// Whether the debug PCM dump is on.
  final bool dump;

  /// Audio session ids that currently have a hooked sink.
  final List<int> sessions;

  static MixerInfo? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final sessions = raw['sessions'];
    return MixerInfo(
      apiVersion: (raw['apiVersion'] as num?)?.toInt() ?? 0,
      nativeLoaded: raw['nativeLoaded'] == true,
      nativeVersion: raw['nativeVersion'] as String?,
      autoMixMode: raw['autoMixMode'] == true,
      dump: raw['dump'] == true,
      sessions: sessions is List
          ? [
              for (final s in sessions)
                if (s is num) s.toInt()
            ]
          : const <int>[],
    );
  }

  @override
  String toString() => 'MixerInfo(api $apiVersion, native '
      '${nativeLoaded ? nativeVersion : 'not loaded'}, autoMix $autoMixMode, '
      'dump $dump, sessions $sessions)';
}

class NativeMixer {
  /// [channel] and [isAndroid] are injectable for tests.
  NativeMixer({MethodChannel? channel, bool Function()? isAndroid})
      : _channel = channel ?? const MethodChannel('mine_music/mixer'),
        _isAndroid = isAndroid ?? _defaultIsAndroid;

  static bool _defaultIsAndroid() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const Duration _timeout = Duration(seconds: 4);

  final MethodChannel _channel;
  final bool Function() _isAndroid;

  /// Liveness and state of the native side; null when unavailable.
  Future<MixerInfo?> ping() async {
    final raw = await _invoke<Object?>('ping');
    return MixerInfo.fromMap(raw);
  }

  /// While on, the sink reports offload unsupported so ExoPlayer decodes to PCM
  /// (offloaded audio never reaches a PCM sink). Effective from the next stream
  /// configuration. Returns whether the native side acknowledged.
  Future<bool> setAutoMixMode(bool enabled) =>
      _acknowledged('setAutoMixMode', {'enabled': enabled});

  /// Debug: dump the PCM each sink receives to `<cache>/mixdump` (60 s per file).
  /// Returns whether the native side acknowledged.
  Future<bool> setDump(bool enabled) =>
      _acknowledged('setDump', {'enabled': enabled});

  /// Runs the native self-test (a Signalsmith stretcher on a test tone) and
  /// returns its report, null when unavailable. See [selfTestPassed].
  Future<String?> selfTest() => _invoke<String>('selfTest');

  /// Whether a [selfTest] report is a pass.
  static bool selfTestPassed(String? report) =>
      report != null && report.startsWith('ok');

  Future<bool> _acknowledged(String method, Map<String, Object?> args) async {
    if (!_isAndroid()) return false;
    try {
      await _channel.invokeMethod<void>(method, args).timeout(_timeout);
      return true;
    } catch (e) {
      _note(method, e);
      return false;
    }
  }

  Future<T?> _invoke<T>(String method) async {
    if (!_isAndroid()) return null;
    try {
      return await _channel.invokeMethod<T>(method).timeout(_timeout);
    } catch (e) {
      _note(method, e);
      return null;
    }
  }

  static void _note(String method, Object error) {
    if (kDebugMode) debugPrint('NativeMixer.$method: $error');
  }
}
