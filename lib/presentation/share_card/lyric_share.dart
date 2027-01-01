// A few lines of a lyric as a picture: the words large over the cover's colours,
// with the song and the artist named. Never more than [kMostShared] lines: a
// quotation, not the song.

import '../../models/lyrics_entry.dart';
import '../../models/track.dart';
import 'share_card.dart';
import 'share_card_renderer.dart';
import 'share_picture.dart';

const int kMostShared = 4;

/// The sung lines from [index] on, without breaks, [kMostShared] at most. Empty
/// when there are no words at [index].
List<String> linesToShare(List<LyricsEntry> lyrics, int index) {
  if (index < 0 || index >= lyrics.length || !_sung(lyrics[index])) {
    return const [];
  }
  return [
    for (final e in lyrics.skip(index).where(_sung).take(kMostShared))
      e.text.trim(),
  ];
}

bool _sung(LyricsEntry e) => !e.isMusicalBreak && e.text.trim().isNotEmpty;

ShareCard lyricShareCard(Track track, List<String> lines) {
  final cover = shareArt(track.albumArtUrl);
  return ShareCard(
    cover: cover,
    blocks: [
      ShareCover(cover, lines.length > 2 ? 340 : 420),
      const ShareGap(72),
      for (final (i, line) in lines.indexed) ...[
        if (i > 0) const ShareGap(22),
        ShareText(line, ShareType.quote, maxLines: lines.length > 2 ? 3 : 5),
      ],
      const ShareGap(44),
      ShareText(track.trackName, ShareType.body),
      ShareText(track.artistName, ShareType.caption),
    ],
  );
}

/// The lines from [index] on as something to share, or null without words.
SharePicture? lyricPicture(Track track, List<LyricsEntry> lyrics, int index) {
  final lines = linesToShare(lyrics, index);
  if (lines.isEmpty) return null;
  return SharePicture(
    name: 'lyrics',
    description: 'Picture of a lyric from ${track.trackName}',
    sizes: lines.length,
    text: (size) => '${lines.take(size).join('\n')}\n\n'
        '${track.trackName}, ${track.artistName}',
    render: (size) =>
        renderShareCard(lyricShareCard(track, lines.take(size).toList())),
  );
}
