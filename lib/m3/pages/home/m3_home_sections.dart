import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/playlist.dart';
import '../../../models/track.dart';
import '../../../presentation/home/home_presentation.dart';
import '../../../presentation/home/home_shelf_plan.dart';
import '../../../presentation/home/home_view_mode.dart';
import '../../../providers/music_provider.dart';
import '../../../services/home/home_models.dart';
import '../../../services/recommendation/candidate.dart';
import '../../../utils/image_quality_utils.dart';
import '../../../widgets/playlist/playlist_options_sheet.dart'
    show playUserPlaylist, playlistSongsText;
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../../widgets/themed_playlist_detail_screen.dart';
import '../../../widgets/themed_trending_now_screen.dart';
import '../../components/m3_carousel.dart';
import '../../components/m3_track_row.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../library/m3_playlist_actions.dart';
import '../m3_fade_in.dart';
import '../m3_page.dart';
import 'm3_cards.dart';
import 'm3_home_items.dart';
import 'm3_quick_picks.dart';
import '../m3_art.dart';
import '../../../services/backup/restore_signal.dart';

/// YouTube shouts some of its section lines; those are said normally.
String? m3Calm(String? line) =>
    line == null || !line.contains(' ') || line != line.toUpperCase()
        ? line
        : line[0] + line.substring(1).toLowerCase();

/// Plays [track] with [list] after it, as every Home shelf does.
void m3PlayInList(BuildContext context, Track track, List<Track> list,
        {String? playlistId}) =>
    context.read<MusicProvider>().playTrack(track,
        playlistTracks: list, playlistId: playlistId);

// What Home is made of. The rules below are the glass Home's (private there),
// so both pages show the same things.

/// A feed shelf of songs good enough for the hero.
(HomeSection, List<Track>)? m3HeroCandidate(MusicProvider provider) {
  final feed = provider.homeFeed;
  if (feed == null) return null;
  final shelves = <(HomeSection, List<Track>)>[];
  for (final section in feed.sections) {
    if (section.dominantType != HomeContentType.song) continue;
    // Only real videos: an album id would fail at play time.
    if (section.items.any((i) =>
        i.contentType != HomeContentType.song ||
        i.videoId == null ||
        i.videoId!.length != 11 ||
        i.videoId!.startsWith(RegExp(r'(MPREb|OLAK|VL|PL|UC)')))) {
      continue;
    }
    final picks = section.items
        .map(homeItemToTrack)
        .whereType<Track>()
        .where(isSuggestion)
        .take(8)
        .toList();
    if (picks.length >= 3) shelves.add((section, picks));
  }
  if (shelves.isEmpty) return null;
  // A refresh moves on to the next shelf.
  final gen = provider.quickPicksGeneration;
  final offset = (gen > 0 && shelves.length > 1) ? gen % shelves.length : 0;
  return shelves[offset];
}

List<Track> m3TopPicks(MusicProvider provider) {
  if (provider.recommendedTracks.isNotEmpty) {
    return provider.recommendedTracks.take(8).toList();
  }
  if (provider.quickPicks.isNotEmpty) {
    return provider.quickPicks.take(8).toList();
  }
  return provider.trendingTracks.take(8).toList();
}

/// Whether a feed shelf draws anything.
bool m3SectionRenders(HomeSection section) {
  switch (planPresentation(section).layoutKind) {
    case HomeLayoutKind.compactList:
      return section.items.map(homeItemToTrack).whereType<Track>().length >= 3;
    case HomeLayoutKind.artistRail:
    case HomeLayoutKind.landscapeRail16x9:
    case HomeLayoutKind.playlistRail:
      return true;
    case HomeLayoutKind.squareGrid:
      return section.items.isNotEmpty;
    case HomeLayoutKind.squareRail:
    case HomeLayoutKind.heroCarousel:
    case HomeLayoutKind.portraitRail:
      return section.items.length >= 3;
  }
}

/// The artists heard and trending, one each.
List<Track> m3ShelfArtists(Iterable<Track> tracks, {int limit = 10}) {
  final seen = <String>{};
  final artists = <Track>[];
  for (final track in tracks) {
    if (track.artistName.isEmpty) continue;
    if (seen.add(track.artistName)) artists.add(track);
    if (artists.length >= limit) break;
  }
  return artists;
}

