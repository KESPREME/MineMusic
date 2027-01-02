// lib/services/app_platform.dart
//
// The few things only the host can answer: which version is installed, which
// ABIs it runs, whether it may install an APK, how hot the phone is, and how to
// leave without being killed. One channel (`mine_music/app`), every call
// guarded - on a desktop, in a test, or before the engine is attached it
// degrades instead of throwing.

import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the OS says about this install.
@immutable
class AppInfo {
  const AppInfo({
    required this.versionName,
    required this.versionCode,
    this.packageName = '',
    this.abis = const [],
    this.sdkInt = 0,
    this.lastUpdateMs,
    this.firstInstallMs,
  });

  /// What a host with no native side reports (tests, desktop). Never a real
  /// release number, so an update check against it always sees something newer.
  static const AppInfo unknown =
      AppInfo(versionName: '0.0.0', versionCode: 0, packageName: 'unknown');

  final String versionName;

  /// The OS build number (`versionCode`). With ABI splits it carries an offset,
  /// which is why updates compare [versionName] first.
  final int versionCode;
  final String packageName;
  final List<String> abis;
  final int sdkInt;
  final int? lastUpdateMs;

  /// Equal to [lastUpdateMs] until the app is first updated.
  final int? firstInstallMs;

  bool get isKnown => this != unknown && versionName != '0.0.0';

  static AppInfo fromMap(Map<Object?, Object?> m) => AppInfo(
        versionName: (m['versionName'] as String?) ?? '0.0.0',
        versionCode: (m['versionCode'] as num?)?.toInt() ?? 0,
        packageName: (m['packageName'] as String?) ?? '',
        abis: [for (final a in (m['abis'] as List?) ?? const []) a.toString()],
        sdkInt: (m['sdkInt'] as num?)?.toInt() ?? 0,
        lastUpdateMs: (m['lastUpdateTime'] as num?)?.toInt(),
        firstInstallMs: (m['firstInstallTime'] as num?)?.toInt(),
      );

  @override
  bool operator ==(Object other) =>
      other is AppInfo &&
      other.versionName == versionName &&
      other.versionCode == versionCode &&
      other.packageName == packageName;

  @override
  int get hashCode => Object.hash(versionName, versionCode, packageName);
}

/// Outcome of asking the system to install an APK.
enum InstallResult {
  /// The system installer is on screen.
  started,

  /// "Install unknown apps" is off for this app; the settings page was opened.
  needsPermission,

  /// Not Android, or the file is not where it should be.
  unavailable,
}

/// Whether Android would accept an APK over this install, asked before the
/// installer opens: its own answer to a mismatch is a bare "App not installed".
enum ApkVerdict {
  ok,

  /// A different app.
  otherApp,

  /// Signed with a different key than this install.
  otherSigner,

  /// An older build than this install.
  older,

  /// Not an APK Android can read.
  unreadable,

  /// The host could not say; let the installer decide.
  unknown,
}

class AppPlatform {
  AppPlatform._();

  static const bridge = 'com.example.music_streaming_app';
  static const standard = 'io.github.kespreme.minemusic';
  static String applicationId = standard;
  static String launchMove = '';

  // A car can start the engine without an Activity or its method channel.
  static Future<void> loadIdentity() async {
    if (!Platform.isAndroid) return;
    try {
      final files = await getApplicationSupportDirectory();
      final lines = await File('${files.path}/identity').readAsLines();
      final id = lines.first;
      if (id != standard && id != bridge) throw const FormatException();
      applicationId = id;
      launchMove = lines.length > 1 ? lines.last : '';
    } catch (_) {
      // The Activity can answer if the startup marker could not be written.
      final info = await _loadInfo();
      if (info.packageName == bridge) applicationId = bridge;
    }
  }

  @visibleForTesting
  static MethodChannel channel = const MethodChannel('mine_music/app');

  static Future<AppInfo>? _info;

  /// The installed version. Cached; asks the host once.
  static Future<AppInfo> info() => _info ??= _loadInfo();

  /// Forget the cached answer (a test, or right after an update).
  @visibleForTesting
  static void resetCache() => _info = null;

  static Future<AppInfo> _loadInfo() async {
    try {
      final m = await channel.invokeMapMethod<Object?, Object?>('appInfo');
      if (m == null) return AppInfo.unknown;
      return AppInfo.fromMap(m);
    } catch (_) {
      return AppInfo.unknown;
    }
  }

