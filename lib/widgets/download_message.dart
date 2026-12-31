// lib/widgets/download_message.dart
//
// What "Download" on a whole album or playlist says: how many songs it will
// really fetch, or why none.

import '../models/track.dart';
import '../providers/music_provider.dart';

const String kNoSongsYet = 'No songs here yet';

extension DownloadTodo on MusicProvider {
  /// The songs of [tracks] that are not on the phone already.
  List<Track> notYetDownloaded(List<Track> tracks) =>
      [for (final t in tracks) if (t.source != 'local' && !isTrackDownloadedSync(t.id)) t];
}

String downloadMessage(List<Track> tracks, List<Track> todo) {
  if (tracks.isEmpty) return kNoSongsYet;
  if (todo.isEmpty) return 'Already downloaded';
  return 'Downloading ${todo.length} ${todo.length == 1 ? 'song' : 'songs'}';
}
