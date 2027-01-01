// Replay: your listening this month, this year or all time, from the play log
// on this phone. Nothing leaves it unless you tap Share.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../../../services/auth_service.dart';
import '../../../services/listening_stats.dart';
import '../../../services/replay/replay_summary.dart';
import '../../../widgets/replay/replay_card.dart' show ReplayFace;
import '../../../widgets/themed_album_detail_screen.dart';
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_chip.dart';
import '../../components/m3_connected_group.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_shaped_art.dart';
import '../../components/m3_snack.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';
import '../../../widgets/picture_flight.dart';
import '../../../widgets/receding_stack.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_replay_share_page.dart';
import 'm3_replay_story_page.dart';
import 'm3_route.dart';

class M3ReplayPage extends StatefulWidget {
  const M3ReplayPage(
      {super.key,
      this.initialPeriod = ReplayPeriod.year,
      this.initialYear,
      this.now});

  final ReplayPeriod initialPeriod;

  /// The year shown for [ReplayPeriod.year]; the running one when null.
  final int? initialYear;
  final DateTime? now;

  @override
  State<M3ReplayPage> createState() => _M3ReplayPageState();
}

class _M3ReplayPageState extends State<M3ReplayPage> {
  late ReplayPeriod _period = widget.initialPeriod;
  late int? _year = widget.initialYear;

  int get _current => (widget.now ?? DateTime.now()).year;

  Future<void> _save(ReplaySummary s) async {
    final music = context.read<MusicProvider>();
    final tracks = [
      for (final e in s.topSongs)
        if (e.track != null) e.track!,
    ];
    if (tracks.isEmpty) return;
    final name = await m3AskName(context,
        title: 'Save top songs',
        initial: 'Replay ${s.label}',
        maxLength: 60);
    if (name == null) return;
    final made = await music.createPlaylistWith(name: name, tracks: tracks);
    if (made != null && mounted) {
      showM3Snack(context,
          message: 'Saved "${made.name}" with ${made.tracks.length} songs');
    }
  }

  Future<void> _clear(ListeningStats stats) async {
    final yes = await m3Confirm(
      context,
      title: 'Clear listening history?',
      message: 'Replay forgets every play on this device. Your playlists, '
          'likes and downloads are not touched. This cannot be undone.',
      action: 'Clear',
    );
    if (yes) await stats.clear();
  }

