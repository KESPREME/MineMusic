import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../services/downloads/download_manager.dart';
import '../../../utils/last_result.dart';
import '../../../widgets/bitchord_detail/release_header.dart'
    show ReleaseDownloadState, releaseDownloadStateFor;
import '../../components/m3_buttons.dart';
import '../../components/m3_empty.dart';
import '../../components/m3_loading_indicator.dart';
import '../../components/m3_search_field.dart';
import '../../components/m3_snack.dart';
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_page.dart';

/// "1 song" or "3 songs".
String m3Songs(int n) => '$n ${n == 1 ? 'song' : 'songs'}';

// ── Actions on a list ───────────────────────────────────────────────────────

void m3PlayNext(BuildContext context, List<Track> tracks) {
  if (tracks.isEmpty) return;
  final music = context.read<MusicProvider>();
  // playNext inserts at the front, so go backwards to keep the order.
  for (final t in tracks.reversed) {
    music.playNext(t);
  }
  showM3Snack(context, message: 'Playing next: ${m3Songs(tracks.length)}');
}

void m3Queue(BuildContext context, List<Track> tracks) {
  if (tracks.isEmpty) return;
  context.read<MusicProvider>().addListToQueue(tracks);
  showM3Snack(context,
      message: 'Added ${m3Songs(tracks.length)} to the queue');
}

void m3Download(BuildContext context, List<Track> tracks) {
  if (tracks.isEmpty) return;
  final music = context.read<MusicProvider>();
  if (releaseDownloadStateFor(music, tracks) ==
      ReleaseDownloadState.downloading) {
    showM3Snack(context, message: 'Downloading these songs');
    return;
  }
  final missing = [
    for (final t in tracks)
      if (t.source != 'local' && !music.isTrackDownloadedSync(t.id)) t,
  ];
  if (missing.isEmpty) {
    showM3Snack(context, message: 'Every song is downloaded');
    return;
  }
  music.downloadTracks(missing);
  showM3Snack(context, message: 'Downloading ${m3Songs(missing.length)}');
}

/// Whether any of [tracks] is not already a file of the phone's own.
bool m3CanDownload(List<Track> tracks) =>
    tracks.any((t) => t.source != 'local');

/// The download button of a header: it says how far the list has got.
class M3DownloadButton extends StatefulWidget {
  const M3DownloadButton(this.tracks, {super.key});

  final List<Track> tracks;

  @override
  State<M3DownloadButton> createState() => _M3DownloadButtonState();
}

class _M3DownloadButtonState extends State<M3DownloadButton> {
  // Asked on every provider change, so the songs are walked only when the list
  // or what is on the phone has changed.
  final _ids = LastResult<Set<String>>();
  final _saved = LastResult<ReleaseDownloadState>();

