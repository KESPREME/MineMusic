// The card's button: a search for the occasion, played as a list.

import 'package:flutter/foundation.dart';

import '../../models/track.dart';
import '../../providers/music_provider.dart';
import '../innertube/innertube_service.dart';

typedef MomentSongSearch = Future<List<Track>> Function(String query);

Future<List<Track>> _search(String query) =>
    InnerTubeService.instance.searchSongs(query, limit: 30);

/// The search behind the button; a test puts a fake here.
@visibleForTesting
MomentSongSearch momentSongSearch = _search;

@visibleForTesting
void debugResetMomentSongSearch() => momentSongSearch = _search;

enum MomentPlay {
  started,

  /// The listener chose something else meanwhile, or put the card away.
  dropped,

  /// No songs to be had: offline, a failed or empty search.
  failed,
}

/// Plays songs for [query]. The listener's latest choice wins: what arrives
/// after they have picked another song is dropped.
Future<MomentPlay> playMomentSongs(
  MusicProvider music,
  String query, {
  required bool Function() stillWanted,
}) async {
  if (music.isOfflineMode) return MomentPlay.failed;
  final before = music.currentTrack?.id;
  var songs = const <Track>[];
  try {
    final found = await momentSongSearch(query)
        .timeout(const Duration(seconds: 15));
    songs = [
      for (final track in found)
        if (track.id.length == 11) track,
    ];
  } catch (e) {
    if (kDebugMode) debugPrint('Moments: search "$query" failed: $e');
  }
  if (!stillWanted() || music.currentTrack?.id != before) {
    return MomentPlay.dropped;
  }
  if (songs.isEmpty) return MomentPlay.failed;
  // Playing the song that is already on would pause it.
  if (music.isPlaying && songs.first.id == music.currentTrack?.id) {
    songs = [...songs.skip(1), songs.first];
  }
  await music.playTrackList(songs);
  return MomentPlay.started;
}
