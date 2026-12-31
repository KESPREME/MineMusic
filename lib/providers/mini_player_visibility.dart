// Whether the mini player's bar is up: what the listener chose in Settings and
// whether they swiped it away. Every reader that decides about the bar asks
// here. `MusicProvider.hideMiniPlayer` is another matter and belongs to the
// pages and sheets that need the room for a while.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'music_provider.dart';

enum MiniPlayerMode { always, whilePlaying, hidden }

class MiniPlayerVisibility extends ChangeNotifier {
  /// What the app and its settings share.
  static final MiniPlayerVisibility instance = MiniPlayerVisibility();

  /// How long "Only while playing" waits after the sound stops, so that
  /// buffering or a change of song does not flash the bar away.
  static const Duration grace = Duration(seconds: 2);

  static const String _modeKey = 'mini_player_mode';

  MiniPlayerMode _mode = MiniPlayerMode.always;
  bool _dismissed = false;

  MusicProvider? _music;

  /// Sounding, or so recently that it still counts.
  bool _sounding = false;
  Timer? _wait;

  MiniPlayerMode get mode => _mode;

  /// Swiped away, until the listener starts something or asks for it.
  bool get dismissed => _dismissed;

  /// The preference and the dismissal alone.
  bool get allows =>
      !_dismissed &&
      switch (_mode) {
        MiniPlayerMode.always => true,
        MiniPlayerMode.whilePlaying => _sounding,
        MiniPlayerMode.hidden => false,
      };

  /// Whether the bar is shown.
  bool shows(MusicProvider music) =>
      music.currentTrack != null && !music.hideMiniPlayer && allows;

  /// Whether the Now playing button stands in for the bar.
  bool offersNowPlaying(MusicProvider music) =>
      music.currentTrack != null && !allows;

  /// The Now playing button: the bar comes back and the player opens.
  void open(MusicProvider music) {
    restore();
    music.setPlayerExpanded(true);
  }

  /// Watches [music] for what "Only while playing" goes by. Safe in build.
  void follow(MusicProvider music) {
    if (identical(music, _music)) return;
    _music?.removeListener(_onMusic);
    _music = music..addListener(_onMusic);
    _stopWaiting();
    _sounding = _soundOf(music);
  }

  static bool _soundOf(MusicProvider music) =>
      music.isPlaying || music.isLoadingTrack;

  void _onMusic() {
    if (_soundOf(_music!)) {
      _stopWaiting();
      _setSounding(true);
    } else if (_mode != MiniPlayerMode.whilePlaying) {
      _setSounding(false);
    } else if (_sounding) {
      _wait ??= Timer(grace, () {
        _wait = null;
        _setSounding(false);
      });
    }
  }

  void _stopWaiting() {
    _wait?.cancel();
    _wait = null;
  }

  void _setSounding(bool value) {
    final before = allows;
    _sounding = value;
    if (allows != before) notifyListeners();
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(_modeKey);
    _mode = MiniPlayerMode.values.asNameMap()[name] ?? MiniPlayerMode.always;
    notifyListeners();
  }

  Future<void> setMode(MiniPlayerMode value) async {
    if (value == _mode) return;
    _mode = value;
    // A choice made on a paused song counts at once.
    _stopWaiting();
    final music = _music;
    if (music != null) _sounding = _soundOf(music);
    notifyListeners();
    await (await SharedPreferences.getInstance())
        .setString(_modeKey, value.name);
  }

  void dismiss() {
    if (_dismissed) return;
    _dismissed = true;
    notifyListeners();
  }

  /// Undo, the Now playing button, or a song the listener started.
  void restore() {
    if (!_dismissed) return;
    _dismissed = false;
    notifyListeners();
  }

  @visibleForTesting
  void debugReset() {
    _stopWaiting();
    _music?.removeListener(_onMusic);
    _music = null;
    _mode = MiniPlayerMode.always;
    _dismissed = false;
    _sounding = false;
  }
}
