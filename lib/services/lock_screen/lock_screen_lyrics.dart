// lib/services/lock_screen/lock_screen_lyrics.dart
//
// The current song's lines as the native player takes them: when each starts and
// ends, its words, and which entries are breaks in the singing. The player
// follows the song's position itself.

import '../../models/lyrics_entry.dart';

/// [lyrics] null, empty or untimed gives no lines, and the player then offers no
/// lyrics button: there is nothing it could follow line by line.
Map<String, Object> lockScreenLyrics({
  required String trackId,
  required String title,
  required String artist,
  required List<LyricsEntry>? lyrics,
}) {
  final lines = <Map<String, Object>>[];
  // The same test the lyrics screen uses for "synced".
  if (lyrics != null && lyrics.any((e) => e.timeMs > 0)) {
    var inBreak = false;
    for (var i = 0; i < lyrics.length; i++) {
      final entry = lyrics[i];
      final gap = entry.isMusicalBreak;
      // Several break markers in a row are one break.
      if (gap && inBreak) continue;
      inBreak = gap;
      final next = i + 1 < lyrics.length ? lyrics[i + 1].timeMs : entry.timeMs;
      lines.add({
        'start': entry.timeMs,
        'end': entry.endMs ?? next,
        'text': gap ? '' : entry.text.trim(),
        'gap': gap,
      });
    }
  }
  return {
    'trackId': trackId,
    'title': title,
    'artist': artist,
    'lines': lines,
  };
}
