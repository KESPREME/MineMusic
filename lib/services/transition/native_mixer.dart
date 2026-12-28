// lib/services/transition/native_mixer.dart
//
// Dart side of AutoMix v2's native mixer: the `mine_music/mixer` channel
// (MixerChannel.java) in front of the audio-sink hook that lives in the vendored
// just_audio plugin (packages/just_audio, see PATCHES.md there).
//
// The channel carries the switches and liveness checks (P1a) and, from P1c, the mix itself:
// [arm] decodes the incoming region and hands a renderer to the sink of the playing session,
// [abort] takes it back, and [events] says what the sink did with it (started, handoff, done,
// aborted) - the same moments the legacy engine's timers used to decide.
//
// Everything is guarded. Off Android, or when the host has no such channel, or
// when the platform throws, a call does nothing and reads as "not available":
// the legacy two-deck engine keeps working exactly as before, so no caller needs
// a try/catch and no failure here can reach playback.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'mix_plan.dart';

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

/// What an armed mix reports: where the incoming song continues, and the mix's length.
@immutable
class NativeArmResult {
  const NativeArmResult({
    required this.resumeMs,
    required this.mixMs,
    required this.handoffMs,
    this.latencyFrames = 0,
    this.mixFrames = 0,
    this.sampleRate = 0,
    this.decodeMs = 0,
  });

  /// Where the incoming song continues in its own file, ms: the clip start of the
  /// item that follows the outgoing song in the player's window.
  final double resumeMs;
  final int mixMs;
  final int handoffMs;
  final int latencyFrames;
  final int mixFrames;
  final int sampleRate;
  final int decodeMs;