  @override
  Widget build(BuildContext context) {
    final stats = context.read<MusicProvider>().listeningStats;
    final avatar = AuthService().activeAccount?.avatarUrl;
    return ListenableBuilder(
      listenable: stats,
      builder: (context, _) {
        final s = ReplaySummary.of(stats, _period,
            now: widget.now, year: _year ?? _current);
        return M3Page(
          title: 'Replay',
          subtitle: s.label,
          actions: [
            if (avatar != null && avatar.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 12),
                child: M3ShapedArt(
                  image: m3CoverProvider(avatar),
                  shape: M3Shapes.circle,
                  size: 40,
                  semanticLabel: 'Your account',
                ),
              ),
          ],
          slivers: _slivers(context, s, stats),
        );
      },
    );
  }

  List<Widget> _slivers(
      BuildContext context, ReplaySummary s, ListeningStats stats) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final music = context.read<MusicProvider>();
    final songs = s.topSongs.where((e) => e.track != null).toList();
    final tracks = [for (final e in songs) e.track!];
    void play(int i) => music.playTrack(tracks[i],
        playlistTracks: tracks, playlistId: 'replay_top_songs');
    final quiet =
        type.baseline.bodyMedium!.copyWith(color: scheme.onSurfaceVariant);

    Widget box(Widget child) => SliverToBoxAdapter(child: child);
    Widget padded(Widget child) => box(Padding(
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        child: child));
    Widget rows(List<Widget> children) =>
        box(M3SheetGroup(children: children));

    Widget ranked(int i, ReplayEntry e, String detail,
            {bool circle = false, WidgetBuilder? page}) =>
        _Ranked(
            rank: i + 1,
            entry: e,
            detail: detail,
            circle: circle,
            page: page);

    return [
      padded(M3ConnectedGroup<ReplayPeriod>(
        segments: [
          for (final p in ReplayPeriod.values)
            M3Segment(
                value: p,
                label: p == ReplayPeriod.year && (_year ?? _current) != _current
                    ? '$_year'
                    : p.label),
        ],
        selected: {_period},
        onChanged: (v) => setState(() => _period = v.first),
      )),
      if (_period == ReplayPeriod.year &&
          replayYearChoices(stats, _current).isNotEmpty)
        padded(Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final y in replayYearChoices(stats, _current))
                M3Chip(
                  label: '$y',
                  selected: y == (_year ?? _current),
                  onSelected: (_) => setState(() => _year = y),
                ),
            ],
          ),
        )),
      if (s.recap?.sinceLine case final since?)
        padded(Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(since, style: quiet),
        )),
      box(const SizedBox(height: 16)),
      // Before the cards: they are a screen and more to scroll by.
      if (!s.isEmpty)
        box(Center(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: M3Button(
              label: 'Play your Replay',
              icon: Icons.play_arrow_rounded,
              size: M3ButtonSize.medium,
              onPressed: () => openM3ReplayStory(context, s),
            ),
          ),
        )),
      box(_Cards(faces: ReplayFace.of(s))),
      if (s.isEmpty)
        box(SizedBox(
          height: 360,
          child: M3Empty(
            icon: Icons.headphones_rounded,
            title: switch (s.period) {
              ReplayPeriod.month => 'Nothing played this month yet',
              ReplayPeriod.year => 'Nothing played this year yet',
              ReplayPeriod.allTime => 'Replay fills in as you listen',
            },
            message: 'Play something and come back. Every song is counted here.',
          ),
        ))
      else ...[
        if (songs.isNotEmpty) ...[
          box(M3SectionHeading('Top songs',
              actionLabel: 'Play', onAction: () => play(0))),
          M3SongRows(
            tracks: tracks,
            playlistId: 'replay_top_songs',
            onPlay: play,
            subtitle: (t, i) =>
                '${songs[i].subtitle} · ${formatListenTime(songs[i].ms)}',
          ),
        ],
        if (s.topArtists.isNotEmpty) ...[
          box(const M3SectionHeading('Top artists')),
          rows([
            for (final (i, e) in s.topArtists.indexed)
              ranked(
                i,
                e,
                formatListenTime(e.ms),
                circle: true,
                page: (_) => ThemedArtistDetailScreen(
                  artistId: '',
                  artistName: e.title,
                  artistImage: e.artUrl,
                  searchByName: true,
                ),
              ),
          ]),
        ],
        if (s.topAlbums.isNotEmpty) ...[
          box(const M3SectionHeading('Top albums')),
          rows([
            for (final (i, e) in s.topAlbums.indexed)
              ranked(
                i,
                e,
                '${e.subtitle} · ${formatListenTime(e.ms)}',
                page: (_) => ThemedAlbumDetailScreen(
                  albumId: '',
                  albumName: e.title,
                  artistName: e.subtitle,
                  albumImage: e.artUrl,
                  searchByName: true,
                ),
              ),
          ]),
        ],
        if (s.topGenres.isNotEmpty) ...[
          box(const M3SectionHeading('Top genres')),
          rows([
            for (final (i, e) in s.topGenres.indexed)
              ranked(i, e, formatListenTime(e.ms)),
          ]),
        ],
        box(const M3SectionHeading('Your listening pattern')),
        padded(Row(
          children: [
            for (final (value, label) in [
              (s.distinctSongs, 'Songs'),
              (s.distinctArtists, 'Artists'),
              (s.distinctAlbums, 'Albums'),
            ]) ...[
              if (label != 'Songs') const SizedBox(width: 8),
              Expanded(
                child: MergeSemantics(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(M3Corners.large),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(groupThousands(value),
                                style: type.emphasized.headlineMedium!
                                    .copyWith(
                                        color: scheme.onSecondaryContainer)),
                          ),
                          Text(label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type.baseline.labelMedium!.copyWith(
                                  color: scheme.onSecondaryContainer)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        )),
        padded(Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (s.peakHour != null)
                Text('You listen most around ${formatHour(s.peakHour!)}.',
                    style: quiet),
              if (s.biggestDay != null &&
                  s.biggestDayMs >= Duration.millisecondsPerMinute)
                Text(
                    'Your biggest day was ${s.biggestDay!.day} '
                    '${ReplaySummary.monthName(s.biggestDay!.month)} with '
                    '${formatListenTime(s.biggestDayMs)} of listening.',
                    style: quiet),
            ],
          ),
        )),
        padded(Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (songs.isNotEmpty)
              M3Button(
                label: 'Save top songs as a playlist',
                icon: Icons.playlist_add_rounded,
                variant: M3ButtonVariant.tonal,
                onPressed: () => _save(s),
              ),
            M3Button(
              label: 'Share my Replay',
              icon: Icons.ios_share_rounded,
              variant: M3ButtonVariant.tonal,
              onPressed: () => openM3ReplayShare(context, s),
            ),
          ],
        )),
      ],
      padded(Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Text('Built privately from your listening on this device.',
            style: quiet),
      )),
      if (stats.records.isNotEmpty || stats.years.isNotEmpty)
        box(Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: M3Button(
              label: 'Clear listening history',
              variant: M3ButtonVariant.text,
              onPressed: () => _clear(stats),
            ),
          ),
        )),
    ];
  }
}

