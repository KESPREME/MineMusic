import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/navigation/root_navigator.dart';
import '../../../models/discover_models.dart';
import '../../../models/track.dart';
import '../../../presentation/home/home_shelf_plan.dart';
import '../../../providers/music_provider.dart';
import '../../../screens/login_screen.dart';
import '../../../services/auth_service.dart';
import '../../../services/home/home_models.dart';
import '../../../services/innertube/innertube_service.dart';
import '../../../utils/read_signature.dart';
import '../../../widgets/themed_all_genres_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_chip.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_loading_indicator.dart';
import '../../sheets/m3_artist_sheet.dart' show m3PrimaryArtist;
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_account_button.dart';
import 'm3_cards.dart';
import 'm3_home_parts.dart';
import 'm3_home_sections.dart';

typedef M3MoodsLoader = Future<List<DiscoverMood>> Function();

Future<List<DiscoverMood>> m3LoadMoods() =>
    InnerTubeService.instance.getMoodsAndGenres();

/// The Home tab: the feed and the listener's own shelves, with moods as
/// filters on top.
class M3HomePage extends StatefulWidget {
  const M3HomePage({super.key, this.loadMoods = m3LoadMoods});

  final M3MoodsLoader loadMoods;

  @override
  State<M3HomePage> createState() => _M3HomePageState();
}

ReadSignature _read(MusicProvider p) => ReadSignature([
      p.homeFeed,
      List.of(p.recentlyPlayed),
      List.of(p.quickPicks),
      List.of(p.recommendedTracks),
      List.of(p.trendingTracks),
      List.of(p.newReleases),
      List.of(p.userPlaylists),
      Set.of(p.homePagedSectionIds),
      p.isLoadingMoreHome,
      p.isHomeLoading,
      p.isHomeLoadExhausted,
      p.isOfflineMode,
      p.quickPicksGeneration,
      p.currentTrack?.id,
    ]);

class _M3HomePageState extends State<M3HomePage> {
  /// A request that never returns must not leave the loader up for ever.
  static const Duration _giveUpAfter = Duration(seconds: 12);

  Timer? _giveUp;
  bool _gaveUp = false;
  bool _wasLoading = false;

  List<DiscoverMood> _moods = const [];
  DiscoverMood? _mood;

