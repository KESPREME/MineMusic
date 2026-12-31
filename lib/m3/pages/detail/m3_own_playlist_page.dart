import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../m3_foot_fade.dart';
import '../../../core/navigation/sheet_stack.dart';
import '../../../models/playlist.dart';
import '../../../models/track.dart';
import '../../../presentation/liked/liked_songs_query.dart';
import '../../../providers/music_provider.dart';
import '../../../utils/last_result.dart';
import '../../../widgets/global_music_overlay.dart' show PlayerAwarePopScope;
import '../../../widgets/playlist/playlist_cover.dart'
    show playlistCollageCovers;
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_snack.dart';
import '../../components/m3_track_row.dart';
import '../../player/m3_queue_list.dart';
import '../m3_song_cover.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_type.dart';
import '../../player/m3_mini_host.dart';
import '../m3_song_rows.dart';
import 'm3_detail_art.dart';
import 'm3_detail_frame.dart';
import 'm3_detail_parts.dart';
import 'm3_playlist_sheets.dart';
import 'm3_selection.dart';
import '../../../services/downloads/download_manager.dart';

/// Orders a playlist can be read in; the first is its own.
const _sorts = [
  LikedSort.recentlyAdded,
  LikedSort.title,
  LikedSort.artist,
  LikedSort.album,
];

String _sortName(LikedSort s) =>
    s == LikedSort.recentlyAdded ? 'Playlist order' : s.label;

/// One of the listener's own playlists, read live from the provider.
class M3OwnPlaylistPage extends StatefulWidget {
  const M3OwnPlaylistPage({super.key, required this.playlistId});

  final String playlistId;

  @override
  State<M3OwnPlaylistPage> createState() => _M3OwnPlaylistPageState();
}

class _M3OwnPlaylistPageState extends State<M3OwnPlaylistPage> {
  final Set<String> _selected = {};
  final _search = TextEditingController();
  LikedQuery _query = const LikedQuery();
  bool _searching = false;
  bool _reordering = false;
  bool _leaving = false;

  // Worked out once per playlist (an edit makes a new one) and query.
  final _ids = LastResult<List<String>>();
  final _visible = LastResult<List<Track>>();
  final _duration = LastResult<String?>();

  MusicProvider get _music => context.read<MusicProvider>();

  /// The playlist as it is now, which is not as it was when a sheet opened.
  Playlist? get _live => _music.playlistById(widget.playlistId);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  // ── Playing ──────────────────────────────────────────────────────────────

  void _play(List<Track> list, [int index = 0]) {
    if (list.isEmpty) return;
    _music.markPlaylistPlayed(widget.playlistId);
    _music.playTrack(list[index],
        playlistTracks: List<Track>.of(list),
        playlistId: widget.playlistId);
  }

  void _shuffle(List<Track> tracks) {
    if (tracks.isEmpty) return;
    final list = List<Track>.of(tracks)..shuffle();
    // Starting on the song already playing would pause it.
    if (list.length > 1 && list.first.id == _music.currentTrack?.id) {
      list.add(list.removeAt(0));
    }
    _play(list);
  }

  // ── Actions ──────────────────────────────────────────────────────────────

  void _remove(BuildContext context, Iterable<String> ids) {
    final music = _music;
    final id = widget.playlistId;
    final removed = music.removeTracksFromPlaylist(id, ids);
    if (removed.isEmpty) return;
    showM3Snack(
      context,
      message: removed.length == 1
          ? 'Removed ${removed.first.track.trackName}'
          : 'Removed ${m3Songs(removed.length)}',
      onUndo: () => music.restorePlaylistTracks(id, removed),
    );
  }

  void _delete(BuildContext context) {
    final music = _music;
    // Leaving on purpose: the deleted elsewhere path must not pop again.
    _leaving = true;
    final removed = music.deletePlaylistWithUndo(widget.playlistId);
    if (removed == null) return;
    showM3Snack(
      context,
      message: 'Deleted ${removed.playlist.name}',
      onUndo: () => music.restorePlaylist(removed),
    );
    Navigator.of(context).maybePop();
  }

  void _startReorder() => setState(() {
        _reordering = true;
        _searching = false;
        _search.clear();
        _query = const LikedQuery();
      });

