import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/playlist.dart';
import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../services/innertube/library_playlists_parser.dart';
import '../../../services/session/session_store.dart';
import '../../../widgets/song_sheet_plan.dart';
import '../../../widgets/themed_album_detail_screen.dart';
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../../widgets/themed_downloaded_songs_screen.dart';
import '../../../widgets/themed_liked_songs_screen.dart';
import '../../../widgets/themed_local_music_screen.dart';
import '../../../widgets/themed_playlist_import_screen.dart';
import '../../../widgets/themed_recently_played_screen.dart';
import '../../../widgets/themed_user_playlist_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_chip.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_fab_menu.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_press.dart';
import '../../components/m3_tone.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_motion.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';
import '../detail/m3_playlist_sheets.dart';
import '../m3_page.dart';
import '../more/m3_replay_page.dart';
import '../more/m3_route.dart';
import '../m3_song_rows.dart';
import 'm3_collections.dart';
import 'm3_library_parts.dart';
import 'm3_library_search_page.dart';
import 'm3_playlist_actions.dart';
import 'm3_shifter.dart';
import '../m3_art.dart';

/// In the order the glass library stores its own sort.
enum M3LibrarySort {
  recent('Recently added', Icons.access_time_rounded),
  name('Name', Icons.sort_by_alpha_rounded),
  songs('Most songs', Icons.format_list_numbered_rounded);

