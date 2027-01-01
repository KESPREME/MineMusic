import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/navigation/sheet_stack.dart';
import '../../../models/track.dart';
import '../../../presentation/liked/liked_songs_query.dart';
import '../../../presentation/liked/liked_view.dart';
import '../../../providers/music_provider.dart';
import '../../../widgets/global_music_overlay.dart' show PlayerAwarePopScope;
import '../../../widgets/song_sheet_plan.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_chip.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_snack.dart';
import '../../components/m3_track_row.dart';
import '../../shapes/m3_shapes.dart';
import '../../sheets/m3_song_sheets.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import 'm3_detail_frame.dart';
import 'm3_detail_parts.dart';
import 'm3_playlist_sheets.dart';
import 'm3_selection.dart';
import '../../../services/downloads/download_manager.dart';
import '../../../services/backup/restore_signal.dart';

/// What playing from here is called, and where the sort is kept. The other
/// theme uses the same two.
const String _likedContext = 'liked_songs';
const String _sortPref = 'liked_sort_v1';

class M3LikedSongsPage extends StatefulWidget {
  const M3LikedSongsPage({super.key});

  @override
  State<M3LikedSongsPage> createState() => _M3LikedSongsPageState();
}

class _M3LikedSongsPageState extends State<M3LikedSongsPage> {
  final Set<String> _selected = {};
  final _search = TextEditingController();
  LikedQuery _query = const LikedQuery();
  bool _searching = false;
  bool _filters = false;
  final _view = LikedView();

  MusicProvider get _music => context.read<MusicProvider>();

  /// Also after a restore from a backup.
  void _readStored() {
    SharedPreferences.getInstance().then((p) {
      final sort = LikedSort.fromName(p.getString(_sortPref));
      if (mounted && sort != _query.sort) {
        setState(() => _query = _query.copyWith(sort: sort));
      }
    }).catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    _readStored();
    restoredData.addListener(_readStored);
  }

  @override
  void dispose() {
    restoredData.removeListener(_readStored);
    _search.dispose();
    super.dispose();
  }

  // ── Playing ──────────────────────────────────────────────────────────────

  void _play(List<Track> list, [int index = 0]) {
    if (list.isEmpty) return;
    _music.playTrack(list[index],
        playlistTracks: List<Track>.of(list), playlistId: _likedContext);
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
    final removed = music.unlikeSongs(ids);
    if (removed.isEmpty) return;
    showM3Snack(
      context,
      message: removed.length == 1
          ? 'Removed ${removed.first.track.trackName} from liked songs'
          : 'Removed ${m3Songs(removed.length)} from liked songs',
      onUndo: () => music.restoreLikedSongs(removed),
    );
  }

  Future<bool> _save(BuildContext context, List<Track> tracks) async {
    if (tracks.isEmpty) return false;
    final made =
        await showM3PlaylistEditSheet(context, initialTracks: tracks);
    if (made != null && context.mounted) {
      showM3Snack(context,
          message: 'Saved ${made.name} with ${m3Songs(tracks.length)}');
    }
    return made != null;
  }

  Future<void> _sortSheet(BuildContext context) {
    return m3ShowChoices(context, title: 'Sort by', choices: [
      for (final s in LikedSort.values)
        M3Choice(
            switch (s) {
              LikedSort.recentlyAdded => Icons.schedule_rounded,
              LikedSort.title => Icons.sort_by_alpha_rounded,
              LikedSort.artist => Icons.person_rounded,
              LikedSort.album => Icons.album_rounded,
              LikedSort.mostPlayed => Icons.trending_up_rounded,
            },
            s.label, () {
          setState(() => _query = _query.copyWith(sort: s));
          SharedPreferences.getInstance()
              .then((p) => p.setString(_sortPref, s.name))
              .catchError((_) => false);
        }, active: s == _query.sort),
    ]);
  }

  void _more(BuildContext context, List<Track> all, List<Track> visible) {
    final narrowed = _query.isNarrowed;
    m3ShowChoices(context, title: 'Liked songs', choices: [
      M3Choice(Icons.download_rounded, 'Download all',
          () => m3Download(context, all)),
      M3Choice(
          Icons.queue_music_rounded,
          narrowed ? 'Add shown songs to queue' : 'Add all to queue',
          () => m3Queue(context, visible)),
      M3Choice.over(
          Icons.playlist_add_rounded,
          narrowed ? 'Save shown songs as playlist' : 'Save as playlist',
          () async => await _save(context, visible) ? sheetDone : null),
      if (visible.isNotEmpty)
        M3Choice(Icons.checklist_rounded, 'Select songs',
            () => setState(() => _selected.add(visible.first.id))),
      M3Choice.over(Icons.sort_rounded, 'Sort by', () async {
        await _sortSheet(context);
        return null;
      }, value: () => _query.sort.label),
    ]);
  }

  void _closeSearch() => setState(() {
        _searching = false;
        _search.clear();
        _query = _query.copyWith(search: '');
      });