  void _more(BuildContext context, Playlist p) {
    void live(void Function(Playlist) act) {
      final now = _live;
      if (now == null) {
        showM3Snack(context, message: 'That playlist was deleted');
      } else {
        act(now);
      }
    }

    // Over the menu: saved or added, both go; left alone, the menu is back.
    Future<VoidCallback?> edit() async {
      final now = _live;
      if (now == null) return () => live((_) {});
      final saved = await showM3PlaylistEditSheet(context, existing: now);
      return saved == null ? null : sheetDone;
    }

    Future<VoidCallback?> addSongs() async {
      final now = _live;
      if (now == null) return () => live((_) {});
      final before = now.tracks.length;
      await showM3AddSongsSheet(context, now.id);
      return (_live?.tracks.length ?? 0) > before ? sheetDone : null;
    }

    m3ShowChoices(context, title: p.name, choices: [
      M3Choice.over(Icons.edit_rounded, 'Edit details', edit),
      M3Choice.over(Icons.playlist_add_rounded, 'Add songs', addSongs),
      if (p.tracks.length > 1)
        M3Choice(
            Icons.drag_indicator_rounded, 'Reorder songs', _startReorder),
      if (p.tracks.isNotEmpty) ...[
        M3Choice(
            Icons.checklist_rounded,
            'Select songs',
            () => live(
                (l) => setState(() => _selected.add(l.tracks.first.id)))),
        M3Choice(Icons.queue_music_rounded, 'Add all to queue',
            () => live((l) => m3Queue(context, l.tracks))),
        M3Choice(Icons.download_rounded, 'Download all',
            () => live((l) => m3Download(context, l.tracks))),
      ],
      M3Choice(
          p.pinned ? Icons.push_pin_outlined : Icons.push_pin_rounded,
          p.pinned ? 'Unpin' : 'Pin to top',
          () => live((l) => _music.setPlaylistPinned(l.id, !p.pinned))),
      M3Choice(Icons.delete_outline_rounded, 'Delete playlist',
          () => live((_) => _delete(context)),
          danger: true),
    ]);
  }

  void _sortSheet(BuildContext context) {
    m3ShowChoices(context, title: 'Sort by', choices: [
      for (final s in _sorts)
        M3Choice(Icons.sort_rounded, _sortName(s),
            () => setState(() => _query = _query.copyWith(sort: s)),
            active: s == _query.sort),
    ]);
  }