  /// Null while they are on their way.
  List<Track>? _moodTracks;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _wasLoading = context.read<MusicProvider>().isHomeLoading;
    if (_wasLoading) _arm();
    unawaited(_fetchMoods());
  }

  @override
  void dispose() {
    _giveUp?.cancel();
    super.dispose();
  }

  void _arm() {
    _giveUp?.cancel();
    _giveUp = Timer(_giveUpAfter, () {
      if (mounted) setState(() => _gaveUp = true);
    });
  }

  // On the change only: arming on every build would never let it run out.
  void _followLoading(bool loading) {
    if (loading == _wasLoading) return;
    _wasLoading = loading;
    if (loading) {
      _gaveUp = false;
      _arm();
    } else {
      _giveUp?.cancel();
    }
  }

  Future<void> _fetchMoods() async {
    try {
      final moods = await widget.loadMoods();
      if (mounted) setState(() => _moods = moods);
    } catch (_) {
      // No chips is the honest answer.
    }
  }

  void _pickMood(DiscoverMood mood) {
    if (_mood?.params == mood.params) {
      _asked++;
      setState(() => _mood = null);
      return;
    }
    unawaited(_fetchMood(mood));
  }

  Future<void> _fetchMood(DiscoverMood mood) async {
    final asked = ++_asked;
    setState(() {
      _mood = mood;
      _moodTracks = null;
    });
    final tracks = await context
        .read<MusicProvider>()
        .fetchMoodTracks(mood.params, genre: mood.title);
    if (mounted && asked == _asked) setState(() => _moodTracks = tracks);
  }

  Future<void> _refresh() async {
    final music = context.read<MusicProvider>();
    if (_moods.isEmpty) unawaited(_fetchMoods());
    if (_mood case final mood?) unawaited(_fetchMood(mood));
    await music.refreshHomeFeed();
    unawaited(music.fetchTrendingTracks(forceRefresh: true));
  }

  void _retry() {
    setState(() => _gaveUp = false);
    _arm();
    context.read<MusicProvider>().refreshHomeFeed();
  }

  /// Near the end, ask for the feed's next shelves. Only the page's own
  /// scroll, never a rail's.
  bool _loadMore(Notification n) {
    final ScrollMetrics metrics;
    if (n is ScrollNotification && n.depth == 0) {
      metrics = n.metrics;
    } else if (n is ScrollMetricsNotification && n.depth == 0) {
      metrics = n.metrics;
    } else {
      return false;
    }
    if (metrics.axis != Axis.vertical ||
        metrics.extentAfter > metrics.viewportDimension * 1.5) {
      return false;
    }
    final music = context.read<MusicProvider>();
    if (_mood == null && music.canLoadMoreHome && !music.isLoadingMoreHome) {
      unawaited(music.loadMoreHome());
    }
    return false;
  }

  List<Widget> _sections(MusicProvider music) {
    final feed = music.homeFeed;
    final picks = m3TopPicks(music);
    final promoted = picks.isEmpty ? m3HeroCandidate(music) : null;
    final hero = promoted?.$2 ?? picks;
    final plan = planHomeShelves(
      feed: feed?.sections ?? const <HomeSection>[],
      hero: promoted?.$1,
      heroTrackIds: {for (final t in hero) t.id},
      recents: music.recentlyPlayed
          .where((t) => t.id != music.currentTrack?.id)
          .toList(),
      quickPicks: music.quickPicks,
      renders: m3SectionRenders,
    );

    final sections = <Widget>[];
    final paged = <Widget>[];
    if (hero.isNotEmpty) {
      sections.add(M3Hero(
        key: const ValueKey('hero'),
        title: promoted?.$1.title ?? 'For you',
        tracks: hero,
      ));
    }
    if (plan.localHistory.isNotEmpty) {
      sections.add(M3JumpBackIn(
          key: const ValueKey('jump_back_in'), tracks: plan.localHistory));
    }
    if (plan.localQuickPicks.isNotEmpty) {
      sections.add(M3QuickPicks(
        key: const ValueKey('quick_picks'),
        title: 'Quick picks',
        tracks: plan.localQuickPicks.take(8).toList(),
      ));
    }

    if (feed != null) {
      for (final (i, section) in plan.feedSections.indexed) {
        final key = ValueKey('feed_${section.id}');
        (music.homePagedSectionIds.contains(section.id) ? paged : sections)
            .add(identical(section, plan.quickPicksSection)
                ? M3FeedQuickPicks(key: key, section: section)
                : M3FeedSection(key: key, section: section, large: i.isEven));
      }
    } else {
      _fallback(music, sections);
    }

    if (music.userPlaylists.isNotEmpty) {
      sections.add(M3YourPlaylists(
          key: const ValueKey('playlists'), playlists: music.userPlaylists));
    }
    return sections..addAll(paged);
  }

  /// What there is to show before any feed.
  void _fallback(MusicProvider music, List<Widget> sections) {
    final recommended = music.recommendedTracks;
    final trending = music.trendingTracks;
    var made = (recommended.length > 5 ? recommended.skip(5) : recommended)
        .take(6)
        .toList();
    if (made.isEmpty) made = trending.take(6).toList();
    if (made.isNotEmpty) {
      sections.add(M3SimpleSongs(
          key: const ValueKey('made_for_you'),
          title: 'Made for you',
          tracks: made));
    }
    if (music.newReleases.isNotEmpty) {
      sections.add(M3FeedSection(
        key: const ValueKey('new_releases'),
        section: HomeSection(
          id: 'new_releases_fallback',
          title: 'New releases',
          items: [
            for (final t in music.newReleases.take(6))
              HomeItem(
                id: t.id,
                videoId: t.id.length == 11 ? t.id : null,
                browseId: t.id.length == 11 ? null : t.id,
                title: t.trackName,
                subtitle: t.artistName,
                artworkUrl: t.albumArtUrl,
                contentType: t.id.length == 11
                    ? HomeContentType.song
                    : HomeContentType.album,
              ),
          ],
          presentation: HomePresentation.grid,
          provenance: 'new_release',
        ),
      ));
    }
    if (trending.isNotEmpty) {
      sections.add(
          M3WhatsHot(key: const ValueKey('whats_hot'), tracks: trending));
    }
    final artists =
        m3ShelfArtists([...music.recentlyPlayed, ...trending].map((t) =>
            t.copyWith(artistName: m3PrimaryArtist(t.artistName))));
    if (artists.isNotEmpty) {
      sections.add(M3ShelfArtists(
          key: const ValueKey('artists'),
          title: 'Artists',
          artists: artists));
    }
  }

  Widget? _moodChips(BuildContext context) {
    if (_moods.isEmpty) return null;
    final scaler = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: math.max(48, scaler.scale(20) + 16),
      child: ListView(
        key: const PageStorageKey('home_moods'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
        children: [
          for (final mood in _moods)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Center(
                child: M3Chip(
                  label: mood.title,
                  selected: _mood?.params == mood.params,
                  onSelected: (_) => _pickMood(mood),
                ),
              ),
            ),
          M3Button(
            label: 'All moods',
            variant: M3ButtonVariant.text,
            onPressed: () => m3OpenOnce(() => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const ThemedAllGenresScreen()))),
          ),
        ],
      ),
    );
  }

  List<Widget> _moodSlivers(DiscoverMood mood) {
    final tracks = _moodTracks;
    if (tracks == null) return const [M3Wait()];
    if (tracks.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: M3Empty(
            icon: Icons.music_off_rounded,
            title: 'No songs for ${mood.title}',
            message: 'Check your connection, or pick another mood.',
            actionLabel: 'Try again',
            onAction: () => _fetchMood(mood),
          ),
        ),
      ];
    }
    final music = context.read<MusicProvider>();
    return [
      SliverToBoxAdapter(child: M3SectionHeading(mood.title)),
      M3FadeIn.sliver(
        key: ValueKey('mood_${mood.params}'),
        child: M3SongRows(
          tracks: tracks,
          onPlay: (i) =>
              music.playTrack(tracks[i], playlistTracks: tracks),
        ),
      ),
    ];
  }

  List<Widget> _feedSlivers(MusicProvider music) {
    final sections = _sections(music);
    final loading = music.isHomeLoading && !_gaveUp;
    if (sections.isEmpty) {
      if (loading) return const [M3Wait()];
      final Widget empty;
      if (music.isOfflineMode) {
        empty = M3Empty(
          icon: Icons.wifi_off_rounded,
          title: 'You\'re offline',
          message: 'Downloaded songs are in your Library.',
          actionLabel: 'Go to Library',
          onAction: () => music.requestTab(2),
        );
      } else if (music.isHomeLoadExhausted || _gaveUp) {
        empty = M3Empty.error(
          icon: Icons.cloud_off_rounded,
          title: 'Couldn\'t load your Home',
          message: 'Check your connection and try again.',
          actionLabel: 'Try again',
          onAction: _retry,
        );
      } else {
        empty = M3Empty(
          icon: Icons.library_music_rounded,
          title: 'Nothing here yet',
          message: 'Play something and Home fills up.',
          actionLabel: 'Refresh',
          onAction: _retry,
        );
      }
      return [SliverFillRemaining(hasScrollBody: false, child: empty)];
    }

    final more = loading || music.isLoadingMoreHome;
    final keys = {for (final (i, s) in sections.indexed) s.key!: i};
    return [
      M3FadeIn.sliver(
        key: const ValueKey('feed'),
        // Built as they come near.
        child: SliverList.builder(
          itemCount: sections.length,
          findChildIndexCallback: (key) => keys[key],
          itemBuilder: (context, i) => sections[i],
        ),
      ),
      if (more)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Center(
                child: M3LoadingIndicator(semanticLabel: 'Loading more')),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    context.select<MusicProvider, ReadSignature>(_read);
    final music = context.read<MusicProvider>();
    final signedIn = context.select<AuthService, bool>((a) => a.isLoggedIn);
    _followLoading(music.isHomeLoading);
    final chips = _moodChips(context);
    final feed = _mood == null ? _feedSlivers(music) : null;
    final empty = feed != null && feed.first is SliverFillRemaining;

    return NotificationListener<Notification>(
      onNotification: _loadMore,
      child: M3Page(
        title: 'Home',
        onRefresh: _refresh,
        actions: [
          M3IconButton(
            icon: Icons.settings_outlined,
            semanticLabel: 'Settings',
            onPressed: () => m3OpenSettings(context),
          ),
          const M3AccountButton(),
          const SizedBox(width: 4),
        ],
        slivers: [
          if (!signedIn)
            SliverToBoxAdapter(
              child: M3NoticeCard(
                icon: Icons.account_circle_rounded,
                title: 'Sign in to YouTube Music',
                message: 'Get picks from your own listening',
                action: M3Button(
                  label: 'Sign in',
                  onPressed: () => pushAboveShell<void>(
                      context, const LoginScreen(addAnotherAccount: false)),
                ),
              ),
            ),
          if (music.isOfflineMode && !empty)
            SliverToBoxAdapter(
              child: M3NoticeCard(
                icon: Icons.wifi_off_rounded,
                title: 'You\'re offline',
                message: 'Showing what is saved on this phone.',
                action: M3Button(
                  label: 'Go to Library',
                  variant: M3ButtonVariant.tonal,
                  onPressed: () => music.requestTab(2),
                ),
              ),
            ),
          if (chips != null)
            SliverPadding(
              padding: const EdgeInsets.only(top: 8),
              sliver: SliverToBoxAdapter(child: chips),
            ),
          if (_mood case final mood?) ..._moodSlivers(mood) else ...feed!,
        ],
      ),
    );
  }
}
