// lib/services/lock_screen/lock_screen_service.dart
//
// Keeps the native lock screen player told: its settings, and the current song's
// lyrics. It only listens to the provider. State and buttons go through the
// media session, not through here.

import 'package:flutter/foundation.dart';

import '../../models/lyrics_entry.dart';
import '../../providers/music_provider.dart';
import 'lock_screen_lyrics.dart';
import 'lock_screen_platform.dart';
import 'lock_screen_settings.dart';

class LockScreenService {
  LockScreenService({
    required this.music,
    LockScreenSettings? settings,
    this.platform = const LockScreenPlatform(),
  }) : settings = settings ?? LockScreenSettings.instance;

  final MusicProvider music;
  final LockScreenSettings settings;
  final LockScreenPlatform platform;

  bool _started = false;
  bool _disposed = false;
  (bool, bool)? _sentConfig;
  bool _wasPlaying = false;

  /// What the native side holds: null while nothing has been sent to it.
  (String, List<LyricsEntry>?)? _sentLyrics;

  void start() {
    if (_started || kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    _started = true;
    settings.addListener(_onSettings);
    music.addListener(_onMusic);
    settings.load().then((_) => _onSettings());
  }

  void dispose() {
    _disposed = true;
    if (!_started) return;
    settings.removeListener(_onSettings);
    music.removeListener(_onMusic);
  }

  void _onSettings() {
    if (_disposed || !settings.loaded) return;
    final config = (settings.enabled, settings.showWhilePaused);
    if (config != _sentConfig) {
      _sentConfig = config;
      _configure();
    }
    if (settings.enabled) {
      _sendLyrics();
    } else {
      // The native side drops them when it is turned off.
      _sentLyrics = null;
    }
  }

  /// Runs on every change the provider announces, so it must stay this cheap.
  void _onMusic() {
    if (_disposed || !settings.enabled) return;
    final playing = music.isPlaying;
    // The player service may have been shut down and made again since the last
    // song; telling the native side once more lets it find the new session.
    if (playing && !_wasPlaying) _configure();
    _wasPlaying = playing;
    _sendLyrics();
  }

  void _configure() {
    platform.configure(
      enabled: settings.enabled,
      showWhilePaused: settings.showWhilePaused,
    );
  }

  void _sendLyrics() {
    final track = music.currentTrack;
    final lyrics = music.currentLyrics;
    final next = (track?.id ?? '', lyrics);
    final sent = _sentLyrics;
    if (sent != null && sent.$1 == next.$1 && identical(sent.$2, lyrics)) {
      return;
    }
    _sentLyrics = next;
    platform.setLyrics(lockScreenLyrics(
      trackId: next.$1,
      title: track?.trackName ?? '',
      artist: track?.artistName ?? '',
      lyrics: lyrics,
    ));
  }
}
