// The Replay picture: the period's minutes, top songs and top artists. Only
// what was listened to; nothing says who did.

import '../../services/replay/replay_summary.dart';
import '../share_card/share_card.dart';

ShareCard replayShareCard(ReplaySummary s) {
  final recap = s.recap;
  final whose = switch (s.period) {
    ReplayPeriod.allTime => 'MY ALL-TIME REPLAY',
    ReplayPeriod.month => 'MY ${s.label.split(' ').first.toUpperCase()} REPLAY',
    ReplayPeriod.year => 'MY ${s.label} REPLAY',
  };
  final songs = s.topSongs.take(5).toList();
  final artists = s.topArtists.take(5).toList();
  return ShareCard(
    cover: songs.isEmpty ? null : shareArt(songs.first.artUrl),
    blocks: [
      ShareText(whose, ShareType.eyebrow),
      const ShareGap(10),
      ShareText(groupThousands(s.minutes), ShareType.display, maxLines: 1),
      const ShareText('minutes of music', ShareType.body),
      const ShareGap(28),
      ShareStats([
        (groupThousands(s.plays), s.plays == 1 ? 'play' : 'plays'),
        (groupThousands(s.distinctSongs), 'songs'),
        (groupThousands(s.distinctArtists), 'artists'),
        if (recap != null) (groupThousands(recap.listeningDays), 'days'),
      ]),
      if (recap?.sinceLine case final since?) ...[
        const ShareGap(20),
        ShareText(since, ShareType.caption),
      ],
      if (songs.isNotEmpty) ...[
        const ShareGap(48),
        const ShareText('Top songs', ShareType.heading),
        const ShareGap(18),
        ShareRanked([
          for (final e in songs)
            ShareItem(e.title, subtitle: e.subtitle, art: shareArt(e.artUrl)),
        ]),
      ],
      if (artists.isNotEmpty) ...[
        const ShareGap(44),
        const ShareText('Top artists', ShareType.heading),
        const ShareGap(24),
        ShareCircles([
          for (final e in artists) ShareItem(e.title, art: shareArt(e.artUrl)),
        ]),
      ],
    ],
  );
}
