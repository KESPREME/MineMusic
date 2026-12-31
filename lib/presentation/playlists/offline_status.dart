// lib/presentation/playlists/offline_status.dart
//
// "Is every song of this playlist on the phone?" asked once per playlist, not
// once per row per rebuild.

import '../../models/playlist.dart';
import '../../services/downloads/download_manager.dart';
import 'playlist_query.dart';

class PlaylistOfflineCache {
  /// Per playlist instance (an edit makes a new one): the download revision and
  /// length it was worked out at, and the answer.
  final Expando<(int, int, bool)> _known = Expando();

  bool of(Playlist p, bool Function(String trackId) isDownloaded) {
    final revision = DownloadManager.libraryRevision;
    final length = p.tracks.length;
    final known = _known[p];
    if (known != null && known.$1 == revision && known.$2 == length) {
      return known.$3;
    }
    final value = playlistIsOffline(p, isDownloaded);
    _known[p] = (revision, length, value);
    return value;
  }
}
