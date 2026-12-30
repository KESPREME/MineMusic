// lib/services/lock_screen/lock_screen_platform.dart
//
// The one channel to the native lock screen player (`mine_music/lock_screen`,
// android/.../lockscreen/LockScreenChannel.java). Every call is guarded: on
// another platform, in a test or before the engine is attached it degrades
// instead of throwing.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class LockScreenPlatform {
  const LockScreenPlatform([this.channel = const MethodChannel(channelName)]);

  static const String channelName = 'mine_music/lock_screen';

  final MethodChannel channel;

  /// Whether Android lets the app open a screen from the background
  /// ("Display over other apps").
  Future<bool> canDrawOverlays() => _ask('canDrawOverlays');

  /// Opens Android's page for that permission. False when nothing opened.
  Future<bool> openAccessSettings() => _ask('openAccessSettings');

  Future<void> configure({
    required bool enabled,
    required bool showWhilePaused,
  }) =>
      _send('configure', {
        'enabled': enabled,
        'showWhilePaused': showWhilePaused,
      });

  Future<void> setLyrics(Map<String, Object> payload) =>
      _send('setLyrics', payload);

  Future<bool> _ask(String method) async {
    try {
      return await channel.invokeMethod<bool>(method) ?? false;
    } catch (e) {
      debugPrint('Lock screen $method failed: $e');
      return false;
    }
  }

  Future<void> _send(String method, Map<String, Object> arguments) async {
    try {
      await channel.invokeMethod<void>(method, arguments);
    } catch (e) {
      debugPrint('Lock screen $method failed: $e');
    }
  }
}