String? _reasonFor(MusicProvider provider, Track track) {
  for (final c in provider.quickPickCandidates) {
    if (c.trackId != track.id) continue;
    return switch (c.reason) {
      CandidateReason.favoriteArtist => 'A favourite artist',
      CandidateReason.recentlyPlayed => 'Played recently',
      CandidateReason.frequentArtist => 'You play this artist often',
      CandidateReason.searchFollowup => 'From your searches',
      CandidateReason.relatedToListening => 'Like what you play',
      CandidateReason.regionalTrending => 'Trending near you',
      CandidateReason.globalTrending => 'Trending now',
      CandidateReason.newReleaseArtist => 'New release',
      CandidateReason.nativeRecommendation => 'Picked for you',
      CandidateReason.genreAffinity => 'Your kind of music',
      CandidateReason.exploration => 'Something new',
      CandidateReason.curatedPlaylist => 'From a playlist',
      CandidateReason.playingNow => 'Playing now',
    };
  }
  return null;
}

/// The one big shelf at the top.
class M3Hero extends StatelessWidget {
  const M3Hero({super.key, required this.title, required this.tracks});

  final String title;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final music = context.read<MusicProvider>();
    final height =
        math.min(320.0, math.max(220.0, MediaQuery.sizeOf(context).width * .7));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        M3SectionHeading(title),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
          child: M3Carousel(
            layout: M3CarouselLayout.hero,
            height: height,
            itemCount: tracks.length,
            semanticLabel: (i) =>
                'Play ${tracks[i].trackName}, ${tracks[i].artistName}',
            onTap: (i) => m3PlayInList(context, tracks[i], tracks),
            onLongPress: (i) => m3SongOptions(context, tracks[i]),
            itemBuilder: (context, i) => M3Art(
                ImageQualityUtils.getHighResArtwork(tracks[i].albumArtUrl),
                width: 800),
            labelBuilder: (context, i) => DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(M3Corners.large),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_reasonFor(music, tracks[i]) case final reason?)
                      Text(reason,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type.baseline.labelMedium!
                              .copyWith(color: scheme.primary)),
                    Text(tracks[i].trackName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: type.emphasized.titleLarge!
                            .copyWith(color: scheme.onSurface)),
                    Text(tracks[i].artistName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type.baseline.bodyMedium!
                            .copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A heading whose button swaps cards for rows.
class _SwapHeading extends StatelessWidget {
  const _SwapHeading(this.title,
      {required this.cards, required this.onSwap, this.subtitle});

  final String title;
  final String? subtitle;
  final bool cards;
  final VoidCallback onSwap;

  @override
  Widget build(BuildContext context) => M3SectionHeading(
        title,
        subtitle: subtitle,
        actionLabel: cards ? 'As rows' : 'As cards',
        onAction: onSwap,
      );
}

/// History the listener made here.
class M3JumpBackIn extends StatelessWidget {
  const M3JumpBackIn({super.key, required this.tracks});

  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final modes = context.watch<HomeViewModeStore>();
    final cards = modes.isCard(HomeViewSection.jumpBackIn);
    void play(Track t) =>
        m3PlayInList(context, t, tracks, playlistId: 'jump_back_in');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SwapHeading('Jump back in',
            cards: cards,
            onSwap: () => modes.toggle(HomeViewSection.jumpBackIn)),
        M3FadeIn(
          key: ValueKey(cards),
          child: cards
              ? _SongRail(
                  storageKey: 'jump_back_in',
                  tracks: tracks,
                  width: 168,
                  onPlay: play,
                  recentlyPlayed: true)
              : M3SongPages(
                  storageKey: 'jump_back_in_rows',
                  tracks: tracks,
                  onPlay: play,
                  recentlyPlayed: true),
        ),
      ],
    );
  }
}

class _SongRail extends StatelessWidget {
  const _SongRail({
    required this.storageKey,
    required this.tracks,
    required this.width,
    required this.onPlay,
    this.recentlyPlayed = false,
  });

  final String storageKey;
  final List<Track> tracks;
  final double width;
  final ValueChanged<Track> onPlay;
  final bool recentlyPlayed;

  @override
  Widget build(BuildContext context) => M3Rail(
        storageKey: storageKey,
        height: width + m3CaptionHeight(context),
        itemCount: tracks.length,
        itemBuilder: (context, i) {
          final t = tracks[i];
          return M3Card(
            url: t.albumArtUrl,
            title: t.trackName,
            subtitle: t.artistName,
            width: width,
            onTap: () => onPlay(t),
            onLongPress: () =>
                m3SongOptions(context, t, recentlyPlayed: recentlyPlayed),
          );
        },
      );
}

/// Quick picks: rows in pages of four, or cards if the listener prefers.
class M3QuickPicks extends StatefulWidget {
  const M3QuickPicks({super.key, required this.title, required this.tracks});

  static const String prefsKey = 'm3_quick_picks_cards';

  final String title;
  final List<Track> tracks;

  @override
  State<M3QuickPicks> createState() => _M3QuickPicksState();
}

