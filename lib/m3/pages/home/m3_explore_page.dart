import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/discover_models.dart';
import '../../../models/track.dart';
import '../../../presentation/home/home_collections.dart';
import '../../../providers/music_provider.dart';
import '../../../utils/read_signature.dart';
import '../../../widgets/picture_flight.dart';
import '../../../widgets/receding_stack.dart';
import '../../../widgets/themed_all_artists_screen.dart';
import '../../../widgets/themed_all_genres_screen.dart';
import '../../../widgets/themed_trending_now_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_carousel.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_press.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_artist_sheet.dart' show m3PrimaryArtist;
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';
import '../library/m3_collection_sheet.dart';
import '../m3_fade_in.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_cards.dart';
import 'm3_genres_page.dart';
import 'm3_home_items.dart';
import 'm3_home_page.dart' show M3MoodsLoader, m3LoadMoods;
import 'm3_home_parts.dart';
import 'm3_home_sections.dart';
import '../m3_art.dart';

/// The Explore tab: what is new, what is charting, moods and artists.
class M3ExplorePage extends StatefulWidget {
  const M3ExplorePage(
      {super.key,
      this.isActive = true,
      this.discover,
      this.loadMoods = m3LoadMoods});

  /// Nothing is asked of the network until the tab is first looked at.
  final bool isActive;

  /// The feed of songs to swipe through, opened from its card; null leaves the
  /// card out.
  final WidgetBuilder? discover;
  final M3MoodsLoader loadMoods;

  @override
  State<M3ExplorePage> createState() => _M3ExplorePageState();
}

class _M3ExplorePageState extends State<M3ExplorePage> {
  static const int _chartRows = 5;
  static const int _moodTiles = 12;

