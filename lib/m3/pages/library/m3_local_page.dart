import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../presentation/detail/detail_page_loader.dart'
    show RouteEntrance;
import '../../../presentation/liked/liked_songs_query.dart'
    show formatCollectionDuration;
import '../../../presentation/local/local_library.dart';
import '../../../providers/music_provider.dart';
import '../../../services/local_music_service.dart' show SortCriteria;
import '../../../utils/last_result.dart';
import '../../../widgets/local_artwork.dart';
import '../../../widgets/song_sheet_plan.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_chip.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_search_field.dart';
import '../../components/m3_toolbar.dart';
import '../../components/m3_track_row.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_corners.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import '../../player/m3_mini_host.dart';
import 'm3_library_parts.dart';

IconData _sortIcon(SortCriteria c) => switch (c) {
      SortCriteria.nameAsc ||
      SortCriteria.nameDesc =>
        Icons.sort_by_alpha_rounded,
      SortCriteria.artistAsc ||
      SortCriteria.artistDesc =>
        Icons.person_rounded,
      SortCriteria.albumAsc ||
      SortCriteria.albumDesc =>
        Icons.album_rounded,
      SortCriteria.durationAsc ||
      SortCriteria.durationDesc =>
        Icons.timer_outlined,
      SortCriteria.folderAsc ||
      SortCriteria.folderDesc =>
        Icons.folder_rounded,
      SortCriteria.dateAddedAsc ||
      SortCriteria.dateAddedDesc =>
        Icons.schedule_rounded,
    };

/// The music stored on this phone: songs, albums, artists and folders. A group
/// opens in place, and back closes it first.
class M3LocalPage extends StatefulWidget {
  const M3LocalPage({super.key});

  @override
  State<M3LocalPage> createState() => _M3LocalPageState();
}