  /// As [releaseDownloadStateFor], from what was worked out last.
  ReleaseDownloadState _state(MusicProvider p) {
    final tracks = widget.tracks;
    final ids = _ids.of([tracks], [tracks.length],
        () => {for (final t in tracks) if (t.source != 'local') t.id});
    if (ids.isEmpty) return ReleaseDownloadState.none;
    if (p.currentlyDownloadingTracks.any((t) => ids.contains(t.id)) ||
        p.downloadQueue.any((t) => ids.contains(t.id))) {
      return ReleaseDownloadState.downloading;
    }
    return _saved.of(
        [tracks], [tracks.length, DownloadManager.libraryRevision], () {
      final done = ids.where(p.isTrackDownloadedSync).length;
      if (done == ids.length) return ReleaseDownloadState.done;
      return done > 0
          ? ReleaseDownloadState.partial
          : ReleaseDownloadState.none;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tracks = widget.tracks;
    final state = context.select<MusicProvider, ReleaseDownloadState>(_state);
    final (icon, label) = switch (state) {
      ReleaseDownloadState.done => (
          Icons.download_done_rounded,
          'Downloaded'
        ),
      ReleaseDownloadState.downloading => (
          Icons.downloading_rounded,
          'Downloading'
        ),
      _ => (Icons.download_rounded, 'Download'),
    };
    return M3IconButton(
      icon: icon,
      semanticLabel: label,
      onPressed: tracks.isEmpty ? null : () => m3Download(context, tracks),
    );
  }
}

/// Play, Shuffle and what else a header offers.
List<Widget> m3HeaderButtons({
  required bool here,
  required bool playing,
  bool waiting = false,
  required VoidCallback? onPlay,
  required VoidCallback? onShuffle,
  /// Off for a list that has one order only.
  bool shuffle = true,
  List<Widget> rest = const [],
}) =>
    [
      M3Button(
        label: waiting
            ? 'Starting'
            : playing
                ? 'Pause'
                : here
                    ? 'Resume'
                    : 'Play',
        icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
        size: M3ButtonSize.medium,
        onPressed: onPlay,
      ),
      if (shuffle)
        M3IconButton(
          icon: Icons.shuffle_rounded,
          semanticLabel: 'Shuffle',
          variant: M3IconButtonVariant.tonal,
          size: M3ButtonSize.medium,
          onPressed: onShuffle,
        ),
      ...rest,
    ];

// ── Sheets ──────────────────────────────────────────────────────────────────

class M3Choice {
  const M3Choice(this.icon, this.label, VoidCallback this.onTap,
      {this.danger = false, this.active = false})
      : over = null,
        value = null;

  /// Opens something over the menu, which stays behind. [over] answers with
  /// null to come back to the menu, or, the job done, with what to do once the
  /// menu has closed too. [value] is what the row shows as chosen.
  const M3Choice.over(
      this.icon, this.label, Future<VoidCallback?> Function() this.over,
      {this.value})
      : onTap = null,
        danger = false,
        active = false;

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Future<VoidCallback?> Function()? over;
  final String Function()? value;
  final bool danger;
  final bool active;
}

/// A sheet of things to do. The sheet closes, then the one picked runs, or for
/// one that opens over it, the sheet waits underneath.
Future<void> m3ShowChoices(
  BuildContext context, {
  required String title,
  required List<M3Choice> choices,
}) async {
  final picked = await openM3Sheet<VoidCallback>(
    context,
    label: title,
    builder: (_, controller) => StatefulBuilder(
      builder: (sheet, again) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          M3SheetHeading(title),
          Flexible(
            child: M3SheetScroll(
              controller: controller,
              children: [
                M3SheetGroup(children: [
                  for (final c in choices)
                    M3SheetRow(
                      icon: c.icon,
                      label: c.label,
                      detail: c.value?.call(),
                      danger: c.danger,
                      active: c.active,
                      onTap: () async {
                        final over = c.over;
                        if (over == null) {
                          Navigator.of(sheet).pop(c.onTap);
                          return;
                        }
                        final then = await over();
                        if (!sheet.mounted) return;
                        if (then == null) {
                          again(() {});
                        } else if (ModalRoute.of(sheet)?.isCurrent ?? false) {
                          Navigator.of(sheet).pop(then);
                        }
                      },
                    ),
                ]),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  if (context.mounted) picked?.call();
}

// ── Page pieces ─────────────────────────────────────────────────────────────

/// The heading of a song list, with search and sort; the search field opens
/// under it.
class M3ListTools extends StatelessWidget {
  const M3ListTools({
    super.key,
    required this.title,
    this.subtitle,
    this.searching = false,
    this.controller,
    this.hint = 'Search these songs',
    this.onSearch,
    this.onClose,
    this.onChanged,
    this.onSort,
    this.extra = const [],
  });

  final String title;
  final String? subtitle;
  final bool searching;
  final TextEditingController? controller;
  final String hint;
  final VoidCallback? onSearch;
  final VoidCallback? onClose;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSort;
  final List<Widget> extra;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(kM3PageSide, 4, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(title,
                          style: type.emphasized.titleLarge!
                              .copyWith(color: scheme.onSurface)),
                    ),
                    if (subtitle case final line?)
                      Text(line,
                          style: type.baseline.bodyMedium!
                              .copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              if (onSearch != null)
                M3IconButton(
                  icon: searching
                      ? Icons.search_off_rounded
                      : Icons.search_rounded,
                  semanticLabel: searching ? 'Close search' : 'Search',
                  onPressed: searching ? onClose : onSearch,
                ),
              if (onSort != null)
                M3IconButton(
                  icon: Icons.sort_rounded,
                  semanticLabel: 'Sort',
                  onPressed: onSort,
                ),
              ...extra,
            ],
          ),
          if (searching)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 8, end: 8),
              child: _IntoView(
                child: M3SearchField(
                  controller: controller,
                  hint: hint,
                  autofocus: true,
                  onChanged: onChanged,
                  onBack: onClose,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Brings a search field that has just opened up the page, clear of the small
/// bar and the keyboard.
class _IntoView extends StatefulWidget {
  const _IntoView({required this.child});

  final Widget child;

  @override
  State<_IntoView> createState() => _IntoViewState();
}

class _IntoViewState extends State<_IntoView> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: .2);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Words about an album or artist, a few lines until asked for.
class M3About extends StatefulWidget {
  const M3About({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  State<M3About> createState() => _M3AboutState();
}

class _M3AboutState extends State<M3About> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(kM3PageSide, 16, kM3PageSide, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(M3Corners.extraLarge),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(widget.title,
                    style: type.emphasized.titleMedium!
                        .copyWith(color: scheme.onSurface)),
              ),
              const SizedBox(height: 8),
              Text(
                widget.text,
                maxLines: _open ? null : 4,
                overflow: _open ? null : TextOverflow.ellipsis,
                style: type.baseline.bodyMedium!
                    .copyWith(color: scheme.onSurfaceVariant),
              ),
              M3Button(
                label: _open ? 'Show less' : 'Show more',
                variant: M3ButtonVariant.text,
                onPressed: () => setState(() => _open = !_open),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Songs on their way, after a short wait.
class M3WaitSliver extends StatelessWidget {
  const M3WaitSliver({super.key});

  @override
  Widget build(BuildContext context) => const SliverToBoxAdapter(
        child: SizedBox(
          height: 160,
          child: M3LoadingGate(
            loading: true,
            child: SizedBox.shrink(),
          ),
        ),
      );
}

/// Nothing to show, or a failure, with a way out.
class M3EmptySliver extends StatelessWidget {
  const M3EmptySliver(this.child, {super.key});

  final M3Empty child;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
        child: SizedBox(
          height: 320 * MediaQuery.textScalerOf(context).scale(1),
          child: child,
        ),
      );
}
