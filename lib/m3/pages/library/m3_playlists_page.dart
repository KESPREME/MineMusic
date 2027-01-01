import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/playlist.dart';
import '../../../presentation/playlists/offline_status.dart';
import '../../../presentation/playlists/playlist_query.dart';
import '../../../providers/music_provider.dart';
import '../../../services/downloads/download_manager.dart';
import '../../../services/innertube/library_playlists_parser.dart';
import '../../../utils/last_result.dart';
import '../../../widgets/themed_liked_songs_screen.dart';
import '../../../widgets/themed_playlist_import_screen.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_chip.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_search_field.dart';
import '../../components/m3_track_row.dart';
import '../../tokens/m3_motion.dart';
import '../detail/m3_playlist_sheets.dart';
import '../m3_page.dart';
import 'm3_collections.dart';
import 'm3_library_parts.dart';
import 'm3_playlist_actions.dart';
import 'm3_shifter.dart';
import '../m3_art.dart';
import '../../../services/backup/restore_signal.dart';

// The keys the glass page saves under, so a choice holds in both themes.
const String _sortPref = 'playlists_sort_v1';
const String _viewPref = 'playlists_view_v1';

IconData _sortIcon(PlaylistSort s) => switch (s) {
      PlaylistSort.recentlyUpdated => Icons.update_rounded,
      PlaylistSort.recentlyPlayed => Icons.history_rounded,
      PlaylistSort.name => Icons.sort_by_alpha_rounded,
      PlaylistSort.mostSongs => Icons.format_list_numbered_rounded,
      PlaylistSort.custom => Icons.drag_indicator_rounded,
    };

/// Every playlist of the listener's, and those of their YouTube Music account.
class M3PlaylistsPage extends StatefulWidget {
  const M3PlaylistsPage({super.key, this.now});

  /// A fixed clock, for tests.
  final DateTime? now;

  @override
  State<M3PlaylistsPage> createState() => _M3PlaylistsPageState();
}

