// lib/services/thermal_service.dart
//
// How hot the phone is, as Android's PowerManager reports it. A phone held at
// THERMAL_STATUS_SEVERE misses the vsync of every frame, so at that level the
// app stops the work nobody is waiting for: a new background analysis, a
// decorative loop. It is the same rule BitChord applies before it starts an
// audio analysis.
//
// The host answers `thermalStatus` once and pushes `thermalChanged` when the OS
// reports a change (both on `mine_music/app`, see AppChannel.java and
// AppPlatform). Anything short of a real answer - not Android, Android below
// 10, no engine, a host that errors - reads as cool: the app never throttles on
// a guess.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_platform.dart';

/// `PowerManager.THERMAL_STATUS_*`, in the OS's own order (0 to 6).
enum ThermalStatus {
  none,
  light,
  moderate,
  severe,
  critical,
  emergency,
  shutdown;

  /// The OS is throttling already: optional work should not start.
  bool get isSevere => index >= severe.index;

  /// The status for an OS code. A reply it cannot read means cool; a code past
  /// the last one this app knows (a newer OS) is the hottest there is.
  static ThermalStatus fromCode(Object? code) {
    if (code is! num) return none;
    final i = code.toInt();
    if (i < 0) return none;
    return i >= values.length ? shutdown : values[i];
  }
}

class ThermalService {
  ThermalService({bool? supported}) : _supported = supported ?? hostSupported;

  /// The app-wide service. The first reader starts it.
  static final ThermalService instance = () {
    final service = ThermalService();
    unawaited(service.start());
    return service;
  }();

  /// Only Android reports a thermal status.
  static bool get hostSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final bool _supported;
  final ValueNotifier<ThermalStatus> _status =
      ValueNotifier<ThermalStatus>(ThermalStatus.none);

  bool _started = false;
  bool _disposed = false;

  /// The current status. [ThermalStatus.none] until the host has said otherwise.
  ValueListenable<ThermalStatus> get status => _status;

  bool get isSevere => _status.value.isSevere;

  /// Asks the host for the status and listens for changes. Idempotent, and it
  /// never throws: a host that cannot answer leaves the status at none.
  Future<void> start() async {
    if (_started || _disposed || !_supported) return;
    _started = true;
    AppPlatform.listenForThermalChanges(_set);
    await refresh();
  }

  /// Reads the status from the host once more. The OS listener goes when the
  /// activity is destroyed, but the engine can live on (audio_service keeps it
  /// so playback survives the UI), so a status heard earlier may be stale for as
  /// long as it runs. Never throws; a host that cannot answer changes nothing.
  Future<void> refresh() async {
    if (_disposed || !_supported) return;
    final code = await AppPlatform.thermalStatus();
    if (code != null) _set(code);
  }

  void _set(int code) {
    if (_disposed) return;
    _status.value = ThermalStatus.fromCode(code);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_started) AppPlatform.listenForThermalChanges(null);
    _status.dispose();
  }
}