  void _closeSearch() => setState(() {
        _searching = false;
        _search.clear();
        _query = _query.copyWith(search: '');
      });

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final p = context.select<MusicProvider, Playlist?>(
        (m) => m.playlistById(widget.playlistId));
    // A download finished or removed: filters and marks follow.
    context.select<MusicProvider, int>((_) => DownloadManager.libraryRevision);
    if (p == null) {
      // Deleted elsewhere: close this page only, and only while it is on top.
      if (!_leaving && (ModalRoute.of(context)?.isCurrent ?? false)) {
        _leaving = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).maybePop();
        });
      }
      return const Scaffold();
    }
    if (_selected.isNotEmpty) {
      final ids = {for (final t in p.tracks) t.id};
      _selected.removeWhere((id) => !ids.contains(id));
    }
    if (p.tracks.length < 2) _reordering = false;

    final cover = p.imageUrl.isNotEmpty
        ? p.imageUrl
        : playlistCollageCovers(p).firstOrNull ?? '';
    return M3CoverScope(
      url: cover,
      child: PlayerAwarePopScope(
        child: PopScope(
          canPop: _selected.isEmpty && !_reordering && !_searching,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_selected.isNotEmpty) {
              setState(_selected.clear);
            } else if (_reordering) {
              setState(() => _reordering = false);
            } else if (_searching) {
              _closeSearch();
            }
          },
          child: _reordering
              ? M3ClearOfMini(
                  child: Builder(builder: (context) => _reorder(context, p)))
              : Builder(builder: (context) => _page(context, p, cover)),
        ),
      ),
    );
  }

  Widget _reorder(BuildContext context, Playlist p) {
    final scheme = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final height =
        math.max(64.0, scaler.scale(24) + scaler.scale(20) + 20).ceilToDouble();
    Widget row(BuildContext context, int i,
            {Widget? handle, M3RowPosition? position}) =>
        M3TrackRow(
          title: p.tracks[i].trackName,
          subtitle: p.tracks[i].artistName,
          cover: m3SongCover(p.tracks[i]),
          dragHandle: handle,
          position: position,
        );
    return Scaffold(
      backgroundColor: scheme.surface,
      body: M3FootFade(child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
                16, MediaQuery.paddingOf(context).top, 8, 0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kM3DetailBar),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Drag to reorder',
                        style: M3Type.of(context)
                            .emphasized
                            .titleLarge!
                            .copyWith(color: scheme.onSurface)),
                  ),
                  M3Button(
                    label: 'Done',
                    onPressed: () => setState(() => _reordering = false),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: M3QueueList(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom),
              blocks: [
                M3QueueRows(
                  'songs',
                  keys: [for (final t in p.tracks) t.id],
                  rowHeight: height,
                  row: (context, i, handle, position) =>
                      row(context, i, handle: handle, position: position),
                  lifted: (context, i) => row(context, i,
                      handle: const Icon(Icons.drag_handle_rounded),
                      position: M3RowPosition.single),
                  // The provider takes the slot in the list before the move.
                  onMove: (from, to) => _music.reorderPlaylistTrack(
                      p.id, from, to > from ? to + 1 : to),
                ),
              ],
            ),
          ),
        ],
      )),
    );
  }

  Widget _page(BuildContext context, Playlist p, String cover) {
    final music = context.read<MusicProvider>();
    final stamp = [p.tracks.length];
    final ids = _ids.of([p], stamp, () => [for (final t in p.tracks) t.id]);
    final now = m3PlayingHere(context, ids, p.id);
    final visible = _visible.of([p], [_query.sort, _query.search, ...stamp],
        () => applyLikedQuery(p.tracks, _query));
    final picking = _selected.isNotEmpty;
    final duration = _duration.of(
        [p], stamp, () => formatCollectionDuration(p.tracks));
    final facts = [
      p.isUserCreated ? 'Made by you' : 'Imported playlist',
      p.tracks.isEmpty ? 'No songs' : m3Songs(p.tracks.length),
      if (duration != null) duration,
    ].join(' · ');
    final empty = p.tracks.isEmpty;
    void play() {
      if (now.here) {
        now.playing ? music.pauseTrack() : music.resumeTrack();
      } else {
        _play(visible);
      }
    }

    List<Track> picked() =>
        [for (final t in visible) if (_selected.contains(t.id)) t];
    void done(void Function(List<Track>) act) {
      final list = picked();
      setState(_selected.clear);
      act(list);
    }

    final all = visible.isNotEmpty &&
        visible.every((t) => _selected.contains(t.id));
    final mosaic = p.imageUrl.isNotEmpty
        ? [p.imageUrl]
        : playlistCollageCovers(p);

    return M3DetailFrame(
      title: p.name,
      cover: M3Mosaic(mosaic, large: true, under: m3Tapped(context)),
      byline: p.description.isEmpty ? null : p.description,
      facts: facts,
      playing: now.playing,
      onPlay: empty ? null : play,
      buttons: m3HeaderButtons(
        here: now.here,
        playing: now.playing,
        onPlay: empty ? null : play,
        onShuffle: empty ? null : () => _shuffle(visible),
        rest: [
          M3DownloadButton(p.tracks),
          M3IconButton(
            icon: Icons.more_vert_rounded,
            semanticLabel: 'More',
            onPressed: () => _more(context, p),
          ),
          M3Button(
            label: 'Add songs',
            icon: Icons.add_rounded,
            variant: M3ButtonVariant.tonal,
            onPressed: () => showM3AddSongsSheet(context, p.id),
          ),
        ],
      ),
      bar: picking
          ? M3SelectionBar(
              count: _selected.length,
              all: all,
              onClose: () => setState(_selected.clear),
              onAll: () => setState(() => all
                  ? _selected.clear()
                  : _selected.addAll(visible.map((t) => t.id))),
            )
          : null,
      floating: picking
          ? m3SelectionToolbar(
              onPlay: () => done(_play),
              onQueue: () => done((l) => m3Queue(context, l)),
              onDownload: () => done((l) => m3Download(context, l)),
              onAddTo: () =>
                  done((l) => showM3AddToPlaylistSheet(context, l)),
              onRemove: () =>
                  done((l) => _remove(context, l.map((t) => t.id))),
            )
          : null,
      slivers: empty
          ? [
              M3EmptySliver(M3Empty(
                icon: Icons.queue_music_rounded,
                title: 'This playlist is empty',
                message: 'Add songs to start listening.',
                actionLabel: 'Add songs',
                onAction: () => showM3AddSongsSheet(context, p.id),
              ))
            ]
          : [
              SliverToBoxAdapter(
                child: M3ListTools(
                  title: 'Songs',
                  subtitle: _query.sort == LikedSort.recentlyAdded
                      ? null
                      : _sortName(_query.sort),
                  searching: _searching,
                  controller: _search,
                  hint: 'Find in this playlist',
                  onSearch: () => setState(() => _searching = true),
                  onClose: _closeSearch,
                  onChanged: (v) => setState(
                      () => _query = _query.copyWith(search: v)),
                  onSort: () => _sortSheet(context),
                ),
              ),
              if (visible.isEmpty)
                M3EmptySliver(M3Empty(
                  icon: Icons.search_off_rounded,
                  title: 'No songs match "${_query.search}"',
                  actionLabel: 'Clear search',
                  onAction: _closeSearch,
                ))
              else
                M3SongRows(
                  tracks: visible,
                  playlistId: p.id,
                  onPlay: (i) => _play(visible, i),
                  subtitle: (t, _) => t.durationText.isEmpty
                      ? t.artistName
                      : '${t.artistName} · ${t.durationText}',
                  selected: picking ? _selected : null,
                  onSelect: (t) => setState(() => _selected.contains(t.id)
                      ? _selected.remove(t.id)
                      : _selected.add(t.id)),
                  endAction: (t, _) => M3RowAction(
                    icon: Icons.delete_outline_rounded,
                    label: 'Remove',
                    removes: true,
                    onCommit: () => _remove(context, [t.id]),
                  ),
                ),
            ],
    );
  }
}
