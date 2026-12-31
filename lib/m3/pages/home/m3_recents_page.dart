import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../presentation/history/history_groups.dart';
import '../../../presentation/liked/liked_songs_query.dart'
    show normalizeForSearch;
import '../../../providers/music_provider.dart';
import '../../../screens/recently_played_screen.dart' show kHistoryContextId;
import '../../../utils/read_signature.dart';
import '../../../widgets/global_music_overlay.dart' show PlayerAwarePopScope;
import '../../../widgets/song_sheet_plan.dart';
import '../../components/m3_app_bar.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_dialog.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_search_field.dart';
import '../../components/m3_snack.dart';
import '../../components/m3_toolbar.dart';
import '../../components/m3_track_row.dart' show M3RowAction;
import '../../sheets/m3_sheet_parts.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_type.dart';
import '../m3_foot_fade.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import '../../player/m3_mini_host.dart';

/// History: what was played, newest first, by day. A tap plays on from there,
/// a swipe queues or removes, a hold picks songs out.
class M3RecentsPage extends StatefulWidget {
  const M3RecentsPage({super.key, this.now});

  /// Fixed clock for tests.
  final DateTime? now;

  @override
  State<M3RecentsPage> createState() => _M3RecentsPageState();
}

class _M3RecentsPageState extends State<M3RecentsPage> {
  final TextEditingController _search = TextEditingController();
  final Set<String> _selected = {};
  String _query = '';

  bool get _selecting => _selected.isNotEmpty;
  MusicProvider get _music => context.read<MusicProvider>();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _play(List<Track> list, {int index = 0}) {
    if (list.isEmpty) return;
    _music.playTrack(list[index],
        playlistTracks: List<Track>.of(list), playlistId: kHistoryContextId);
  }

  void _shuffle(List<Track> list) {
    if (list.isEmpty) return;
    final shuffled = List<Track>.of(list)..shuffle();
    // Never open on the song already playing.
    if (shuffled.length > 1 && shuffled.first.id == _music.currentTrack?.id) {
      shuffled.add(shuffled.removeAt(0));
    }
    _play(shuffled);
  }

  void _queue(List<Track> tracks) {
    if (tracks.isEmpty) return;
    for (final t in tracks) {
      _music.addToQueue(t);
    }
    showM3Snack(context,
        message: tracks.length == 1
            ? 'Added ${tracks.first.trackName} to queue'
            : 'Added ${tracks.length} songs to queue');
  }

  void _remove(Iterable<String> ids, {bool clearing = false}) {
    final music = _music;
    final removed = music.removeRecentlyPlayed(ids);
    if (removed.isEmpty) return;
    showM3Snack(
      context,
      message: clearing
          ? 'History cleared'
          : removed.length == 1
              ? 'Removed ${removed.first.track.trackName} from History'
              : 'Removed ${removed.length} songs from History',
      onUndo: () => music.restoreRecentlyPlayed(removed),
    );
  }

  /// False if it was left unnamed.
  Future<bool> _saveAsPlaylist(List<Track> tracks) async {
    if (tracks.isEmpty) return false;
    final name = await openM3Dialog<String>(context,
        builder: (_) => const _NameDialog());
    if (name == null || !mounted) return false;
    final made = await _music.createPlaylistWith(name: name, tracks: tracks);
    if (made == null || !mounted) return true;
    showM3Snack(context,
        message: 'Saved ${made.name} with ${tracks.length} songs');
    return true;
  }

  void _toggle(Track t) => setState(() =>
      _selected.contains(t.id) ? _selected.remove(t.id) : _selected.add(t.id));