  const M3LibrarySort(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// The stored filter names, shared with the glass library.
const _filters = ['All', 'Playlists', 'Albums', 'Artists'];

const String kM3LibraryViewPref = 'm3_library_view';

class M3LibraryPage extends StatefulWidget {
  const M3LibraryPage({super.key});

  @override
  State<M3LibraryPage> createState() => _M3LibraryPageState();
}

class _M3LibraryPageState extends State<M3LibraryPage>
    with SingleTickerProviderStateMixin {
  late final M3Shifter _shifter = M3Shifter(this);
  String _filter = 'All';
  M3LibrarySort _sort = M3LibrarySort.recent;
  bool _grid = true;
  List<dynamic>? _artists;
  List<Track>? _albums;

  @override
  void initState() {
    super.initState();
    final saved = SessionStore.instance.ui;
    if (_filters.contains(saved.libraryFilter)) _filter = saved.libraryFilter;
    if (saved.librarySort >= 0 &&
        saved.librarySort < M3LibrarySort.values.length) {
      _sort = M3LibrarySort.values[saved.librarySort];
    }
    SharedPreferences.getInstance().then((p) {
      final list = p.getString(kM3LibraryViewPref) == 'list';
      if (mounted && list) setState(() => _grid = false);
    }).catchError((_) {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_load());
      context.read<MusicProvider>().loadYouTubeLibraryPlaylists();
    });
  }

  @override
  void dispose() {
    _shifter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final music = context.read<MusicProvider>();
    final artists = await music.getSmartLibraryArtists();
    final albums = await music.getSmartLibraryAlbums();
    if (!mounted) return;
    setState(() {
      _artists = artists;
      _albums = albums;
    });
  }

  Future<void> _refresh() async {
    final music = context.read<MusicProvider>();
    await _load();
    await music.loadYouTubeLibraryPlaylists(force: true);
  }

  void _remember() {
    final session = SessionStore.instance;
    unawaited(session.saveUi(session.ui
        .copyWith(libraryFilter: _filter, librarySort: _sort.index)));
  }

  void _show(String filter) {
    setState(() => _filter = filter);
    _remember();
  }

  void _setGrid(bool grid) {
    if (grid == _grid) return;
    _shifter.shift(M3Motion.of(context), reverse: true);
    setState(() => _grid = grid);
    SharedPreferences.getInstance()
        .then((p) => p.setString(kM3LibraryViewPref, grid ? 'grid' : 'list'))
        .catchError((_) => false);
  }

  Future<void> _pickSort() async {
    final picked = await showM3Choice<M3LibrarySort>(context,
        title: 'Sort by',
        values: M3LibrarySort.values,
        selected: _sort,
        label: (s) => s.label,
        icon: (s) => s.icon);
    if (picked == null || !mounted) return;
    _shifter.shift(M3Motion.of(context), reverse: false);
    setState(() => _sort = picked);
    _remember();
  }

  void _push(Widget page) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _create() async {
    final made = await showM3PlaylistEditSheet(context);
    if (made == null || !mounted) return;
    _push(m3PlaylistPage(made));
  }

  // --- The things themselves ----------------------------------------------

  M3Collection _playlist(Playlist p, String? current, bool playing) =>
      M3Collection(
        id: 'pl:${p.id}',
        title: p.name,
        subtitle: m3Count(p.tracks.length),
        art: (_) => m3PlaylistArt(p),
        page: (_) => m3PlaylistPage(p),
        current: current == p.id,
        playing: current == p.id && playing,
        onMore: () => showM3PlaylistMenu(context, p),
      );

  M3Collection _youtube(YouTubeLibraryPlaylist y) => M3Collection(
        id: 'yt:${y.browseId}',
        title: y.title,
        subtitle: 'YouTube Music',
        art: (_) =>
            M3Art(y.thumbnailUrl, icon: Icons.queue_music_rounded),
        page: (_) => m3YouTubePlaylistPage(y),
        onMore: () => showM3YouTubeMenu(context, y),
      );

  M3Collection _album(Track t) => M3Collection(
        id: 'al:${t.albumName}:${t.artistName}',
        title: t.albumName,
        subtitle: t.artistName,
        art: (_) => M3Art(t.albumArtUrl, icon: Icons.album_rounded),
        page: (_) => ThemedAlbumDetailScreen(
          albumId: '',
          albumName: t.albumName,
          artistName: t.artistName,
          albumImage: t.albumArtUrl,
          searchByName: true,
        ),
      );

  M3Collection _artist(dynamic t) {
    final name = t.artistName as String;
    final image = t.albumArtUrl as String;
    return M3Collection(
      id: 'ar:$name',
      title: name,
      art: (_) => M3Art(image, icon: Icons.person_rounded),
      page: (_) => ThemedArtistDetailScreen(
          artistId: '',
          artistName: name,
          artistImage: image,
          searchByName: true),
      round: true,
    );
  }

  List<T> _sorted<T>(List<T> items, String Function(T) name,
      [int Function(T)? songs]) {
    if (_sort == M3LibrarySort.name) {
      return List.of(items)
        ..sort((a, b) =>
            name(a).toLowerCase().compareTo(name(b).toLowerCase()));
    }
    if (_sort == M3LibrarySort.songs && songs != null) {
      return List.of(items)..sort((a, b) => songs(b).compareTo(songs(a)));
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final playlists = context
        .select<MusicProvider, List<Object>>(
            (p) => [for (final l in p.userPlaylists) l])
        .cast<Playlist>();
    final youtube =
        context.select<MusicProvider, List<YouTubeLibraryPlaylist>>(
            (p) => p.youtubeLibraryPlaylists);
    final ytFailed = context.select<MusicProvider, bool>(
        (p) => p.youtubeLibraryStatus == YouTubeLibraryStatus.error);
    final (current, playing) = context.select<MusicProvider, (String?, bool)>(
        (p) => (p.currentPlaylistId, p.isPlaying));
    final bottom = MediaQuery.paddingOf(context).bottom;

    final content = switch (_filter) {
      'Playlists' => _tab(
          [
            for (final p in _sorted<Playlist>(
                playlists, (p) => p.name, (p) => p.tracks.length))
              _playlist(p, current, playing),
            for (final y
                in _sorted<YouTubeLibraryPlaylist>(youtube, (y) => y.title))
              _youtube(y),
          ],
          empty: M3Empty(
            icon: Icons.queue_music_rounded,
            title: 'No playlists yet',
            message: 'Make one, or bring one over from Spotify.',
            actionLabel: 'New playlist',
            onAction: _create,
          ),
          header: M3Button(
            label: 'Manage playlists',
            icon: Icons.tune_rounded,
            variant: M3ButtonVariant.text,
            onPressed: () => _push(const ThemedUserPlaylistScreen()),
          ),
        ),
      'Albums' => _tab(
          [
            for (final t in _sorted<Track>(
                _albums ?? const [], (t) => t.albumName))
              _album(t),
          ],
          loading: _albums == null,
          empty: const M3Empty(
            icon: Icons.album_rounded,
            title: 'No albums yet',
            message: 'Albums of the songs you like and play show up here.',
          ),
        ),
      'Artists' => _tab(
          [
            for (final t in _sorted<dynamic>(
                _artists ?? const [], (t) => t.artistName as String))
              _artist(t),
          ],
          loading: _artists == null,
          empty: const M3Empty(
            icon: Icons.person_rounded,
            title: 'No artists yet',
            message: 'Artists you like and play show up here.',
          ),
        ),
      _ => _all(playlists, youtube, current, playing),
    };

    return Stack(
      children: [
        M3Page(
          title: 'Library',
          onRefresh: _refresh,
          actions: [
            M3IconButton(
              icon: Icons.search_rounded,
              semanticLabel: 'Search your library',
              onPressed: () => _push(const M3LibrarySearchPage()),
            ),
          ],
          slivers: [
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                    horizontal: kM3PageSide, vertical: 8),
                child: Row(
                  children: [
                    for (final f in _filters) ...[
                      if (f != _filters.first) const SizedBox(width: 8),
                      M3Chip(
                        label: f,
                        selected: _filter == f,
                        onSelected: (_) => _show(f),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            ...content,
            if (ytFailed && (_filter == 'All' || _filter == 'Playlists'))
              SliverToBoxAdapter(
                child: M3SectionHeading(
                  'YouTube Music',
                  subtitle: 'Your playlists could not be loaded',
                  actionLabel: 'Retry',
                  onAction: () => context
                      .read<MusicProvider>()
                      .loadYouTubeLibraryPlaylists(force: true),
                ),
              ),
            // Clear of the button that makes things.
            const SliverToBoxAdapter(child: SizedBox(height: 72)),
          ],
        ),
        PositionedDirectional(
          end: 16,
          bottom: bottom + 16,
          child: M3FabMenu(
            label: 'Add to library',
            items: [
              M3FabMenuItem(
                icon: Icons.playlist_add_rounded,
                label: 'New playlist',
                onTap: _create,
              ),
              M3FabMenuItem(
                icon: Icons.ios_share_rounded,
                label: 'Import from Spotify',
                onTap: () => _push(const ThemedPlaylistImportScreen()),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One kind of thing: how to sort it, grid or list, then all of it.
  List<Widget> _tab(List<M3Collection> items,
          {required Widget empty, bool loading = false, Widget? header}) =>
      [
        if (loading)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: M3LoadingGate(loading: true, child: SizedBox.expand()),
          )
        else if (items.isEmpty)
          SliverFillRemaining(hasScrollBody: false, child: empty)
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Expanded(
                    child: M3SortButton(label: _sort.label, onTap: _pickSort),
                  ),
                  M3IconButton(
                    icon: Icons.view_list_rounded,
                    semanticLabel: 'List view',
                    selected: !_grid,
                    onPressed: () => _setGrid(false),
                  ),
                  M3IconButton(
                    icon: Icons.grid_view_rounded,
                    semanticLabel: 'Grid view',
                    selected: _grid,
                    onPressed: () => _setGrid(true),
                  ),
                ],
              ),
            ),
          ),
          M3CollectionSliver(items: items, grid: _grid, shifter: _shifter),
          if (header != null)
            SliverToBoxAdapter(child: Center(child: header)),
        ],
      ];

  List<Widget> _all(List<Playlist> playlists,
      List<YouTubeLibraryPlaylist> youtube, String? current, bool playing) {
    final albums = (_albums ?? const <Track>[]).take(15).toList();
    final artists = (_artists ?? const <dynamic>[]).take(15).toList();
    return [
      const SliverToBoxAdapter(child: _Pinned()),
      const _Recent(),
      SliverToBoxAdapter(
        child: M3SectionHeading(
          'Playlists',
          onAction: () => _push(const ThemedUserPlaylistScreen()),
        ),
      ),
      SliverToBoxAdapter(
        child: M3CollectionShelf(
          leading: _NewCard(onTap: _create),
          items: [
            for (final p in playlists) _playlist(p, current, playing),
            for (final y in youtube) _youtube(y),
          ],
        ),
      ),
      if (albums.isNotEmpty) ...[
        SliverToBoxAdapter(
          child:
              M3SectionHeading('Albums', onAction: () => _show('Albums')),
        ),
        SliverToBoxAdapter(
          child: M3CollectionShelf(
              items: [for (final t in albums) _album(t)]),
        ),
      ],
      if (artists.isNotEmpty) ...[
        SliverToBoxAdapter(
          child:
              M3SectionHeading('Artists', onAction: () => _show('Artists')),
        ),
        SliverToBoxAdapter(
          child: M3CollectionShelf(
              side: 112, items: [for (final t in artists) _artist(t)]),
        ),
      ],
    ];
  }
}

/// The first tile of the playlist shelf.
class _NewCard extends StatelessWidget {
  const _NewCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return M3Press(
      onTap: onTap,
      semanticLabel: 'New playlist',
      builder: (context, pressed, states) => Transform.scale(
        scale: 1 - .04 * pressed,
        child: SizedBox.square(
          dimension: 132,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(M3Corners.extraLarge),
            ),
            child:
                Icon(Icons.add_rounded, size: 40, color: scheme.primary),
          ),
        ),
      ),
    );
  }
}

/// Liked songs large, downloads and this phone beside each other, and the
/// lesser places under them.
class _Pinned extends StatelessWidget {
  const _Pinned();

  @override
  Widget build(BuildContext context) {
    final (liked, local, recent) =
        context.select<MusicProvider, (int, int, int)>((p) =>
            (p.likedSongs.length, p.localTracks.length, p.recentlyPlayed.length));
    return Padding(
      padding: const EdgeInsets.fromLTRB(kM3PageSide, 8, kM3PageSide, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Tile(
            title: 'Liked songs',
            subtitle: m3Count(liked),
            icon: Icons.favorite_rounded,
            tone: M3Tone.primaryContainer,
            corners: const BorderRadius.all(
                Radius.circular(M3Corners.extraLargeIncreased)),
            large: true,
            page: (_) => const ThemedLikedSongsScreen(),
          ),
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _Tile(
                    title: 'Downloads',
                    subtitle: 'Plays offline',
                    icon: Icons.download_rounded,
                    tone: M3Tone.tertiaryContainer,
                    corners: const BorderRadius.all(
                        Radius.circular(M3Corners.large)),
                    page: (_) => const ThemedDownloadedSongsScreen(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Tile(
                    title: 'On this phone',
                    subtitle: m3Count(local),
                    icon: Icons.folder_rounded,
                    tone: M3Tone.secondaryContainer,
                    corners: const BorderRadius.all(
                        Radius.circular(M3Corners.extraExtraLarge)),
                    page: (_) => const ThemedLocalMusicScreen(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              M3Button(
                label: 'History, ${m3Count(recent)}',
                icon: Icons.history_rounded,
                variant: M3ButtonVariant.tonal,
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => const ThemedRecentlyPlayedScreen())),
              ),
              M3Button(
                label: 'Replay',
                icon: Icons.auto_awesome_rounded,
                variant: M3ButtonVariant.tonal,
                onPressed: () => m3Push<void>(context, const M3ReplayPage()),
              ),
              M3Button(
                label: 'Import',
                icon: Icons.ios_share_rounded,
                variant: M3ButtonVariant.tonal,
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => const ThemedPlaylistImportScreen())),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tone,
    required this.corners,
    required this.page,
    this.large = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final M3Tone tone;
  final BorderRadius corners;
  final WidgetBuilder page;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final fill = tone.container(scheme);
    final ink = tone.content(scheme);
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: (large
                  ? type.emphasized.headlineSmall
                  : type.emphasized.titleMedium)!
              .copyWith(color: ink),
        ),
        Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: type.baseline.bodyMedium!
              .copyWith(color: m3QuietOn(fill, ink)),
        ),
      ],
    );
    return M3Open(
      page: page,
      corner: corners.topLeft.x,
      builder: (context, open) => M3Press(
        onTap: open,
        semanticLabel: '$title, $subtitle',
        stateLayerColor: ink,
        stateLayerShape: (_) =>
            RoundedRectangleBorder(borderRadius: corners),
        builder: (context, pressed, states) => DecoratedBox(
          decoration: BoxDecoration(color: fill, borderRadius: corners),
          child: Padding(
            padding: EdgeInsets.all(large ? 20 : 16),
            child: large
                ? Row(
                    children: [
                      Expanded(child: words),
                      Icon(icon, size: 40, color: ink),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon, color: ink),
                      const SizedBox(height: 12),
                      words,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// The last few songs heard.
class _Recent extends StatelessWidget {
  const _Recent();

  @override
  Widget build(BuildContext context) {
    final ids = context.select<MusicProvider, String>(
        (p) => p.recentlyPlayed.take(4).map((t) => t.id).join(','));
    if (ids.isEmpty) return const SliverToBoxAdapter();
    final music = context.read<MusicProvider>();
    final all = music.recentlyPlayed;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: M3SectionHeading(
            'Recently played',
            onAction: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const ThemedRecentlyPlayedScreen())),
          ),
        ),
        M3SongRows(
          tracks: all.take(4).toList(),
          origin: SongSheetOrigin.history,
          onPlay: (i) => music.playTrack(all[i],
              playlistTracks: all, playlistId: 'recently_played'),
        ),
      ],
    );
  }
}