class _M3PlaylistsPageState extends State<M3PlaylistsPage>
    with SingleTickerProviderStateMixin {
  late final M3Shifter _shifter = M3Shifter(this);
  final _search = TextEditingController();
  /// The remembered sort and view as last seen, so that a later visit is right
  /// from its first frame instead of sorting twice during the entrance.
  static PlaylistSort _savedSort = PlaylistSort.recentlyUpdated;
  static bool _savedGrid = false;

  PlaylistQuery _query = PlaylistQuery(sort: _savedSort);
  bool _grid = _savedGrid;
  bool _youtubeOnly = false;

  final _matches = LastResult<List<PlaylistMatch>>();
  final _ytShown = LastResult<List<YouTubeLibraryPlaylist>>();
  final _offline = PlaylistOfflineCache();

  /// Also after a restore from a backup.
  void _readStored() {
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      final sort = PlaylistSort.fromName(p.getString(_sortPref));
      final grid = p.getString(_viewPref) == 'grid';
      _savedSort = sort;
      _savedGrid = grid;
      if (sort == _query.sort && grid == _grid) return;
      setState(() {
        _query = _query.copyWith(sort: sort);
        _grid = grid;
      });
    }).catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<MusicProvider>().loadYouTubeLibraryPlaylists();
    });
    _readStored();
    restoredData.addListener(_readStored);
  }

  @override
  void dispose() {
    restoredData.removeListener(_readStored);
    _shifter.dispose();
    _search.dispose();
    super.dispose();
  }

  void _save(String key, String value) => unawaited(
      SharedPreferences.getInstance()
          .then((p) => p.setString(key, value))
          .catchError((_) => false));

  void _setGrid(bool grid) {
    if (grid == _grid) return;
    _shifter.shift(M3Motion.of(context), reverse: true);
    _savedGrid = grid;
    setState(() => _grid = grid);
    _save(_viewPref, grid ? 'grid' : 'list');
  }

  Future<void> _pickSort() async {
    final picked = await showM3Choice<PlaylistSort>(context,
        title: 'Sort by',
        values: PlaylistSort.values,
        selected: _query.sort,
        label: (s) => s.label,
        icon: _sortIcon);
    if (picked == null || !mounted) return;
    _shifter.shift(M3Motion.of(context), reverse: false);
    _savedSort = picked;
    setState(() => _query = _query.copyWith(sort: picked));
    _save(_sortPref, picked.name);
  }

  void _clear() {
    _search.clear();
    setState(() =>
        _query = _query.copyWith(search: '', filter: PlaylistFilter.all));
  }

  Future<void> _create() async {
    final made = await showM3PlaylistEditSheet(context);
    if (made != null && mounted) {
      Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => m3PlaylistPage(made)));
    }
  }

  M3Collection _liked(int count) => M3Collection(
        id: 'liked',
        title: 'Liked songs',
        subtitle: m3Count(count),
        art: (context) {
          final scheme = Theme.of(context).colorScheme;
          return ColoredBox(
            color: scheme.primaryContainer,
            child: Center(
              child: Icon(Icons.favorite_rounded,
                  color: scheme.onPrimaryContainer),
            ),
          );
        },
        page: (_) => const ThemedLikedSongsScreen(),
      );

  M3Collection _item(PlaylistMatch m, String? current, bool playing,
      bool Function(String) downloaded) {
    final p = m.playlist;
    final hit = m.containsSong;
    final offline = _offline.of(p, downloaded);
    return M3Collection(
      id: p.id,
      title: p.name,
      subtitle: [
        if (p.pinned) 'Pinned',
        if (hit != null)
          'Contains "$hit"'
        else ...[
          playlistMetaLine(p, widget.now ?? DateTime.now()),
          if (offline) 'Downloaded',
        ],
      ].join(' · '),
      art: (_) => m3PlaylistArt(p),
      page: (_) => m3PlaylistPage(p),
      current: current == p.id,
      playing: current == p.id && playing,
      onMore: () => showM3PlaylistMenu(context, p),
      endAction: M3RowAction(
        icon: Icons.delete_outline_rounded,
        label: 'Delete playlist',
        removes: true,
        onCommit: () => m3DeletePlaylist(context, p),
      ),
    );
  }

  M3Collection _youtube(YouTubeLibraryPlaylist y) => M3Collection(
        id: 'yt:${y.browseId}',
        title: y.title,
        subtitle: 'YouTube Music',
        art: (_) => M3Art(y.thumbnailUrl, icon: Icons.queue_music_rounded),
        cover: y.thumbnailUrl,
        page: (_) => m3YouTubePlaylistPage(y),
        onMore: () => showM3YouTubeMenu(context, y),
      );

  @override
  Widget build(BuildContext context) {
    final all = context
        .select<MusicProvider, List<Object>>(
            (p) => [for (final l in p.userPlaylists) l])
        .cast<Playlist>();
    final (current, playing) = context.select<MusicProvider, (String?, bool)>(
        (p) => (p.currentPlaylistId, p.isPlaying));
    final likedCount =
        context.select<MusicProvider, int>((p) => p.likedSongs.length);
    final status = context.select<MusicProvider, YouTubeLibraryStatus>(
        (p) => p.youtubeLibraryStatus);
    final ytAll =
        context.select<MusicProvider, List<YouTubeLibraryPlaylist>>(
            (p) => p.youtubeLibraryPlaylists);
    // A download finished or removed: filters and marks follow.
    context.select<MusicProvider, int>((_) => DownloadManager.libraryRevision);
    final music = context.read<MusicProvider>();
    bool downloaded(String id) => music.isTrackDownloadedSync(id);

    final playedAt = <String, int>{
      if (_query.sort == PlaylistSort.recentlyPlayed)
        for (final p in all)
          if (music.playlistLastPlayedMs(p.id) case final ms?) p.id: ms,
    };
    final matches = _matches.of(
        all,
        [
          _query.sort,
          _query.filter,
          _query.search,
          if (_query.filter == PlaylistFilter.downloaded)
            DownloadManager.libraryRevision,
          for (final e in playedAt.entries) ...[e.key, e.value],
        ],
        () => applyPlaylistQuery(all, _query,
            playedAt: playedAt, isDownloaded: downloaded));
    final words = normalizeName(_query.search)
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    final ytShown = words.isEmpty
        ? ytAll
        : _ytShown.of(
            ytAll,
            [_query.search],
            () => [
                  for (final y in ytAll)
                    if (words.every(normalizeName(y.title).contains)) y,
                ]);
    final showLiked = !_youtubeOnly &&
        _query.filter == PlaylistFilter.all &&
        words.every(normalizeName('Liked Songs').contains);
    final hasYouTube = status != YouTubeLibraryStatus.signedOut &&
        status != YouTubeLibraryStatus.idle;
    final showYouTube = hasYouTube &&
        (_youtubeOnly || _query.filter == PlaylistFilter.all);
    final empty = all.isEmpty &&
        ytAll.isEmpty &&
        status != YouTubeLibraryStatus.loading;
    final reorderable = _query.sort == PlaylistSort.custom &&
        !_query.isNarrowed &&
        !_grid &&
        !_youtubeOnly &&
        matches.length > 1;
    final hasImported = all.any((p) => !p.isUserCreated);

    return M3Page(
      title: 'Your playlists',
      subtitle: [
        m3Count(all.length, 'playlist'),
        if (ytAll.isNotEmpty) '${ytAll.length} from YouTube Music',
      ].join(' · '),
      onRefresh: () => music.loadYouTubeLibraryPlaylists(force: true),
      actions: [
        M3IconButton(
          icon: Icons.add_rounded,
          semanticLabel: 'New playlist',
          onPressed: _create,
        ),
      ],
      slivers: [
        if (empty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: M3Empty(
                    icon: Icons.queue_music_rounded,
                    title: 'Make your first playlist',
                    message: 'Playlists you make or import live here.',
                    actionLabel: 'New playlist',
                    onAction: _create,
                  ),
                ),
                M3Button(
                  label: 'Import from Spotify',
                  variant: M3ButtonVariant.text,
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) =>
                              const ThemedPlaylistImportScreen())),
                ),
              ],
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: M3SearchField(
                controller: _search,
                hint: 'Search your playlists',
                onChanged: (v) =>
                    setState(() => _query = _query.copyWith(search: v)),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  for (final f in PlaylistFilter.values)
                    if (f != PlaylistFilter.imported || hasImported)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: M3Chip(
                          label: f.label,
                          selected: !_youtubeOnly && _query.filter == f,
                          onSelected: (_) => setState(() {
                            _youtubeOnly = false;
                            _query = _query.copyWith(filter: f);
                          }),
                        ),
                      ),
                  if (hasYouTube)
                    M3Chip(
                      label: 'YouTube Music',
                      icon: Icons.smart_display_rounded,
                      selected: _youtubeOnly,
                      onSelected: (_) => setState(() {
                        _youtubeOnly = !_youtubeOnly;
                        _query =
                            _query.copyWith(filter: PlaylistFilter.all);
                      }),
                    ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Expanded(
                    child: M3SortButton(
                        label: _query.sort.label, onTap: _pickSort),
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
          if (!_youtubeOnly && matches.isEmpty && !showLiked)
            SliverToBoxAdapter(
              child: M3Empty(
                icon: Icons.search_off_rounded,
                title: 'No playlists match',
                actionLabel: 'Clear',
                onAction: _clear,
              ),
            )
          else if (reorderable) ...[
            if (showLiked)
              M3CollectionSliver(
                  items: [_liked(likedCount)],
                  grid: false,
                  shifter: _shifter),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              sliver: SliverReorderableList(
                itemCount: matches.length,
                onReorderItem: (from, to) {
                  final ids = [for (final m in matches) m.playlist.id];
                  ids.insert(to, ids.removeAt(from));
                  music.setPlaylistOrder(ids);
                },
                itemBuilder: (context, i) {
                  final item =
                      _item(matches[i], current, playing, downloaded);
                  return Padding(
                    key: ValueKey(item.id),
                    padding: const EdgeInsets.only(bottom: 4),
                    child: M3TrackRow(
                      title: item.title,
                      subtitle: item.subtitle,
                      cover: item.art(context),
                      current: item.current,
                      playing: item.playing,
                      position: M3RowPosition.of(i, matches.length),
                      onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(builder: item.page)),
                      trailing: M3IconButton(
                        icon: Icons.more_vert_rounded,
                        semanticLabel: 'More for ${item.title}',
                        onPressed: item.onMore,
                      ),
                      dragHandle: ReorderableDragStartListener(
                        index: i,
                        child: Semantics(
                          label: 'Drag to reorder ${item.title}',
                          child: const SizedBox.square(
                              dimension: 48,
                              child: Icon(Icons.drag_handle_rounded)),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ] else if (!_youtubeOnly)
            M3CollectionSliver.builder(
              grid: _grid,
              shifter: _shifter,
              count: matches.length + (showLiked ? 1 : 0),
              itemAt: (i) => showLiked && i == 0
                  ? _liked(likedCount)
                  : _item(matches[i - (showLiked ? 1 : 0)], current, playing,
                      downloaded),
            ),
        ],
        if (!empty && showYouTube) ...[
          const SliverToBoxAdapter(
              child: M3SectionHeading('YouTube Music')),
          if (status == YouTubeLibraryStatus.error)
            SliverToBoxAdapter(
              child: M3Empty.error(
                title: 'Could not load your YouTube playlists',
                actionLabel: 'Retry',
                onAction: () =>
                    music.loadYouTubeLibraryPlaylists(force: true),
              ),
            )
          else if (ytShown.isNotEmpty)
            M3CollectionSliver.builder(
                grid: _grid,
                shifter: _shifter,
                count: ytShown.length,
                itemAt: (i) => _youtube(ytShown[i]))
          else if (status == YouTubeLibraryStatus.loading)
            const SliverToBoxAdapter(
              child: SizedBox(
                  height: 96,
                  child: M3LoadingGate(
                      loading: true, child: SizedBox.expand())),
            )
          else
            SliverToBoxAdapter(
              child: M3Empty(
                icon: Icons.queue_music_rounded,
                title: words.isEmpty
                    ? 'No playlists on this account'
                    : 'No playlists match',
              ),
            ),
        ],
      ],
    );
  }
}