  List<DiscoverMood> _moods = const [];
  bool _started = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (widget.isActive) _start();
  }

  @override
  void didUpdateWidget(M3ExplorePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !_started) _start();
  }

  void _start() {
    _started = true;
    // After the frame: cached songs are announced at once.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _fetchMoods() async {
    try {
      final moods = await widget.loadMoods();
      if (mounted) setState(() => _moods = moods);
    } catch (_) {
      // The section stays away.
    }
  }

  Future<void> _load({bool force = false}) async {
    if (!mounted) return;
    final music = context.read<MusicProvider>();
    setState(() => _loading = true);
    await Future.wait<void>([
      music.fetchNewReleases(forceRefresh: force),
      if (force || music.fullTrendingTracks.isEmpty)
        music.fetchTrendingTracks(forceRefresh: force),
      if (force || _moods.isEmpty) _fetchMoods(),
    ]);
    if (mounted) setState(() => _loading = false);
  }

  Widget _releases(List<Track> releases, Widget? charts) => _Releases(
      key: const ValueKey('releases'), releases: releases, charts: charts);

  Widget _charts(MusicProvider music, List<Track> trending) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          M3SectionHeading(
            'Charts',
            subtitle: 'Trending now',
            onAction: () => m3OpenOnce(
                context,
                () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const ThemedTrendingNowScreen()))),
          ),
          M3FadeIn(
            child: M3SongRows.box(
              tracks: trending.take(_chartRows).toList(),
              onPlay: (i) =>
                  music.playTrack(trending[i], playlistTracks: trending),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    context.select<MusicProvider, ReadSignature>((p) => ReadSignature([
          List.of(p.newReleases),
          List.of(p.fullTrendingTracks),
          List.of(p.trendingTracks),
          p.isOfflineMode,
        ]));
    final music = context.read<MusicProvider>();
    final releases = music.newReleases;
    final trending = music.fullTrendingTracks.isNotEmpty
        ? music.fullTrendingTracks
        : music.trendingTracks;
    final empty = releases.isEmpty && trending.isEmpty && _moods.isEmpty;

    final slivers = <Widget>[
      if (widget.discover case final page? when !music.isOfflineMode)
        SliverToBoxAdapter(child: _Discover(page: page)),
    ];
    if (empty) {
      if (_loading) {
        slivers.add(const M3Wait());
      } else if (music.isOfflineMode) {
        slivers.add(SliverFillRemaining(
          hasScrollBody: false,
          child: M3Empty(
            icon: Icons.wifi_off_rounded,
            title: 'You\'re offline',
            message: 'Explore needs a connection.',
            actionLabel: 'Go to Library',
            onAction: () => music.requestTab(2),
          ),
        ));
      } else {
        slivers.add(SliverFillRemaining(
          hasScrollBody: false,
          child: M3Empty.error(
            icon: Icons.cloud_off_rounded,
            title: 'Couldn\'t load Explore',
            message: 'Check your connection and try again.',
            actionLabel: 'Try again',
            onAction: () => _load(force: true),
          ),
        ));
      }
    } else {
      if (music.isOfflineMode) {
        slivers.add(SliverToBoxAdapter(
          child: M3NoticeCard(
            icon: Icons.wifi_off_rounded,
            title: 'You\'re offline',
            message: 'Showing what was loaded before.',
            action: M3Button(
              label: 'Go to Library',
              variant: M3ButtonVariant.tonal,
              onPressed: () => music.requestTab(2),
            ),
          ),
        ));
      }
      // The charts come with the releases, to slide over their artwork.
      final charts = trending.isEmpty ? null : _charts(music, trending);
      if (releases.isNotEmpty) {
        slivers.add(SliverToBoxAdapter(child: _releases(releases, charts)));
      } else if (charts != null) {
        slivers.add(SliverToBoxAdapter(child: charts));
      }
      if (_moods.isNotEmpty) {
        slivers.addAll([
          SliverToBoxAdapter(
            child: M3SectionHeading(
              'Moods',
              onAction: () => m3OpenOnce(
                  context,
                  () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => const ThemedAllGenresScreen()))),
            ),
          ),
          SliverToBoxAdapter(
              child: M3MoodTiles(moods: _moods.take(_moodTiles).toList())),
        ]);
      }
      final artists = m3ShelfArtists(trending.map(
          (t) => t.copyWith(artistName: m3PrimaryArtist(t.artistName))));
      if (artists.isNotEmpty) {
        slivers.add(SliverToBoxAdapter(
          child: M3ShelfArtists(
            title: 'Top artists',
            artists: artists,
            onShowAll: () => m3OpenOnce(
                context,
                () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const ThemedAllArtistsScreen()))),
          ),
        ));
      }
    }

    return M3Page(
      title: 'Explore',
      onRefresh: () => _load(force: true),
      slivers: slivers,
    );
  }
}

/// The way into the feed: one song at a time, picked for the listener.
class _Discover extends StatelessWidget {
  const _Discover({required this.page});

