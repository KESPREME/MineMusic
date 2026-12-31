// What the queue's "Save as playlist" keeps and calls it. Both themes use it.

import 'package:flutter/widgets.dart' show StringCharacters;

import '../../models/track.dart';
import '../../providers/music_provider.dart';

/// Whether there is anything up next to keep. Autoplay's suggestions are not
/// in the queue.
bool canSaveQueue(MusicProvider music) =>
    music.queue.isNotEmpty || music.upcomingCollection.isNotEmpty;

/// The song playing and what is up next, in the order it will play. Each song
/// once, as a playlist keeps it, so that the sheet counts what will be saved.
List<Track> queuePlaylistTracks(MusicProvider music) {
  final seen = <String>{};
  return [
    if (music.currentTrack case final now?) now,
    ...music.queue,
    ...music.upcomingCollection,
  ].where((track) => seen.add(track.id)).toList();
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// The name the list being played has, else "Queue, 31 Dec". As long as the
/// name field takes.
String queuePlaylistName(MusicProvider music, DateTime now) {
  final name = music.collectionName?.trim() ?? '';
  if (name.isEmpty) return 'Queue, ${now.day} ${_months[now.month - 1]}';
  return name.characters.take(60).toString();
}