class _M3QuickPicksState extends State<M3QuickPicks> {
  // Kept outside the widget, which is rebuilt as it scrolls back.
  static bool _cards = false;

  /// Also after a restore from a backup.
  void _readStoredView() {
    unawaited(SharedPreferences.getInstance().then((prefs) {
      final saved = prefs.getBool(M3QuickPicks.prefsKey) ?? false;
      if (mounted && saved != _cards) setState(() => _cards = saved);
    }));
  }

  @override
  void initState() {
    super.initState();
    _readStoredView();
    restoredData.addListener(_readStoredView);
  }

  @override
  void dispose() {
    restoredData.removeListener(_readStoredView);
    super.dispose();
  }

  void _swap() {
    setState(() => _cards = !_cards);
    unawaited(SharedPreferences.getInstance()
        .then((p) => p.setBool(M3QuickPicks.prefsKey, _cards)));
  }

  @override
  Widget build(BuildContext context) {
    final tracks = widget.tracks;
    void play(Track t) => m3PlayInList(context, t, tracks);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SwapHeading(widget.title, cards: _cards, onSwap: _swap),
        M3FadeIn(
          key: ValueKey(_cards),
          child: _cards
              ? _SongRail(
                  storageKey: 'quick_picks',
                  tracks: tracks,
                  width: 156,
                  onPlay: play)
              : M3SongPages(
                  storageKey: 'quick_picks_rows',
                  tracks: tracks,
                  onPlay: play),
        ),
      ],
    );
  }
}

/// Songs as a short list of grouped rows.
class _RowList extends StatelessWidget {
  const _RowList({required this.tracks, required this.all});

  final List<Track> tracks;

  /// What a tap plays on into.
  final List<Track> all;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        child: M3RowGroup(children: [
          for (final t in tracks)
            M3HomeSongRow(
              key: ValueKey(t.id),
              track: t,
              onPlay: () => m3PlayInList(context, t, all),
            ),
        ]),
      );
}

/// Items of a shelf as a grid, two across on a phone.
class M3ItemGrid extends StatelessWidget {
  const M3ItemGrid(
      {super.key, required this.items, required this.sectionTitle});

  final List<HomeItem> items;
  final String sectionTitle;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        child: LayoutBuilder(builder: (context, box) {
          final columns = box.maxWidth > 600 ? 3 : 2;
          final width = (box.maxWidth - 12 * (columns - 1)) / columns;
          return Wrap(
            spacing: 12,
            runSpacing: 16,
            children: [
              for (final item in items)
                M3HomeItemCard(
                  key: ValueKey(item.id),
                  item: item,
                  sectionTitle: sectionTitle,
                  width: width,
                ),
            ],
          );
        }),
      );
}

/// One shelf of the feed, drawn by what it holds.
class M3FeedSection extends StatelessWidget {
  const M3FeedSection({super.key, required this.section, this.large = false});

  final HomeSection section;

  /// Bigger covers, so shelves do not all look alike.
  final bool large;

  List<Track> get _tracks =>
      section.items.map(homeItemToTrack).whereType<Track>().toList();

  Widget _rail(BuildContext context, double width, {double ratio = 1}) =>
      M3Rail(
        storageKey: 'shelf_${section.id}',
        height: width / ratio + m3CaptionHeight(context),
        itemCount: section.items.length,
        itemBuilder: (context, i) => M3HomeItemCard(
          key: ValueKey(section.items[i].id),
          item: section.items[i],
          sectionTitle: section.title,
          width: width,
          aspectRatio: ratio,
          contextPlaylist: () => _tracks,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final kind = planPresentation(section).layoutKind;
    final history = SectionIdentity.semanticSlug(section) == 'recent' &&
        _tracks.length > 1;
    if (history) return _History(section: section, tracks: _tracks);

    final Widget body = switch (kind) {
      HomeLayoutKind.compactList => _RowList(
          tracks: _tracks.take(6).toList(),
          all: _tracks,
        ),
      HomeLayoutKind.artistRail => M3Rail(
          storageKey: 'shelf_${section.id}',
          height: M3ArtistPortrait.heightFor(context),
          itemCount: section.items.length,
          itemBuilder: (context, i) {
            final item = section.items[i];
            return M3ArtistPortrait(
              key: ValueKey(item.id),
              name: item.title,
              imageUrl: item.artworkUrl,
              page: m3HomeItemPage(item),
              onOpen: m3HomeItemPage(item) != null
                  ? null
                  : () => m3TapHomeItem(context, item,
                      sectionTitle: section.title),
            );
          },
        ),
      HomeLayoutKind.landscapeRail16x9 => _rail(context, 240, ratio: 16 / 9),
      HomeLayoutKind.playlistRail => _rail(context, 176),
      HomeLayoutKind.squareGrid => M3ItemGrid(
          items: section.items, sectionTitle: section.title),
      _ => _rail(context, large ? 184 : 144),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        M3SectionHeading(section.title, subtitle: m3Calm(section.sourceSubtitle)),
        body,
      ],
    );
  }
}