/// One card per thing worth saying, one under the other. The card at the top
/// holds under the bar and goes back while the next comes over it.
class _Cards extends StatelessWidget {
  const _Cards({required this.faces});

  final List<ReplayFace> faces;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final tones = [
      (scheme.primaryContainer, scheme.onPrimaryContainer),
      (scheme.tertiaryContainer, scheme.onTertiaryContainer),
      (scheme.secondaryContainer, scheme.onSecondaryContainer),
      (scheme.surfaceContainerHighest, scheme.onSurface),
    ];
    final grow = MediaQuery.textScalerOf(context).scale(16) / 16;

    Widget card(int i) {
      final face = faces[i];
      final (fill, ink) = tones[i % tones.length];
      return SizedBox(
        height: 184 * grow,
        child: MergeSemantics(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: fill,
              borderRadius:
                  BorderRadius.circular(M3Corners.extraLargeIncreased),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                      '${face.label[0].toUpperCase()}'
                      '${face.label.substring(1).toLowerCase()}',
                      style: type.baseline.labelLarge!.copyWith(color: ink)),
                  Text(
                    face.headline,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: (face.isNumber
                            ? type.emphasized.displayMedium!
                            : type.emphasized.headlineMedium!)
                        .copyWith(color: ink),
                  ),
                  Text(face.meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type.baseline.bodyMedium!.copyWith(color: ink)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
      child: RecedingStack(
        gap: 12,
        inset: 8,
        enabled: !M3Motion.of(context).reduced,
        children: [
          for (var i = 0; i < faces.length; i++) Recede(child: card(i)),
        ],
      ),
    );
  }
}

/// An artist, album or genre with its place.
class _Ranked extends StatelessWidget {
  const _Ranked({
    required this.rank,
    required this.entry,
    required this.detail,
    this.circle = false,
    this.page,
  });

  final int rank;
  final ReplayEntry entry;
  final String detail;
  final bool circle;
  final WidgetBuilder? page;

  @override
  Widget build(BuildContext context) {
    final plays = entry.plays == 1 ? '1 play' : '${entry.plays} plays';
    Widget row(VoidCallback? open) => M3SheetRow(
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(width: 24, child: Text('$rank')),
              PictureTile(
                corner: circle ? 24 : 14,
                child: M3ShapedArt(
                  image: m3CoverProvider(entry.artUrl),
                  shape: circle ? M3Shapes.circle : M3Shapes.square,
                  size: 48,
                ),
              ),
            ],
          ),
          label: entry.title,
          subtitle: '$detail · $plays',
          onTap: open,
        );
    final to = page;
    if (to == null) return row(null);
    return M3Open(
        page: to,
        picture: m3ShapedPicture(m3CoverProvider(entry.artUrl), 48),
        builder: (context, open) => row(open));
  }
}
