import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../presentation/liked/liked_songs_query.dart'
    show normalizeForSearch;
import '../../../providers/music_provider.dart';
import '../../../utils/last_result.dart';
import '../../../utils/update_format.dart' show formatBytes;
import '../../../widgets/follow_value.dart';
import '../../../widgets/song_sheet_plan.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_search_field.dart';
import '../../components/m3_toolbar.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../sheets/m3_song_sheets.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';
import '../m3_song_rows.dart';
import '../../player/m3_mini_host.dart';
import 'm3_library_parts.dart';

enum M3DownloadSort {
  recent('Recently downloaded', Icons.schedule_rounded),
  title('Title', Icons.sort_by_alpha_rounded),
  artist('Artist', Icons.person_rounded);

  const M3DownloadSort(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// [tracks] as stored, ordered by [sort]; ties keep their order.
List<Track> m3SortDownloads(List<Track> tracks, M3DownloadSort sort) {
  if (sort == M3DownloadSort.recent) return tracks;
  // Each name is folded once, not once per comparison.
  final rows = [
    for (var i = 0; i < tracks.length; i++)
      (
        normalizeForSearch(sort == M3DownloadSort.title
            ? tracks[i].trackName
            : tracks[i].artistName),
        i,
      ),
  ]..sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });
  return [for (final r in rows) tracks[r.$2]];
}

/// What is on this phone to play with no connection, and what is on its way.
class M3DownloadsPage extends StatefulWidget {
  const M3DownloadsPage({super.key});

  @override
  State<M3DownloadsPage> createState() => _M3DownloadsPageState();
}

class _M3DownloadsPageState extends State<M3DownloadsPage> {
  final _search = TextEditingController();
  final _selected = <String>{};
  List<Track> _tracks = const [];
  bool _loaded = false;
  bool _failed = false;
  int _bytes = 0;
  String _query = '';
  M3DownloadSort _sort = M3DownloadSort.recent;
  String? _seen;
  final _visible = LastResult<List<Track>>();