  static NativeArmResult? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final resume = raw['resumeMs'];
    if (resume is! num) return null;
    return NativeArmResult(
      resumeMs: resume.toDouble(),
      mixMs: (raw['mixMs'] as num?)?.toInt() ?? 0,
      handoffMs: (raw['handoffMs'] as num?)?.toInt() ?? 0,
      latencyFrames: (raw['latencyFrames'] as num?)?.toInt() ?? 0,
      mixFrames: (raw['mixFrames'] as num?)?.toInt() ?? 0,
      sampleRate: (raw['sampleRate'] as num?)?.toInt() ?? 0,
      decodeMs: (raw['decodeMs'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  String toString() => 'NativeArmResult(resume ${resumeMs.toStringAsFixed(1)} ms, '
      'mix $mixMs ms, handoff $handoffMs ms, decode $decodeMs ms)';
}

enum NativeMixEventType {
  /// The renderer took over: the mix is audible from here.
  started,

  /// The mix reached the plan's handoff time.
  handoff,

  /// The stream is back in pass-through: the incoming song plays on its own.
  done,

  /// The mix was cut short ([NativeMixEvent.reason]).
  aborted;

  static NativeMixEventType? fromName(Object? name) {
    for (final t in values) {
      if (t.name == name) return t;
    }
    return null;
  }
}

/// Something the sink did with the armed mix.
@immutable
class NativeMixEvent {
  const NativeMixEvent({
    required this.type,
    required this.id,
    this.sessionId,
    this.reason,
    this.info = const <String, Object?>{},
  });

  final NativeMixEventType type;

  /// The plan's id, as armed.
  final String id;
  final int? sessionId;
  final String? reason;

  /// Numbers the sink logged for the mix (takeoverFrame, lagFrames, limiterDb, underruns, ...).
  final Map<String, Object?> info;

  static NativeMixEvent? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final type = NativeMixEventType.fromName(raw['type']);
    if (type == null) return null;
    final info = raw['info'];
    return NativeMixEvent(
      type: type,
      id: (raw['id'] as String?) ?? '',
      sessionId: (raw['sessionId'] as num?)?.toInt(),
      reason: raw['reason'] as String?,
      info: info is Map ? info.cast<String, Object?>() : const <String, Object?>{},
    );
  }

  @override
  String toString() => 'NativeMixEvent(${type.name} $id${reason == null ? '' : ' $reason'})';
}

/// The startup switches a build's `AUTOMIX_*` defines ask for, applied before the first stream
/// configuration: AutoMix mode (holds offload off so the sink sees PCM) and the debug PCM dump.
Future<void> applyAutomixDefines(
  NativeMixer mixer, {
  required bool nativeMix,
  required bool dump,
}) async {
  if (nativeMix) await mixer.setAutoMixMode(true);
  if (dump) await mixer.setDump(true);
}

class NativeMixer {
  /// [channel] and [isAndroid] are injectable for tests.
  NativeMixer({MethodChannel? channel, bool Function()? isAndroid})
      : _channel = channel ?? const MethodChannel('mine_music/mixer'),
        _isAndroid = isAndroid ?? _defaultIsAndroid;

  /// The app's one mixer.
  static final NativeMixer shared = NativeMixer();

  static bool _defaultIsAndroid() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const Duration _timeout = Duration(seconds: 4);

  /// Arming decodes up to half a minute of audio, and gives up after this long. The engine arms 30 s
  /// ahead and takes the pair back by itself when the takeover gets near, so a slow phone is
  /// given the time it needs (1.5 s refused pairs that had 20 s to spare; a OnePlus 13R took up
  /// to 4.7 s for a 24 s mix).
  static const int armBudgetMs = 10000;

  /// The guard against a channel that never answers.
  static const Duration _armTimeout = Duration(milliseconds: armBudgetMs + 2000);

  /// How much of the incoming song beyond the mix the native side decodes (for the splice).
  static const int regionSlackMs = 500;

  final MethodChannel _channel;
  final bool Function() _isAndroid;

  StreamController<NativeMixEvent>? _events;

  /// Why the last [arm] returned null (the native side's reason code, or `unavailable`).
  String? lastArmFailure;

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

  /// Debug: dump the PCM each sink receives to `<cache>/mixdump` (60 s per file), and the
  /// post-render PCM of each mix to `<cache>/mixdump/render`.
  /// Returns whether the native side acknowledged.
  Future<bool> setDump(bool enabled) =>
      _acknowledged('setDump', {'enabled': enabled});

  /// Runs the native self-test (a Signalsmith stretcher on a test tone) and
  /// returns its report, null when unavailable. See [selfTestPassed].
  Future<String?> selfTest() => _invoke<String>('selfTest');

  /// Whether a [selfTest] report is a pass.
  static bool selfTestPassed(String? report) =>
      report != null && report.startsWith('ok');

  /// How much of the incoming song the renderer needs for [plan]: what the mix consumes (the
  /// integral of the plan's rate over the mix) plus [regionSlackMs].
  static int regionMsFor(MixPlan plan) {
    final consumed = plan.inRate.integralTo(plan.mixEndMs, whenEmpty: 1.0);
    return consumed.ceil() + regionSlackMs;
  }

  /// Arms [plan] on the sink of audio session [sessionId]: decodes the incoming region from
  /// [inFile], opens the renderer and hands it over. Null when anything refused (see
  /// [lastArmFailure]); the caller then uses the legacy engine for this transition. [partial]: [inFile]
  /// holds only the first bytes of the song (a head file): a region that runs past its end is refused
  /// as `b_short`.
  ///
  /// The takeover is the plan's own, on the song's clock. That is also the sink's clock, even when
  /// the playing item is a clip an earlier native mix resumed: ExoPlayer stamps a clipped item's
  /// buffers with the file's time (the clip start included), and the sink's media time is that
  /// stamp minus the stream offset. Shifting the takeover by the clip start put it that far into
  /// the past (device run 2, T2: `outcome=late` 20 ms after arming).
  Future<NativeArmResult?> arm(
    MixPlan plan, {
    required int sessionId,
    required String inFile,
    bool partial = false,
  }) async {
    lastArmFailure = 'unavailable';
    if (!_isAndroid()) return null;
    try {
      final raw = await _channel.invokeMethod<Object?>('arm', <String, Object?>{
        'sessionId': sessionId,
        'id': plan.id,
        'type': plan.type.code,
        'plan': plan.encode(),
        'inFile': inFile,
        'takeoverMs': plan.takeoverMs,
        'cueMs': plan.cueMs,
        'handoffMs': plan.handoffMs,
        'regionMs': regionMsFor(plan),
        'partial': partial,
        'budgetMs': armBudgetMs,
      }).timeout(_armTimeout);
      final result = NativeArmResult.fromMap(raw);
      lastArmFailure = result == null ? 'reply' : null;
      return result;
    } on PlatformException catch (e) {
      lastArmFailure = e.code;
      _note('arm', '${e.code}: ${e.message}');
      return null;
    } catch (e) {
      lastArmFailure = 'unavailable';
      _note('arm', e);
      return null;
    }
  }

  /// Abandons the armed or running mix of [sessionId]. The sink ramps a mix that is audible out
  /// over 120 ms; one that is not simply stops. Never throws.
  Future<void> abort({required int sessionId, String reason = 'abort'}) async {
    if (!_isAndroid()) return;
    try {
      await _channel.invokeMethod<void>('abort', <String, Object?>{
        'sessionId': sessionId,
        'reason': reason,
      }).timeout(_timeout);
    } catch (e) {
      _note('abort', e);
    }
  }

  /// What the sink does with an armed mix. Listening installs the channel's call handler (the
  /// native side calls `event`); the stream is broadcast and never errors.
  Stream<NativeMixEvent> get events {
    var controller = _events;
    if (controller == null) {
      controller = _events = StreamController<NativeMixEvent>.broadcast();
      _channel.setMethodCallHandler(_onCall);
    }
    return controller.stream;
  }

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'event') return null;
    final event = NativeMixEvent.fromMap(call.arguments);
    if (event != null) _events?.add(event);
    return null;
  }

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
