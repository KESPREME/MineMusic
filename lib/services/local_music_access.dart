// lib/services/local_music_access.dart
//
// Access to the music on this phone. Looking never shows a dialog; only
// [request] does, and only the listener's own tap calls it.
//
// "Granted" is what on_audio_query says, not what permission_handler says: the
// plugin wants audio AND photos from Android 13 (read and write storage before),
// and a query without them answers twice on the host side.

import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

enum LocalAccess {
  granted,
  denied,

  /// Refused for good: only the system's settings can change it.
  blocked,
}

class LocalAccessNeeded implements Exception {
  const LocalAccessNeeded();

  @override
  String toString() => 'Storage/Media permission needed';
}

class LocalMusicAccess {
  LocalMusicAccess({
    bool? android,
    bool? ios,
    Future<int> Function()? sdk,
    Future<bool> Function()? status,
    Future<bool> Function()? pluginRequest,
    Future<Map<ph.Permission, ph.PermissionStatus>> Function(
            List<ph.Permission>)?
        ask,
    Future<void> Function()? settings,
  })  : _android = android ?? (!kIsWeb && Platform.isAndroid),
        _ios = ios ?? (!kIsWeb && Platform.isIOS),
        _sdk = sdk ?? _readSdk,
        _status = status ?? OnAudioQuery().permissionsStatus,
        _pluginRequest = pluginRequest ?? OnAudioQuery().permissionsRequest,
        _ask = ask ?? ((wanted) => wanted.request()),
        _settings = settings ?? ph.openAppSettings;

  /// Replaced by tests.
  static LocalMusicAccess instance = LocalMusicAccess();

  final bool _android;
  final bool _ios;
  final Future<int> Function() _sdk;
  final Future<bool> Function() _status;
  final Future<bool> Function() _pluginRequest;
  final Future<Map<ph.Permission, ph.PermissionStatus>> Function(
      List<ph.Permission>) _ask;
  final Future<void> Function() _settings;

  static Future<int> _readSdk() async =>
      (await DeviceInfoPlugin().androidInfo).version.sdkInt;

  /// Never asks. Elsewhere than a phone there is nothing to grant.
  Future<bool> granted() async {
    if (!_android && !_ios) return true;
    try {
      return await _status();
    } catch (e) {
      debugPrint('LocalMusicAccess: status unknown: $e');
      return false;
    }
  }

  Future<LocalAccess> request() async {
    if (await granted()) return LocalAccess.granted;
    try {
      final modern = _android && await _sdk() >= 33;
      final answers = await _ask([
        if (_ios)
          ph.Permission.mediaLibrary
        else if (modern) ...[
          ph.Permission.audio,
          ph.Permission.photos,
        ] else
          ph.Permission.storage,
      ]);
      if (await granted()) return LocalAccess.granted;
      if (answers.values.any((s) => s.isPermanentlyDenied || s.isRestricted)) {
        return LocalAccess.blocked;
      }
      // Before 13 the plugin also wants write, which only its own request asks
      // for. Read is granted by now, so Android adds it without a dialog.
      if (_android && !modern && answers.values.every((s) => s.isGranted)) {
        await _pluginRequest();
        if (await granted()) return LocalAccess.granted;
      }
    } catch (e) {
      // A second tap while the dialog is up lands here.
      debugPrint('LocalMusicAccess: request failed: $e');
    }
    return LocalAccess.denied;
  }

  Future<void> openSettings() async {
    try {
      await _settings();
    } catch (e) {
      debugPrint('LocalMusicAccess: could not open settings: $e');
    }
  }
}
