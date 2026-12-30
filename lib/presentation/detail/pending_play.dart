import '../../providers/music_provider.dart';

enum DetailPlay { inOrder, shuffled }

/// Play or Shuffle pressed before the songs are there.
class PendingPlay {
  DetailPlay? _asked;
  String? _playingThen;

  DetailPlay? get asked => _asked;

  void remember(DetailPlay play, MusicProvider provider) {
    _asked = play;
    _playingThen = provider.currentTrack?.id;
  }

  /// What was asked for, once. Null when the listener has started something
  /// else since: the latest intent wins (PRINCIPLES P5).
  DetailPlay? take(MusicProvider provider) {
    final asked = _asked;
    _asked = null;
    return provider.currentTrack?.id == _playingThen ? asked : null;
  }

  void drop() => _asked = null;
}