/// The source's own history shelf: cards, or rows.
class _History extends StatelessWidget {
  const _History({required this.section, required this.tracks});

  final HomeSection section;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final modes = context.watch<HomeViewModeStore>();
    final cards = modes.isCard(HomeViewSection.listenAgain);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SwapHeading(section.title,
            subtitle: m3Calm(section.sourceSubtitle),
            cards: cards,
            onSwap: () => modes.toggle(HomeViewSection.listenAgain)),
        M3FadeIn(
          key: ValueKey(cards),
          child: cards
              ? M3ItemGrid(
                  items: section.items, sectionTitle: section.title)
              : M3SongPages(
                  storageKey: 'history_${section.id}',
                  tracks: tracks,
                  onPlay: (t) => m3PlayInList(context, t, tracks)),
        ),
      ],
    );
  }
}

/// The feed's shelf of the Quick picks job.
class M3FeedQuickPicks extends StatelessWidget {
  const M3FeedQuickPicks({super.key, required this.section});

  final HomeSection section;

  @override
  Widget build(BuildContext context) {
    final tracks = section.items
        .map(homeItemToTrack)
        .whereType<Track>()
        .take(kHistoryShelfCap)
        .toList(growable: false);
    return tracks.length < 3
        ? M3FeedSection(section: section)
        : M3QuickPicks(title: section.title, tracks: tracks);
  }
}

/// Shown only while there is no feed.
class M3SimpleSongs extends StatelessWidget {
  const M3SimpleSongs({super.key, required this.title, required this.tracks});

  final String title;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          M3SectionHeading(title),
          _RowList(tracks: tracks, all: tracks),
        ],
      );
}

class M3WhatsHot extends StatelessWidget {
  const M3WhatsHot({super.key, required this.tracks});

  final List<Track> tracks;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          M3SectionHeading(
            'What\'s hot',
            onAction: () => m3OpenOnce(() => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const ThemedTrendingNowScreen()))),
          ),
          _SongRail(
            storageKey: 'whats_hot',
            tracks: tracks,
            width: 176,
            onPlay: (t) => m3PlayInList(context, t, tracks),
          ),
        ],
      );
}

class M3ShelfArtists extends StatelessWidget {
  const M3ShelfArtists(
      {super.key, required this.title, required this.artists, this.onShowAll});

  final String title;
  final List<Track> artists;
  final VoidCallback? onShowAll;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          M3SectionHeading(title, onAction: onShowAll),
          M3Rail(
            storageKey: 'artists_$title',
            height: M3ArtistPortrait.heightFor(context),
            itemCount: artists.length,
            itemBuilder: (context, i) {
              final artist = artists[i];
              return M3ArtistPortrait(
                key: ValueKey(artist.artistName),
                name: artist.artistName,
                imageUrl: artist.albumArtUrl,
                page: (_) => ThemedArtistDetailScreen(
                  artistId: 'artist_${artist.artistName}',
                  artistName: artist.artistName,
                  artistImage: artist.albumArtUrl,
                  searchByName: true,
                ),
              );
            },
          ),
        ],
      );
}

class M3YourPlaylists extends StatelessWidget {
  const M3YourPlaylists({super.key, required this.playlists});

  final List<Playlist> playlists;

  @override
  Widget build(BuildContext context) {
    const width = 144.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const M3SectionHeading('Your playlists'),
        M3Rail(
          storageKey: 'your_playlists',
          height: width + m3CaptionHeight(context),
          itemCount: playlists.length,
          itemBuilder: (context, i) {
            final p = playlists[i];
            return M3Card(
              key: ValueKey(p.id),
              url: p.imageUrl,
              icon: Icons.queue_music_rounded,
              title: p.name,
              subtitle: playlistSongsText(p),
              width: width,
              page: (_) => ThemedPlaylistDetailScreen(
                playlistId: p.id,
                playlistName: p.name,
                playlistImage: p.imageUrl,
                cachedTracks: p.tracks,
              ),
              onLongPress: () => showM3PlaylistMenu(context, p),
              action: M3PlayDisc(
                title: p.name,
                emptyMessage: '"${p.name}" is empty',
                load: () async => List<Track>.of(p.tracks),
                play: (mp, tracks) => playUserPlaylist(mp, p, tracks),
              ),
            );
          },
        ),
      ],
    );
  }
}