  final WidgetBuilder page;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kM3PageSide, 8, kM3PageSide, 0),
      child: M3Open(
        page: page,
        corner: M3Corners.largeIncreased,
        builder: (context, open) => M3Press(
          onTap: () => m3OpenOnce(context, open),
          semanticLabel: 'Discover. Swipe through songs for you',
          builder: (context, pressed, states) => DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.tertiaryContainer,
              borderRadius: BorderRadius.circular(
                  M3Corners.largeIncreased - 8 * pressed),
            ),
            child: ExcludeSemantics(
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: ShapeDecoration(
                          color: scheme.tertiary,
                          shape: M3ShapeBorder(M3Shapes.cookie9Sided)),
                      child: SizedBox.square(
                        dimension: 40,
                        child: Icon(Icons.swipe_vertical_rounded,
                            size: 20, color: scheme.onTertiary),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Discover',
                              style: type.emphasized.titleMedium!.copyWith(
                                  color: scheme.onTertiaryContainer)),
                          Text('Swipe through songs for you',
                              style: type.baseline.bodySmall!.copyWith(
                                  color: scheme.onTertiaryContainer)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(Icons.chevron_right_rounded,
                        color: scheme.onTertiaryContainer),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
/// New albums and singles, side by side.
class _Releases extends StatefulWidget {
  const _Releases({super.key, required this.releases, this.charts});

  final List<Track> releases;

  /// What follows, on a surface of its own that comes over the artwork.
  final Widget? charts;

  @override
  State<_Releases> createState() => _ReleasesState();
}

class _ReleasesState extends State<_Releases> {
  final Map<String, GlobalKey<M3OpenState>> _keys = {};
  final Map<String, ValueNotifier<bool>> _away = {};

  ValueNotifier<bool> _awayOf(Track t) =>
      _away.putIfAbsent(t.id, () => ValueNotifier(false));

  @override
  void dispose() {
    for (final away in _away.values) {
      away.dispose();
    }
    super.dispose();
  }

  /// A video id is a song; anything else is an album or playlist.
  static bool _isSong(Track t) =>
      t.id.length == 11 && !homeCollectionIdIsAlbum(t.id);

  void _open(Track t) {
    if (_isSong(t)) {
      m3PlayInList(context, t, widget.releases.where(_isSong).toList());
      return;
    }
    final open = _keys[t.id]?.currentState;
    if (open != null) m3OpenOnce(context, open.open);
  }

  void _hold(Track t) {
    if (_isSong(t)) {
      m3SongOptions(context, t);
      return;
    }
    final music = context.read<MusicProvider>();
    showM3CollectionSheet(
      context,
      title: t.trackName,
      subtitle: t.artistName,
      cover: m3MenuCover(t.albumArtUrl),
      collectionId: t.id,
      artistName: t.artistName,
      loadTracks: () => loadCollectionTracks(music, t.id),
    );
  }

  Widget _art(Track t) => M3Art(t.albumArtUrl, icon: Icons.album_rounded);

  Widget _label(BuildContext context, Track t) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(M3Corners.medium),
      ),
      child: Padding(
        padding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t.trackName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type.emphasized.titleSmall!
                    .copyWith(color: scheme.onSurface)),
            Text(t.artistName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type.baseline.bodySmall!
                    .copyWith(color: scheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final releases = widget.releases;
    return RecedingStack(
      inset: 8,
      enabled: !M3Motion.of(context).reduced,
      children: [
        const M3SectionHeading('New releases'),
        Recede(
          scale: .945,
          opacity: .65,
          lag: .12,
          reach: M3Corners.extraLarge,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
            child: M3Carousel(
              // Cards of one size, so that every release shows its name.
              layout: M3CarouselLayout.uncontained,
              itemExtent: 168,
              height: 184,
              itemCount: releases.length,
              semanticLabel: (i) =>
                  '${releases[i].trackName}, ${releases[i].artistName}',
              onTap: (i) => _open(releases[i]),
              onLongPress: (i) => _hold(releases[i]),
              itemBuilder: (context, i) {
                final t = releases[i];
                final art = _art(t);
                if (_isSong(t)) return art;
                return M3Open(
                  key: _keys.putIfAbsent(t.id, GlobalKey<M3OpenState>.new),
                  page: (_) => m3CollectionPage(t.id,
                      title: t.trackName,
                      image: t.albumArtUrl,
                      artist: t.artistName),
                  picture: (_) => _art(t),
                  cover: t.albumArtUrl,
                  away: _awayOf(t),
                  caption: (context) => Padding(
                    padding: const EdgeInsets.all(kM3CarouselLabelInset),
                    child: Align(
                      alignment: AlignmentDirectional.bottomStart,
                      child: _label(context, t),
                    ),
                  ),
                  corner: M3Corners.extraLarge,
                  builder: (context, open) => art,
                );
              },
              labelBuilder: (context, i) => ScrollsAway(
                child: PictureCaption(
                  away: _awayOf(releases[i]),
                  child: _label(context, releases[i]),
                ),
              ),
            ),
          ),
        ),
        if (widget.charts case final charts?)
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(M3Corners.extraLarge)),
            ),
            child: charts,
          ),
      ],
    );
  }
}