  /// Bytes free on the volume holding [path], or null when the host cannot say.
  static Future<int?> freeBytes(String path) async {
    try {
      return await channel.invokeMethod<int>('freeBytes', {'path': path});
    } catch (_) {
      return null;
    }
  }

  /// Sends the task to the background, as Spotify and YouTube Music do on back
  /// from their root screen. Finishing the activity instead forgets the Flutter
  /// view and makes the next launch a cold one. Falls back to the normal exit
  /// when the host cannot.
  static Future<void> leaveApp() async {
    var moved = false;
    try {
      moved = await channel.invokeMethod<bool>('moveToBack') ?? false;
    } catch (_) {}
    if (!moved) await SystemNavigator.pop();
  }

  static Future<bool> canInstall() async {
    try {
      return await channel.invokeMethod<bool>('canInstall') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openInstallSettings() async {
    try {
      await channel.invokeMethod<void>('openInstallSettings');
    } catch (_) {}
  }

  /// How hot the phone is: `PowerManager.THERMAL_STATUS_*`, 0 (none) to 6
  /// (shutdown). Null when the host cannot say (not Android, no engine, an
  /// error), which callers read as "cool". Android below 10 answers 0.
  static Future<int?> thermalStatus() async {
    try {
      return await channel.invokeMethod<int>('thermalStatus');
    } catch (_) {
      return null;
    }
  }

  /// The wallpaper's colour ramps (Android 12+), by name: `accent1`..`accent3`,
  /// `neutral1`, `neutral2`, each 13 ARGB shades from 0 to 1000. Null elsewhere.
  static Future<Map<Object?, Object?>?> systemPalette() async {
    try {
      return await channel
          .invokeMapMethod<Object?, Object?>('systemPalette');
    } catch (_) {
      return null;
    }
  }

  static void Function(int status)? _onThermal;
  static void Function(bool on)? _onScreenReader;

  /// Calls [listener] with the status each time the host reports a change
  /// (`thermalChanged`), until it is replaced or cleared with null.
  static void listenForThermalChanges(void Function(int status)? listener) {
    _onThermal = listener;
    _listen();
  }

  /// Whether a screen reader is exploring by touch. Null when the host cannot
  /// say.
  static Future<bool?> screenReader() async {
    try {
      return await channel.invokeMethod<bool>('screenReader');
    } catch (_) {
      return null;
    }
  }

  /// As [listenForThermalChanges], for `screenReaderChanged`.
  static void listenForScreenReaderChanges(void Function(bool on)? listener) {
    _onScreenReader = listener;
    _listen();
  }

  /// The channel has one handler for everything the host pushes.
  static void _listen() {
    try {
      channel.setMethodCallHandler(
          _onThermal == null && _onScreenReader == null
              ? null
              : (call) async {
                  final value = call.arguments;
                  if (call.method == 'thermalChanged' && value is int) {
                    _onThermal?.call(value);
                  } else if (call.method == 'screenReaderChanged' &&
                      value is bool) {
                    _onScreenReader?.call(value);
                  }
                  return null;
                });
    } catch (_) {
      // No binding yet (a plain test): there is no host to hear from.
    }
  }

  /// Whether the APK at [path] could replace this install.
  static Future<ApkVerdict> checkApk(String path) async {
    try {
      final r = await channel.invokeMethod<String>('checkApk', {'path': path});
      return switch (r) {
        'ok' => ApkVerdict.ok,
        'other_app' => ApkVerdict.otherApp,
        'other_signer' => ApkVerdict.otherSigner,
        'older' => ApkVerdict.older,
        'unreadable' => ApkVerdict.unreadable,
        _ => ApkVerdict.unknown,
      };
    } catch (_) {
      return ApkVerdict.unknown;
    }
  }

  /// Hands [path] to the system installer. Only files under the app's cache
  /// `updates/` folder are accepted by the host.
  static Future<InstallResult> installApk(String path) async {
    try {
      final r = await channel.invokeMethod<String>('install', {'path': path});
      return switch (r) {
        'started' => InstallResult.started,
        'needs_permission' => InstallResult.needsPermission,
        _ => InstallResult.unavailable,
      };
    } catch (_) {
      return InstallResult.unavailable;
    }
  }
}