  /// File sizes already read, by path, stamped with when it was downloaded.
  static final Map<String, (Object?, int)> _sizes = {};
  int _sizing = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final music = context.read<MusicProvider>();
    try {
      final list = await music.getDownloadedTracks();
      if (!mounted) return;
      setState(() {
        _tracks = list;
        _loaded = true;
        _failed = false;
        _selected.removeWhere((id) => !list.any((t) => t.id == id));
      });
      unawaited(_size(music, list));
    } catch (_) {
      if (mounted) {
        setState(() {
          _loaded = true;
          _failed = true;
        });
      }
    }
  }

  /// The space [list] takes. Only files not measured before are read.
  Future<void> _size(MusicProvider music, List<Track> list) async {
    final run = ++_sizing;
    var total = 0;
    final unread = <(String, Object?)>[];
    for (final t in list) {
      final meta = music.downloads.metadata[t.id];
      final path = meta?['filePath'];
      if (path is! String) continue;
      final known = _sizes[path];
      if (known != null && known.$1 == meta!['downloadDate']) {
        total += known.$2;
      } else {
        unread.add((path, meta!['downloadDate']));
      }
    }
    final read = await Future.wait([
      for (final (path, date) in unread)
        File(path).length().then((n) {
          _sizes[path] = (date, n);
          return n;
        })
            // Gone: the next read drops it.
            .catchError((_) => 0, test: (e) => e is FileSystemException),
    ]);
    if (!mounted || run != _sizing) return;
    for (final n in read) {
      total += n;
    }
    if (total != _bytes) setState(() => _bytes = total);
  }

  void _play(List<Track> list, [int index = 0]) {
    if (list.isEmpty) return;
    context
        .read<MusicProvider>()
        .playOfflineTrack(list[index], contextList: List.of(list));
  }

  void _queue(List<Track> tracks) {
    if (tracks.isEmpty) return;
    final music = context.read<MusicProvider>();
    for (final t in tracks) {
      music.addToQueue(t);
    }
    m3Teller(context)('Added ${m3Count(tracks.length)} to the queue');
  }

  /// [asked] runs once the answer is yes, before anything goes.
  Future<void> _remove(List<Track> tracks,
      {bool all = false, VoidCallback? asked}) async {
    if (tracks.isEmpty) return;
    final n = tracks.length;
    final ok = await m3Confirm(
      context,
      title: all
          ? 'Remove all downloads?'
          : n == 1
              ? 'Remove this download?'
              : 'Remove $n downloads?',
      message: n == 1
          ? '${tracks.first.trackName} will no longer play offline. You can download it again any time.'
          : 'These $n songs will no longer play offline. You can download them again any time.',
      action: 'Remove',
    );
    if (!ok || !mounted) return;
    asked?.call();
    final music = context.read<MusicProvider>();
    for (final t in tracks) {
      await music.deleteDownloadedTrack(t.id);
    }
    await _reload();
    if (!mounted) return;
    setState(_selected.clear);
    m3Teller(context)(n == 1 ? 'Download removed' : '$n downloads removed');
  }

  Future<void> _pickSort() async {
    final picked = await showM3Choice<M3DownloadSort>(context,
        title: 'Sort by',
        values: M3DownloadSort.values,
        selected: _sort,
        label: (s) => s.label,
        icon: (s) => s.icon);
    if (picked != null && mounted) setState(() => _sort = picked);
  }

  void _more(List<Track> visible) {
    openM3Sheet<void>(
      context,
      label: 'Downloads',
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
            const M3SheetHeading('Downloads'),
            M3SheetGroup(children: [
              M3SheetRow(
                icon: Icons.queue_music_rounded,
                label: 'Add shown songs to queue',
                onTap: () => run(() => _queue(visible)),
              ),
              M3SheetRow(
                icon: Icons.checklist_rounded,
                label: 'Select songs',
                onTap: () => run(() {
                  if (visible.isNotEmpty) {
                    setState(() => _selected.add(visible.first.id));
                  }
                }),
              ),
              M3SheetRow(
                icon: Icons.delete_sweep_rounded,
                label: 'Remove all downloads',
                danger: true,
                // Asked over the menu.
                onTap: () => _remove(_tracks, all: true, asked: () {
                  if (sheet.mounted &&
                      (ModalRoute.of(sheet)?.isCurrent ?? false)) {
                    Navigator.of(sheet).pop();
                  }
                }),
              ),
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
    // What changes the files or the queue, and nothing that only ticks.
    final seen = context.select<MusicProvider, String>((p) => [
          p.currentlyDownloadingTracks.map((t) => t.id).join(','),
          p.downloadQueue.map((t) => t.id).join(','),
          _tracks.where((t) => p.isTrackDownloadedSync(t.id)).length,
          p.downloads.isPausedForSpace,
        ].join('|'));
    if (_seen != seen) {
      final changed = _seen != null;
      _seen = seen;
      if (changed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _reload();
        });
      }
    }
    final music = context.read<MusicProvider>();
    final running = music.currentlyDownloadingTracks;
    final waiting = [
      for (final t in music.downloadQueue)
        if (!running.any((r) => r.id == t.id)) t,
    ];
    final busy = running.isNotEmpty || waiting.isNotEmpty;

    final visible = _visible.of(_tracks, [_sort, _query], () {
      final words = normalizeForSearch(_query)
          .split(' ')
          .where((w) => w.isNotEmpty)
          .toList();
      final matching = words.isEmpty
          ? _tracks
          : [
              for (final t in _tracks)
                if (words.every(normalizeForSearch(
                        '${t.trackName} ${t.artistName} ${t.albumName}')
                    .contains))
                  t,
            ];
      return m3SortDownloads(matching, _sort);
    });
    final selecting = _selected.isNotEmpty;
    List<Track> picked() =>
        [for (final t in _tracks) if (_selected.contains(t.id)) t];

    void act(void Function(List<Track>) action) {
      final list = picked();
      setState(_selected.clear);
      action(list);
    }

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selected.clear);
      },
      child: Stack(
        children: [
          M3Page(
            title:
                selecting ? '${_selected.length} selected' : 'Downloads',
            subtitle: !_loaded
                ? 'Reading your downloads'
                : [
                    m3Count(_tracks.length),
                    if (_bytes > 0) '${formatBytes(_bytes)} used',
                  ].join(' · '),
            leading: selecting
                ? M3IconButton(
                    icon: Icons.close_rounded,
                    semanticLabel: 'Stop selecting',
                    onPressed: () => setState(_selected.clear),
                  )
                : null,
            actions: [
              if (selecting)
                M3IconButton(
                  icon: Icons.select_all_rounded,
                  semanticLabel: 'Select all',
                  onPressed: () => setState(() {
                    if (visible.every((t) => _selected.contains(t.id))) {
                      _selected.clear();
                    } else {
                      _selected.addAll(visible.map((t) => t.id));
                    }
                  }),
                )
              else if (_tracks.isNotEmpty)
                M3IconButton(
                  icon: Icons.more_vert_rounded,
                  semanticLabel: 'More',
                  onPressed: () => _more(visible),
                ),
            ],
            slivers: [
              if (music.downloads.isPausedForSpace)
                SliverToBoxAdapter(
                  child: M3SectionHeading(
                    'Not enough space',
                    subtitle: 'Downloads are waiting for room on this phone',
                    actionLabel: 'Try again',
                    onAction: () => music.downloads.resume(),
                  ),
                ),
              if (busy)
                const SliverToBoxAdapter(
                    child: M3SectionHeading('Downloading')),
              if (busy)
                SliverList.builder(
                  itemCount: running.length + waiting.length,
                  itemBuilder: (context, i) {
                    if (i < running.length) {
                      final t = running[i];
                      // Only a row whose bytes arrived follows them.
                      return FollowValue<double>(
                        key: ValueKey('running_${t.id}'),
                        listenable: music.downloadProgressChanges,
                        value: () => music.downloadProgress[t.id] ?? 0,
                        builder: (context, value) => _Running(
                          track: t,
                          value: value,
                          onCancel: () => music.cancelDownload(t.id),
                        ),
                      );
                    }
                    final t = waiting[i - running.length];
                    return _Running(
                      key: ValueKey('waiting_${t.id}'),
                      track: t,
                      value: null,
                      onRetry: () => music.downloadTrack(t),
                      onCancel: () => music.cancelDownload(t.id),
                    );
                  },
                ),
              if (!_loaded)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: M3LoadingGate(
                      loading: true, child: SizedBox.expand()),
                )
              else if (_failed)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: M3Empty.error(
                    title: 'Could not read your downloads',
                    actionLabel: 'Try again',
                    onAction: _reload,
                  ),
                )
              else if (_tracks.isEmpty) ...[
                if (!busy)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: M3Empty(
                      icon: Icons.download_rounded,
                      title: 'Nothing downloaded yet',
                      message:
                          'Download songs to listen without a connection.',
                      actionLabel: 'Find music',
                      onAction: () {
                        music.requestTab(1);
                        Navigator.of(context).popUntil((r) => r.isFirst);
                      },
                    ),
                  ),
              ] else ...[
                SliverToBoxAdapter(
                  child: M3PlayRow(
                    onPlay: visible.isEmpty ? null : () => _play(visible),
                    onShuffle: visible.isEmpty
                        ? null
                        : () => _play(List.of(visible)..shuffle()),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: M3SearchField(
                      controller: _search,
                      hint: 'Find in downloads',
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: M3SortButton(
                        label: _sort.label, onTap: _pickSort),
                  ),
                ),
                if (visible.isEmpty)
                  SliverToBoxAdapter(
                    child: M3Empty(
                      icon: Icons.search_off_rounded,
                      title: 'No songs match',
                      actionLabel: 'Clear',
                      onAction: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    ),
                  )
                else
                  M3SongRows(
                    tracks: visible,
                    origin: SongSheetOrigin.downloads,
                    onPlay: (i) => _play(visible, i),
                    selected: selecting ? _selected : null,
                    onSelect: (t) => setState(() => _selected.contains(t.id)
                        ? _selected.remove(t.id)
                        : _selected.add(t.id)),
                  ),
              ],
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
              M3ToolbarAction(
                  icon: Icons.delete_outline_rounded,
                  label: 'Remove',
                  onTap: () => _remove(picked())),
            ],
          ),
        ],
      ),
    );
  }
}