class _M3LocalPageState extends State<M3LocalPage> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _selected = <String>{};
  LocalView _view = LocalView.songs;
  String? _openKey;
  String _query = '';

  final _entrance = RouteEntrance();
  final _matching = LastResult<List<Track>>();
  final _groups = LastResult<List<LocalGroup>>();
  final _duration = LastResult<String?>();

  @override
  void initState() {
    super.initState();
    // A first scan (and the permission question) waits for the page to arrive.
    _entrance.done.then((_) {
      if (!mounted) return;
      final music = context.read<MusicProvider>();
      if (music.localTracks.isEmpty && !music.isLoadingLocal) {
        music.loadLocalMusicFiles();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _entrance.attach(context);
  }

  @override
  void dispose() {
    _entrance.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _rescan() =>
      context.read<MusicProvider>().loadLocalMusicFiles(forceRescan: true);

  Future<void> _addFolder() =>
      context.read<MusicProvider>().addLocalMusicFolder();

  void _play(List<Track> list, [int index = 0]) {
    if (list.isEmpty) return;
    context
        .read<MusicProvider>()
        .playOfflineTrack(list[index], contextList: List.of(list));
  }

  void _shuffle(List<Track> list) {
    final s = List.of(list)..shuffle();
    // Never open a shuffle on the song that is playing.
    if (s.length > 1 &&
        s.first.id == context.read<MusicProvider>().currentTrack?.id) {
      s.add(s.removeAt(0));
    }
    _play(s);
  }

  void _queue(List<Track> tracks) {
    if (tracks.isEmpty) return;
    final music = context.read<MusicProvider>();
    for (final t in tracks) {
      music.addToQueue(t);
    }
    m3Teller(context)('Added ${m3Count(tracks.length)} to the queue');
  }

  void _clearSearch() {
    _search.clear();
    setState(() => _query = '');
  }

  Future<void> _pickSort(SortCriteria current) async {
    final music = context.read<MusicProvider>();
    final picked = await showM3Choice<SortCriteria>(context,
        title: 'Sort songs by',
        values: SortCriteria.values,
        selected: current,
        label: sortLabel,
        icon: _sortIcon);
    if (picked != null) music.sortLocalTracks(picked);
  }

  void _more(List<Track> visible) {
    openM3Sheet<void>(
      context,
      label: 'On this phone',
      builder: (sheet, scroll) {
        void run(VoidCallback action) {
          Navigator.of(sheet).pop();
          action();
        }

        return ListView(
          controller: scroll,
          shrinkWrap: true,
          padding:
              EdgeInsets.only(bottom: MediaQuery.paddingOf(sheet).bottom),
          children: [
            const M3SheetHeading('On this phone'),
            M3SheetGroup(children: [
              M3SheetRow(
                icon: Icons.refresh_rounded,
                label: 'Rescan this phone',
                onTap: () => run(_rescan),
              ),
              M3SheetRow(
                icon: Icons.create_new_folder_outlined,
                label: 'Add a folder',
                onTap: () => run(_addFolder),
              ),
              if (visible.isNotEmpty) ...[
                M3SheetRow(
                  icon: Icons.queue_music_rounded,
                  label: 'Add shown songs to queue',
                  onTap: () => run(() => _queue(visible)),
                ),
                M3SheetRow(
                  icon: Icons.checklist_rounded,
                  label: 'Select songs',
                  onTap: () => run(() =>
                      setState(() => _selected.add(visible.first.id))),
                ),
              ],
            ]),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) =>
      M3ClearOfMini(child: Builder(builder: _body));

  Widget _body(BuildContext context) {
    final all =
        context.select<MusicProvider, List<Object>>(
            (p) => [for (final t in p.localTracks) t]).cast<Track>();
    final (loading, denied, loadedOnce, sort) = context.select<MusicProvider,
            (bool, bool, bool, SortCriteria)>(
        (p) => (
              p.isLoadingLocal,
              p.localPermissionDenied,
              p.localLoadedOnce,
              p.localTracksSortCriteria,
            ));
    _selected.removeWhere((id) => !all.any((t) => t.id == id));

    final matching =
        _matching.of(all, [_query], () => searchLocal(all, _query));
    final groups = _view == LocalView.songs
        ? const <LocalGroup>[]
        : _groups.of(matching, [_view], () => groupLocal(matching, _view));
    // Read again from what is there now, so a rescan updates an open group.
    final open = groups.where((g) => g.key == _openKey).firstOrNull;
    final songs =
        _view == LocalView.songs ? matching : open?.tracks ?? const <Track>[];
    final showingSongs = _view == LocalView.songs || open != null;
    final selecting = _selected.isNotEmpty;
    final hasMusic = all.isNotEmpty;
    // Also the moment before a first scan, which waits for the page to arrive.
    final looking = loading || (!loadedOnce && !hasMusic);
    final playable = showingSongs ? songs : matching;
    List<Track> picked() =>
        [for (final t in songs) if (_selected.contains(t.id)) t];
    void act(void Function(List<Track>) action) {
      final list = picked();
      setState(_selected.clear);
      action(list);
    }

    void closeGroup() => setState(() => _openKey = null);

    final counted = open?.tracks ?? all;
    final length = _duration.of(
        counted, const [], () => formatCollectionDuration(counted));
    final subtitle = open != null
        ? [
            if (_view == LocalView.albums && open.subtitle.isNotEmpty)
              open.subtitle,
            m3Count(open.tracks.length),
            if (length != null) length,
          ].join(' · ')
        : looking && !hasMusic
            ? 'Looking for music on this phone'
            : [
                m3Count(all.length),
                if (length != null) length,
              ].join(' · ');

    final List<Widget> body;
    if (!hasMusic) {
      body = [
        SliverFillRemaining(
          hasScrollBody: false,
          child: looking
              ? const M3LoadingGate(
                  loading: true, child: SizedBox.expand())
              : denied
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: M3Empty(
                            icon: Icons.lock_outline_rounded,
                            title: 'Allow access to your music',
                            message:
                                'MineMusic needs permission to read the songs on this phone. Android may also ask for photos, for the cover art. Nothing leaves it.',
                            actionLabel: 'Allow access',
                            onAction: () => context
                                .read<MusicProvider>()
                                .requestLocalMusicAccess(),
                          ),
                        ),
                        const M3Button(
                          label: 'Open settings',
                          variant: M3ButtonVariant.text,
                          onPressed: openAppSettings,
                        ),
                      ],
                    )
                  : loadedOnce
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: M3Empty(
                                icon: Icons.folder_open_rounded,
                                title: 'No music on this phone',
                                message:
                                    'Songs you copy to this phone show up here. Add a folder if yours live somewhere else.',
                                actionLabel: 'Rescan',
                                onAction: _rescan,
                              ),
                            ),
                            M3Button(
                              label: 'Add a folder',
                              variant: M3ButtonVariant.text,
                              onPressed: _addFolder,
                            ),
                          ],
                        )
                      : const SizedBox.shrink(),
        ),
      ];
    } else if (showingSongs && songs.isEmpty ||
        !showingSongs && groups.isEmpty) {
      body = [
        SliverToBoxAdapter(
          child: M3Empty(
            icon: Icons.search_off_rounded,
            title: 'No songs match',
            actionLabel: 'Clear',
            onAction: _clearSearch,
          ),
        ),
      ];
    } else if (showingSongs) {
      body = [
        M3SongRows(
          tracks: songs,
          origin: SongSheetOrigin.device,
          onPlay: (i) => _play(songs, i),
          leading: (context, t, i) => LocalArtwork(track: t, size: 48),
          subtitle: (t, i) => [
            t.artistName,
            if (_view == LocalView.songs) t.albumName,
            if (t.durationText.isNotEmpty) t.durationText,
          ].where((s) => !isUnknownTag(s)).join(' · '),
          selected: selecting ? _selected : null,
          onSelect: (t) => setState(() => _selected.contains(t.id)
              ? _selected.remove(t.id)
              : _selected.add(t.id)),
        ),
      ];
    } else {
      body = [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
          sliver: M3RowGroup.sliver(
            itemCount: groups.length,
            itemBuilder: (context, i) => _Group(
              group: groups[i],
              view: _view,
              onTap: () {
                setState(() => _openKey = groups[i].key);
                if (_scroll.hasClients) _scroll.jumpTo(0);
              },
            ),
          ),
        ),
      ];
    }

    return PopScope(
      canPop: !selecting && open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (selecting) {
          setState(_selected.clear);
        } else {
          closeGroup();
        }
      },
      child: Stack(
        children: [
          M3Page(
            controller: _scroll,
            onRefresh: _rescan,
            title: selecting
                ? '${_selected.length} selected'
                : open?.label ?? 'On this phone',
            subtitle: subtitle,
            leading: selecting
                ? M3IconButton(
                    icon: Icons.close_rounded,
                    semanticLabel: 'Stop selecting',
                    onPressed: () => setState(_selected.clear),
                  )
                : open != null
                    ? M3IconButton(
                        icon: Icons.arrow_back_rounded,
                        semanticLabel: 'Back to ${_view.label}',
                        onPressed: closeGroup,
                      )
                    : null,
            actions: [
              if (selecting)
                M3IconButton(
                  icon: Icons.select_all_rounded,
                  semanticLabel: 'Select all',
                  onPressed: () => setState(() {
                    if (songs.every((t) => _selected.contains(t.id))) {
                      _selected.clear();
                    } else {
                      _selected.addAll(songs.map((t) => t.id));
                    }
                  }),
                )
              else
                M3IconButton(
                  icon: Icons.more_vert_rounded,
                  semanticLabel: 'More',
                  onPressed: () => _more(playable),
                ),
            ],
            slivers: [
              if (hasMusic) ...[
                SliverToBoxAdapter(
                  child: M3PlayRow(
                    onPlay:
                        playable.isEmpty ? null : () => _play(playable),
                    onShuffle: playable.isEmpty
                        ? null
                        : () => _shuffle(playable),
                  ),
                ),
                if (open == null) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: M3SearchField(
                        controller: _search,
                        hint: 'Find on this phone',
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 8),
                      child: Row(
                        children: [
                          for (final v in LocalView.values)
                            Padding(
                              padding:
                                  const EdgeInsetsDirectional.only(end: 8),
                              child: M3Chip(
                                label: v.label,
                                selected: _view == v,
                                onSelected: (_) => setState(() {
                                  _view = v;
                                  _openKey = null;
                                }),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (_view == LocalView.songs)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 4),
                        child: M3SortButton(
                            label: sortLabel(sort),
                            onTap: () => _pickSort(sort)),
                      ),
                    ),
                  if (_query.trim().isNotEmpty)
                    SliverToBoxAdapter(
                      child: M3SectionHeading(
                          '${matching.length} of ${all.length} songs'),
                    ),
                ],
              ],
              ...body,
              if (selecting)
                const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
          M3SelectionBar(
            visible: selecting,
            actions: [
              M3ToolbarAction(
                  icon: Icons.play_arrow_rounded,
                  label: 'Play',
                  onTap: () => act(_play)),
              M3ToolbarAction(
                  icon: Icons.queue_music_rounded,
                  label: 'Add to queue',
                  onTap: () => act(_queue)),
              M3ToolbarAction(
                  icon: Icons.playlist_add_rounded,
                  label: 'Add to a playlist',
                  onTap: () => act(
                      (l) => showM3AddToPlaylistSheet(context, l))),
            ],
          ),
        ],
      ),
    );
  }
}

/// An album, artist or folder.
class _Group extends StatelessWidget {
  const _Group(
      {required this.group, required this.view, required this.onTap});

  final LocalGroup group;
  final LocalView view;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final count = m3Count(group.tracks.length);
    final scheme = Theme.of(context).colorScheme;
    final art = view == LocalView.folders
        ? ColoredBox(
            color: scheme.secondaryContainer,
            child: Icon(Icons.folder_rounded,
                color: scheme.onSecondaryContainer),
          )
        : LocalArtwork(track: group.tracks.first, size: 48);
    return M3TrackRow(
      title: group.label,
      subtitle: view == LocalView.albums
          ? '${group.subtitle} · $count'
          : count,
      cover: view == LocalView.artists
          ? ClipOval(child: art)
          : ClipRRect(
              borderRadius: BorderRadius.circular(M3Corners.small),
              child: art),
      onTap: onTap,
      trailing: const Icon(Icons.chevron_right_rounded),
    );
  }
}