  void _clearNarrowing() {
    _search.clear();
    setState(() => _query = _query.copyWith(search: '', clearFilter: true));
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) => PlayerAwarePopScope(
        child: PopScope(
          canPop: _selected.isEmpty && !_searching,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_selected.isNotEmpty) {
              setState(_selected.clear);
            } else if (_searching) {
              _closeSearch();
            }
          },
          child: Builder(builder: _body),
        ),
      );

  Widget _body(BuildContext context) {
    final liked =
        context.select<MusicProvider, List<Track>>((p) => p.likedSongs);
    // A download finished or removed: filters and marks follow.
    context.select<MusicProvider, int>((_) => DownloadManager.libraryRevision);
    final music = context.read<MusicProvider>();
    bool downloaded(String id) => music.isTrackDownloadedSync(id);
    final likedIds = _view.idList(liked);
    if (_selected.isNotEmpty) {
      final ids = _view.ids(liked);
      _selected.removeWhere((id) => !ids.contains(id));
    }
    final visible = _view.visible(liked, _query,
        stats: () => music.listeningStats, isDownloaded: downloaded);
    final chips = _view.chips(liked, downloaded);
    final now = m3PlayingHere(context, likedIds, _likedContext);
    final picking = _selected.isNotEmpty;
    final none = visible.isEmpty;
    final duration = _view.duration(liked);
    void play() {
      if (now.here) {
        now.playing ? music.pauseTrack() : music.resumeTrack();
      } else {
        _play(visible);
      }
    }

    void done(void Function(List<Track>) act) {
      final list = [
        for (final t in visible)
          if (_selected.contains(t.id)) t
      ];
      setState(_selected.clear);
      act(list);
    }

    final all = !none && visible.every((t) => _selected.contains(t.id));
    final scheme = Theme.of(context).colorScheme;

    return M3DetailFrame(
      title: 'Liked songs',
      cover: ColoredBox(
        color: scheme.primaryContainer,
        child: FractionallySizedBox(
          widthFactor: .62,
          heightFactor: .62,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: scheme.primary,
              shape: M3ShapeBorder(M3Shapes.cookie9Sided),
            ),
            child: FractionallySizedBox(
              widthFactor: .5,
              heightFactor: .5,
              child: FittedBox(
                child:
                    Icon(Icons.favorite_rounded, color: scheme.onPrimary),
              ),
            ),
          ),
        ),
      ),
      facts: liked.isEmpty
          ? 'No songs'
          : [m3Songs(liked.length), if (duration != null) duration]
              .join(' · '),
      playing: now.playing,
      onPlay: none ? null : play,
      buttons: liked.isEmpty
          ? const []
          : m3HeaderButtons(
              here: now.here,
              playing: now.playing,
              onPlay: none ? null : play,
              onShuffle: none ? null : () => _shuffle(visible),
              rest: [
                M3DownloadButton(liked),
                M3IconButton(
                  icon: Icons.more_vert_rounded,
                  semanticLabel: 'More',
                  onPressed: () => _more(context, liked, visible),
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
      slivers: liked.isEmpty
          ? [
              M3EmptySliver(M3Empty(
                // The cover above is the heart already.
                icon: null,
                title: 'Songs you like live here',
                message: 'Tap the heart on any song to save it.',
                actionLabel: 'Find music',
                onAction: () {
                  _music.requestTab(1);
                  Navigator.of(context).popUntil((r) => r.isFirst);
                },
              ))
            ]
          : [
              SliverToBoxAdapter(
                child: M3ListTools(
                  title: 'Songs',
                  subtitle: _query.isNarrowed
                      ? '${visible.length} of ${m3Songs(liked.length)}'
                      : _query.sort.label,
                  searching: _searching,
                  controller: _search,
                  hint: 'Find in liked songs',
                  onSearch: () => setState(() => _searching = true),
                  onClose: _closeSearch,
                  onChanged: (v) => setState(
                      () => _query = _query.copyWith(search: v)),
                  onSort: () => _sortSheet(context),
                  extra: [
                    if (chips.isNotEmpty)
                      M3IconButton(
                        icon: _query.filter != null
                            ? Icons.filter_alt_off_rounded
                            : Icons.filter_list_rounded,
                        semanticLabel: _query.filter != null
                            ? 'Clear filter'
                            : _filters
                                ? 'Hide filters'
                                : 'Show filters',
                        onPressed: () => setState(() {
                          if (_query.filter != null) {
                            _query = _query.copyWith(clearFilter: true);
                            _filters = false;
                          } else {
                            _filters = !_filters;
                          }
                        }),
                      ),
                  ],
                ),
              ),
              if ((_filters || _query.filter != null) && chips.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        kM3PageSide, 0, kM3PageSide, 8),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final chip in chips)
                          M3Chip(
                            label: chip.label,
                            icon: chip.kind == LikedFilterKind.downloaded
                                ? Icons.download_done_rounded
                                : null,
                            selected: _query.filter == chip,
                            onSelected: (on) => setState(() => _query = on
                                ? _query.copyWith(filter: chip)
                                : _query.copyWith(clearFilter: true)),
                          ),
                      ],
                    ),
                  ),
                ),
              if (none)
                M3EmptySliver(M3Empty(
                  icon: Icons.search_off_rounded,
                  title: 'No songs match',
                  actionLabel: 'Show all songs',
                  onAction: _clearNarrowing,
                ))
              else
                M3SongRows(
                  tracks: visible,
                  origin: SongSheetOrigin.liked,
                  onPlay: (i) => _play(visible, i),
                  selected: picking ? _selected : null,
                  onSelect: (t) => setState(() => _selected.contains(t.id)
                      ? _selected.remove(t.id)
                      : _selected.add(t.id)),
                  endAction: (t, _) => M3RowAction(
                    icon: Icons.heart_broken_rounded,
                    label: 'Remove',
                    removes: true,
                    onCommit: () => _remove(context, [t.id]),
                  ),
                ),
            ],
    );
  }
}