/// A download under way, or one waiting its turn.
class _Running extends StatelessWidget {
  const _Running({
    super.key,
    required this.track,
    required this.value,
    required this.onCancel,
    this.onRetry,
  });

  final Track track;

  /// Null while it waits.
  final double? value;
  final VoidCallback onCancel;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final state = value == null
        ? 'Waiting'
        : '${(value!.clamp(0.0, 1.0) * 100).round()}%';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(M3Corners.large),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.trackName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type.baseline.bodyLarge!
                          .copyWith(color: scheme.onSurface),
                    ),
                    Text(
                      '$state · ${track.artistName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type.baseline.bodySmall!
                          .copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (value case final v?) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: v.clamp(0.0, 1.0),
                        minHeight: 4,
                        borderRadius:
                            BorderRadius.circular(M3Corners.extraSmall),
                        semanticsLabel: 'Downloading ${track.trackName}',
                      ),
                    ],
                  ],
                ),
              ),
              if (onRetry != null)
                M3IconButton(
                  icon: Icons.refresh_rounded,
                  semanticLabel: 'Retry ${track.trackName}',
                  onPressed: onRetry,
                ),
              M3IconButton(
                icon: Icons.close_rounded,
                semanticLabel: 'Cancel download of ${track.trackName}',
                onPressed: onCancel,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