  void _more(List<Track> all, List<Track> visible) {
    openM3Sheet<void>(
      context,
      label: 'History options',
      builder: (sheet, controller) {
        M3SheetRow row(IconData icon, String label, VoidCallback run,
                {bool danger = false}) =>
            M3SheetRow(
              icon: icon,
              label: label,
              danger: danger,
              onTap: () {
                Navigator.of(sheet).pop();
                run();
              },
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const M3SheetHeading('History'),
            Flexible(
              child: M3SheetScroll(
                controller: controller,
                children: [
                  M3SheetGroup(children: [
                    row(Icons.queue_music_rounded, 'Add shown songs to queue',
                        () => _queue(visible)),
                    // The name is asked over the menu.
                    M3SheetRow(
                      icon: Icons.playlist_add_rounded,
                      label: 'Save as playlist',
                      onTap: () async {
                        if (!await _saveAsPlaylist(visible)) return;
                        if (sheet.mounted &&
                            (ModalRoute.of(sheet)?.isCurrent ?? false)) {
                          Navigator.of(sheet).pop();
                        }
                      },
                    ),
                    row(Icons.checklist_rounded, 'Select songs', () {
                      if (visible.isNotEmpty) _toggle(visible.first);
                    }),
                  ]),
                  M3SheetGroup(children: [
                    row(
                        Icons.delete_sweep_rounded,
                        'Clear history',
                        () => _remove(all.map((t) => t.id), clearing: true),
                        danger: true),
                  ]),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) =>
      M3ClearOfMini(child: Builder(builder: _body));

  Widget _body(BuildContext context) {
    context.select<MusicProvider, ReadSignature>((p) => ReadSignature([
          List.of(p.recentlyPlayed),
          {
            for (final t in p.recentlyPlayed)
              if (t.source != 'local' && p.isTrackDownloadedSync(t.id)) t.id
          },
          p.currentTrack?.id,
          p.isPlaying,
          p.currentPlaylistId,
        ]));
    final music = _music;
    final all = music.recentlyPlayed;
    final ids = {for (final t in all) t.id};
    _selected.removeWhere((id) => !ids.contains(id));

    final words = normalizeForSearch(_query)
        .split(' ')
        .where((w) => w.isNotEmpty)
        .toList();
    final visible = words.isEmpty
        ? all
        : all.where((t) {
            final hay = normalizeForSearch(
                '${t.trackName} ${t.artistName} ${t.albumName}');
            return words.every(hay.contains);
          }).toList();
    final active = music.currentPlaylistId == kHistoryContextId &&
        ids.contains(music.currentTrack?.id);
    final playing = music.isPlaying;
    final everyShown = visible.isNotEmpty &&
        visible.every((t) => _selected.contains(t.id));
    List<Track> picked() =>
        all.where((t) => _selected.contains(t.id)).toList();

    final slivers = <Widget>[
      M3AppBar(
        title: _selecting ? '${_selected.length} selected' : 'History',
        subtitle: all.length == 1 ? '1 song' : '${all.length} songs',
        leading: _selecting
            ? M3IconButton(
                icon: Icons.close_rounded,
                semanticLabel: 'Stop selecting',
                onPressed: () => setState(_selected.clear),
              )
            : null,
        actions: [
          if (_selecting)
            M3IconButton(
              icon: everyShown
                  ? Icons.deselect_rounded
                  : Icons.select_all_rounded,
              semanticLabel: everyShown ? 'Select none' : 'Select all',
              onPressed: () => setState(() => everyShown
                  ? _selected.clear()
                  : _selected.addAll(visible.map((t) => t.id))),
            )
          else if (all.isNotEmpty)
            M3IconButton(
              icon: Icons.more_vert_rounded,
              semanticLabel: 'More',
              onPressed: () => _more(all, visible),
            ),
        ],
      ),
    ];

    if (all.isEmpty) {
      slivers.add(SliverFillRemaining(
        hasScrollBody: false,
        child: M3Empty(
          icon: Icons.history_rounded,
          title: 'Nothing played yet',
          message: 'Songs you listen to show up here, newest first.',
          actionLabel: 'Find music',
          onAction: () {
            music.requestTab(1);
            Navigator.of(context).popUntil((r) => r.isFirst);
          },
        ),
      ));
    } else {
      slivers.addAll([
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(kM3PageSide, 8, kM3PageSide, 12),
          sliver: SliverToBoxAdapter(
            child: Row(
              children: [
                Expanded(
                  child: M3Button(
                    label: active ? (playing ? 'Pause' : 'Resume') : 'Play',
                    icon: active && playing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: M3ButtonSize.medium,
                    onPressed: visible.isEmpty
                        ? null
                        : () {
                            if (!active) return _play(visible);
                            playing
                                ? music.pauseTrack()
                                : music.resumeTrack();
                          },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: M3Button(
                    label: 'Shuffle',
                    icon: Icons.shuffle_rounded,
                    variant: M3ButtonVariant.tonal,
                    size: M3ButtonSize.medium,
                    onPressed:
                        visible.isEmpty ? null : () => _shuffle(visible),
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
          sliver: SliverToBoxAdapter(
            child: M3SearchField(
              controller: _search,
              hint: 'Find in history',
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
        ),
        if (words.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(kM3PageSide, 8, kM3PageSide, 0),
            sliver: SliverToBoxAdapter(
              child: Text(
                '${visible.length} of ${all.length} songs',
                style: M3Type.of(context).baseline.bodyMedium!.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          ),
        if (visible.isEmpty)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 320,
              child: M3Empty(
                icon: Icons.search_off_rounded,
                title: 'No songs match',
                actionLabel: 'Clear search',
                onAction: () => setState(() {
                  _search.clear();
                  _query = '';
                }),
              ),
            ),
          ),
      ]);

      var offset = 0;
      final seen = <String>[];
      final groups = groupHistory(visible, music.listeningStats.lastPlayedAt(),
          widget.now ?? DateTime.now());
      for (final group in groups) {
        final from = offset;
        offset += group.tracks.length;
        seen.add(group.label);
        slivers
          ..add(SliverToBoxAdapter(child: M3SectionHeading(group.label)))
          ..add(M3SongRows(
            // Stays the same when songs above are removed.
            key: ValueKey('history_${group.label}_'
                '${seen.where((l) => l == group.label).length}'),
            tracks: group.tracks,
            origin: SongSheetOrigin.history,
            onPlay: (i) => _play(visible, index: from + i),
            subtitle: (t, _) =>
                t.source != 'local' && music.isTrackDownloadedSync(t.id)
                    ? '${t.artistName} · Downloaded'
                    : t.artistName,
            selected: _selecting ? _selected : null,
            onSelect: _toggle,
            endAction: (t, _) => M3RowAction(
              icon: Icons.delete_outline_rounded,
              label: 'Remove',
              removes: true,
              onCommit: () => _remove([t.id]),
            ),
          ));
      }
    }

    slivers.add(const M3PageEnd());
    if (_selecting) {
      slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 88)));
    }

    M3ToolbarAction action(
            IconData icon, String label, void Function(List<Track>) run) =>
        M3ToolbarAction(
          icon: icon,
          label: label,
          onTap: () {
            final list = picked();
            setState(_selected.clear);
            run(list);
          },
        );

    return PlayerAwarePopScope(
      child: PopScope(
        canPop: !_selecting,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _selecting) setState(_selected.clear);
        },
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          resizeToAvoidBottomInset: false,
          body: M3FootFade(child: Stack(
            children: [
              CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: slivers,
              ),
              PositionedDirectional(
                start: 0,
                end: 0,
                bottom: 0,
                child: M3Toolbar.floating(
                  visible: _selecting,
                  actions: [
                    action(Icons.play_arrow_rounded, 'Play', _play),
                    action(Icons.queue_music_rounded, 'Queue', _queue),
                    action(Icons.playlist_add_rounded, 'Playlist',
                        (l) => showM3AddToPlaylistSheet(context, l)),
                    action(Icons.delete_outline_rounded, 'Remove',
                        (l) => _remove(l.map((t) => t.id))),
                  ],
                ),
              ),
            ],
          )),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => M3Dialog(
        title: 'Save as playlist',
        content: TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(labelText: 'Name'),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _save(),
        ),
        actions: [
          M3Button(
            label: 'Cancel',
            variant: M3ButtonVariant.text,
            onPressed: () => Navigator.of(context).pop(),
          ),
          M3Button(
              label: 'Save',
              onPressed: _name.text.trim().isEmpty ? null : _save),
        ],
      );
}
