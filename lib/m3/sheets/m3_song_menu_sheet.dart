import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../pages/more/m3_song_code_dialog.dart';
import '../../core/navigation/root_navigator.dart';
import '../../design/tokens/motion.dart';
import '../../models/track.dart';
import '../../providers/music_provider.dart';
import '../../utils/share_text.dart';
import '../../widgets/artist_picker_sheet.dart' show ArtistPickerSheet;
import '../../widgets/song_sheet_plan.dart';
import '../../widgets/themed_album_detail_screen.dart';
import '../components/m3_buttons.dart';
import '../components/m3_dialog.dart';
import '../components/m3_loading_indicator.dart';
import '../components/m3_press.dart';
import '../components/m3_sheet.dart' show M3SheetFold;
import '../components/m3_shaped_art.dart';
import '../components/m3_switch.dart';
import '../motion/m3_spring_builder.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_corners.dart';
import '../tokens/m3_type.dart';
import 'm3_add_to_playlist_sheet.dart';
import 'm3_artist_sheet.dart';
import 'm3_sheet_parts.dart';
import 'm3_sleep_timer_sheet.dart';
import 'm3_song_info_sheet.dart';

/// Opens the song's sheet. The mini player is away while it is up.
Future<void> openM3SongMenu(
  BuildContext context, {
  required Track track,
  String? playlistId,
  bool inQueue = false,
  bool recentlyPlayed = false,
  SongSheetOrigin origin = SongSheetOrigin.auto,
  VoidCallback? onDislike,
  VoidCallback? onRemoveFromQueue,
}) async {
  final provider = context.read<MusicProvider>();
  final wasExpanded = provider.isPlayerExpanded;
  final wasHidden = provider.hideMiniPlayer;
  if (!wasExpanded) provider.setHideMiniPlayer(true);
  try {
    await openM3Sheet<void>(
      context,
      label: 'Song options',
      folds: true,
      builder: (_, controller) => M3SongMenu(
        track: track,
        playlistId: playlistId,
        inQueue: inQueue,
        recentlyPlayed: recentlyPlayed,
        origin: origin,
        onRemoveFromQueue: onRemoveFromQueue, onDislike: onDislike,
        controller: controller,
      ),
    );
  } finally {
    if (!wasHidden && !wasExpanded) provider.setHideMiniPlayer(false);
  }
}

enum _Download { idle, queued, running, done }

_Download _downloadOf(MusicProvider provider, String id) {
  if (provider.isTrackDownloadedSync(id)) return _Download.done;
  if (provider.isDownloading[id] == true) return _Download.running;
  if (provider.downloadQueue.any((t) => t.id == id)) return _Download.queued;
  return _Download.idle;
}

/// What is inside the song's sheet. Which rows it has comes from
/// [planSongSheet].
class M3SongMenu extends StatefulWidget {
  const M3SongMenu({
    super.key,
    required this.track,
    this.playlistId,
    this.inQueue = false,
    this.recentlyPlayed = false,
    this.origin = SongSheetOrigin.auto,
    this.onDislike,
    this.onRemoveFromQueue,
    this.controller,
  });

  final Track track;
  final String? playlistId;
  final bool inQueue;
  final bool recentlyPlayed;
  final SongSheetOrigin origin;

  /// "Not interested"; null hides the row.
  final VoidCallback? onDislike;

  /// Takes out the row the sheet was opened from, and offers the undo.
  final VoidCallback? onRemoveFromQueue;
  final ScrollController? controller;

  /// [origin] with `auto` worked out from the rest.
  SongSheetOrigin get resolvedOrigin {
    if (origin != SongSheetOrigin.auto) return origin;
    if (playlistId != null) return SongSheetOrigin.playlist;
    if (inQueue) return SongSheetOrigin.queue;
    if (recentlyPlayed) return SongSheetOrigin.history;
    if (track.source == 'local') return SongSheetOrigin.device;
    return SongSheetOrigin.generic;
  }

  @override
  State<M3SongMenu> createState() => _M3SongMenuState();
}

class _M3SongMenuState extends State<M3SongMenu> {
  /// Actions that have happened, shown with a tick until the sheet goes.
  final Map<SongAction, String> _done = {};
  Timer? _close;

  Track get track => widget.track;
  MusicProvider get provider => context.read<MusicProvider>();

  @override
  void dispose() {
    _close?.cancel();
    super.dispose();
  }

  // Actions

  /// Does [run] now, shows [done] for a moment, then closes.
  void _instant(SongAction action, String done, VoidCallback run) {
    if (_done.containsKey(action)) return;
    run();
    setState(() => _done[action] = done);
    _close?.cancel();
    // Long enough to be seen.
    _close = Timer(Motion.entrance, () {
      // Not if it is on its way out already, or something is over it.
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        Navigator.of(context).pop();
      }
    });
  }

  void _playNext() => _instant(SongAction.playNext, 'Playing next', () {
        final tell = m3Teller(context);
        provider.playNext(track);
        tell('Playing "${track.trackName}" next');
      });

  void _addToQueue() => _instant(SongAction.addToQueue, 'Added', () {
        final tell = m3Teller(context);
        provider.addToQueue(track);
        tell('Added "${track.trackName}" to queue');
      });

  void _share() {
    Navigator.of(context).pop();
    SharePlus.instance.share(ShareParams(text: songShareText(track)));
  }

  // What shows a choice or details opens over this sheet, which stays.

  Future<void> _addToPlaylist() async {
    final added = await openM3AddToPlaylist(context, [track]);
    // The song is in: the job is done, and this sheet goes too.
    if (added && mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop();
    }
  }

  void _info() => openM3SongInfo(context, track);

  void _sleep() => openM3SleepTimer(context);

  void _code() => openM3SongCode(context, track);

  void _notInterested() {
    Navigator.of(context).pop();
    widget.onDislike?.call();
  }

  void _goToAlbum() {
    final navigator = Navigator.of(context);
    final music = provider;
    navigator.pop();
    _leavePlayer(music);
    final artist = m3PrimaryArtist(track.artistName);
    (mainNavigatorKey.currentState ??
            rootNavigatorKey.currentState ??
            navigator)
        .push(MaterialPageRoute<void>(
      builder: (_) => ThemedAlbumDetailScreen(
        albumId: track.albumId?.isNotEmpty == true
            ? track.albumId!
            : 'album_${track.albumName}',
        albumName: track.albumName,
        artistName: artist,
        albumImage: track.albumArtUrl,
        searchByName: true,
      ),
    ));
  }

  static void _leavePlayer(MusicProvider music) {
    music.setHideMiniPlayer(false);
    music.setPlayerExpanded(false);
    music.playerNavigatorKey.currentState?.popUntil((r) => r.isFirst);
  }

  void _goToArtist() {
    final navigator = Navigator.of(context);
    final several =
        ArtistPickerSheet.parseArtists(track.artistName).length > 1;
    if (!several) navigator.pop();
    openM3ArtistOrPicker(context, track.artistName,
        fallbackImage: track.albumArtUrl,
        onLeaving: several ? navigator.pop : null);
  }

  void _removeFromQueue() =>
      _instant(SongAction.removeFromQueue, 'Removed', () {
        if (widget.onRemoveFromQueue case final remove?) return remove();
        final tell = m3Teller(context);
        provider.removeFromQueue(track);
        tell('Removed from the queue');
      });

  void _removeFromPlaylist() =>
      _instant(SongAction.removeFromPlaylist, 'Removed', () {
        final tell = m3Teller(context);
        final music = provider;
        final id = widget.playlistId!;
        final removed = music.removeTracksFromPlaylist(id, [track.id]);
        tell('Removed from the playlist',
            onUndo: removed.isEmpty
                ? null
                : () => music.restorePlaylistTracks(id, removed));
      });

  void _removeFromHistory() =>
      _instant(SongAction.removeFromHistory, 'Removed', () {
        final tell = m3Teller(context);
        final music = provider;
        final removed = music.removeRecentlyPlayed([track.id]);
        tell('Removed from Recently Played',
            onUndo: removed.isEmpty
                ? null
                : () => music.restoreRecentlyPlayed(removed));
      });

  void _downloadTap(_Download state) {
    switch (state) {
      case _Download.idle:
        _instant(SongAction.download, 'Queued', () {
          m3Teller(context)('Starting download: ${track.trackName}');
          provider.downloadTrack(track);
        });
      case _Download.queued:
      case _Download.running:
        provider.cancelDownload(track.id);
        m3Teller(context)('Download cancelled');
      case _Download.done:
        _removeDownload();
    }
  }

  /// Asks first. With [close] the sheet goes too, where the song leaves the
  /// list it was opened from.
  Future<void> _removeDownload({bool close = false}) async {
    final tell = m3Teller(context);
    final music = provider;
    final ok = await openM3Dialog<bool>(
      context,
      builder: (context) => M3Dialog(
        icon: Icons.delete_outline_rounded,
        title: 'Remove this download?',
        content: Text('"${track.trackName}" will no longer play offline. '
            'You can download it again any time.'),
        actions: [
          M3Button(
            label: 'Cancel',
            variant: M3ButtonVariant.text,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          M3Button(
            label: 'Remove',
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await music.deleteDownloadedTrack(track.id);
    tell('Download removed');
    if (!mounted) return;
    if (close && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop();
    } else {
      setState(() {});
    }
  }

  // Build

  @override
  Widget build(BuildContext context) {
    final watch = context.select<
        MusicProvider,
        ({
          bool liked,
          bool current,
          bool playing,
          bool inUpNext,
          _Download download,
          int playlists,
          int? sleep,
          bool lofi,
          bool canvas,
        })>(
      (p) {
        final current = p.currentTrack?.id == track.id;
        return (
          liked: p.isSongLiked(track.id),
          current: current,
          playing: current && p.isPlaying,
          inUpNext: p.upNext.any((t) => t.id == track.id) ||
              p.upcomingCollection.any((t) => t.id == track.id),
          download: _downloadOf(p, track.id),
          playlists: p.playlistsContaining(track.id).length,
          sleep: p.sleepTimerChoice,
          lofi: p.isLofiEnabled,
          canvas: p.animatedCanvasEnabled,
        );
      },
    );
    final origin = widget.resolvedOrigin;
    final plan = planSongSheet(
      origin: origin,
      track: track,
      isCurrent: watch.current,
      // Its row stays to say so, after the song has left the queue.
      inUpNext:
          watch.inUpNext || _done.containsKey(SongAction.removeFromQueue),
      hasDislike: widget.onDislike != null,
      hasPlaylistId: widget.playlistId != null,
      isHistory: widget.recentlyPlayed || origin == SongSheetOrigin.history,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _header(watch.liked, watch.playing),
        Flexible(
          child: M3SheetScroll(
            controller: widget.controller,
            children: [
              if (plan.tiles.isNotEmpty) _tiles(plan.tiles, watch.download),
              if (origin == SongSheetOrigin.nowPlaying)
                _player(watch.lofi, watch.canvas),
              // One group: apart, each is often a single row.
              if ([...plan.library, ...plan.navigate] case final main
                  when main.isNotEmpty)
                M3SheetGroup(children: [
                  for (final action in main) _row(action, watch.playlists),
                ]),
              // It opens this far; the rest is a pull away.
              M3SheetFold(),
              for (final group in [plan.more, plan.danger])
                if (group.isNotEmpty)
                  M3SheetGroup(children: [
                    for (final action in group)
                      _row(action, watch.playlists, watch.sleep),
                  ]),
            ],
          ),
        ),
      ],
    );
  }

  /// How the player plays and looks, offered from the player only.
  Widget _player(bool lofi, bool canvas) {
    Widget row(IconData icon, String label, String detail, bool on,
            void Function(bool) set) =>
        M3SheetRow(
          key: ValueKey(label),
          icon: icon,
          label: label,
          subtitle: detail,
          toggled: on,
          onTap: () => set(!on),
          // The row already says it is a switch.
          trailing: ExcludeSemantics(
            child: M3Switch(value: on, onChanged: set, semanticLabel: label),
          ),
        );
    return M3SheetGroup(children: [
      row(Icons.coffee_rounded, 'Lo-fi', 'Slower and a little lower', lofi,
          (on) => provider.lofi.setEnabled(on)),
      row(
          Icons.motion_photos_on_rounded,
          'Animated cover art',
          'Plays a looping video cover when a song has one',
          canvas,
          (on) => provider.setAnimatedCanvasEnabled(on)),
    ]);
  }

  Widget _header(bool liked, bool playing) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(20, 0, 12, 16),
      child: Row(
        children: [
          M3ShapedArt(
            image: m3CoverProvider(track.albumArtUrl),
            activeShape: M3Shapes.cookie9Sided,
            active: playing,
            size: 56,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  track.trackName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type.emphasized.titleMedium!
                      .copyWith(color: scheme.onSurface),
                ),
                Text(
                  track.artistName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type.baseline.bodyMedium!
                      .copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          M3IconButton(
            icon: Icons.favorite_border_rounded,
            selectedIcon: Icons.favorite_rounded,
            selected: liked,
            semanticLabel: liked ? 'Unlike' : 'Like',
            onPressed: () => provider.toggleLike(track),
          ),
        ],
      ),
    );
  }

  Widget _tiles(List<SongAction> actions, _Download download) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, action) in actions.indexed) ...[
                if (i > 0) const SizedBox(width: M3SheetGroup.gap),
                Expanded(
                  child: _tile(action, download,
                      first: i == 0, last: i == actions.length - 1),
                ),
              ],
            ],
          ),
        ),
      );

  Widget _tile(SongAction action, _Download download,
      {required bool first, required bool last}) {
    _Tile tile({
      required String label,
      IconData? icon,
      Widget? glyph,
      String? semanticLabel,
      required VoidCallback onTap,
    }) =>
        _Tile(
          key: ValueKey(action),
          icon: icon,
          glyph: glyph,
          label: label,
          done: _done[action],
          semanticLabel: semanticLabel,
          first: first,
          last: last,
          onTap: onTap,
        );

    switch (action) {
      case SongAction.playNext:
        return tile(
          icon: Icons.playlist_play_rounded,
          label: 'Play next',
          onTap: _playNext,
        );
      case SongAction.addToQueue:
        return tile(
          icon: Icons.queue_music_rounded,
          label: 'Add to queue',
          onTap: _addToQueue,
        );
      case SongAction.share:
        return tile(
            icon: Icons.share_rounded, label: 'Share', onTap: _share);
      case SongAction.removeDownload:
        return tile(
          icon: Icons.delete_outline_rounded,
          label: 'Remove',
          semanticLabel: 'Remove download',
          onTap: () => _removeDownload(close: true),
        );
      case SongAction.download:
        // Only this tile follows the progress.
        return ListenableBuilder(
          listenable: provider.downloadProgressChanges,
          builder: (context, _) {
            final progress = (provider.downloadProgress[track.id] ?? 0.0)
                .clamp(0.0, 1.0);
            final percent = '${(progress * 100).round()}%';
            final (label, icon, spoken) = switch (download) {
              _Download.idle => (
                  'Download',
                  Icons.download_rounded,
                  null,
                ),
              _Download.queued => (
                  'Queued',
                  Icons.hourglass_top_rounded,
                  'Queued, cancel download',
                ),
              _Download.running => (
                  percent,
                  null,
                  'Downloading $percent, cancel',
                ),
              _Download.done => (
                  'Downloaded',
                  Icons.download_done_rounded,
                  'Downloaded, remove download',
                ),
            };
            return tile(
              icon: icon,
              glyph: download != _Download.running
                  ? null
                  : M3LoadingIndicator(
                      size: 24,
                      progress: progress <= 0 ? null : progress,
                      color: Theme.of(context)
                          .colorScheme
                          .onSecondaryContainer,
                    ),
              label: label,
              semanticLabel: spoken,
              onTap: () => _downloadTap(download),
            );
          },
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _row(SongAction action, int playlists, [int? sleep]) {
    M3SheetRow row(IconData icon, String label, VoidCallback onTap,
            {String? detail, bool danger = false}) =>
        M3SheetRow(
          key: ValueKey(action),
          icon: icon,
          label: _done[action] ?? label,
          detail: detail,
          danger: danger,
          onTap: onTap,
        );

    return switch (action) {
      SongAction.addToPlaylist => row(
          Icons.playlist_add_rounded,
          'Add to playlist',
          _addToPlaylist,
          detail: playlists == 0 ? null : 'In $playlists',
        ),
      SongAction.goToAlbum => row(
          Icons.album_rounded,
          'Go to album',
          _goToAlbum,
          detail: track.albumName,
        ),
      SongAction.goToArtist =>
        row(Icons.person_rounded, 'Go to artist', _goToArtist),
      SongAction.code =>
        row(Icons.qr_code_2_rounded, 'Mine Music code', _code),
      SongAction.songInfo => row(Icons.info_outline_rounded, 'Song info', _info),
      SongAction.sleepTimer => row(
          Icons.bedtime_rounded,
          'Sleep timer',
          _sleep,
          detail: switch (sleep) {
            null => null,
            0 => 'End of song',
            _ => '$sleep min',
          },
        ),
      SongAction.notInterested => row(Icons.heart_broken_rounded,
          'Not interested', _notInterested),
      SongAction.removeFromQueue => row(Icons.remove_circle_outline_rounded,
          'Remove from queue', _removeFromQueue,
          danger: true),
      SongAction.removeFromPlaylist => row(Icons.playlist_remove_rounded,
          'Remove from playlist', _removeFromPlaylist,
          danger: true),
      SongAction.removeFromHistory => row(Icons.history_toggle_off_rounded,
          'Remove from history', _removeFromHistory,
          danger: true),
      _ => const SizedBox.shrink(),
    };
  }
}

/// A big tonal button: a glyph over a word. Once [done] it turns round and
/// shows a tick.
class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    this.icon,
    this.glyph,
    required this.label,
    required this.done,
    this.semanticLabel,
    required this.first,
    required this.last,
    required this.onTap,
  });

  final IconData? icon;

  /// Takes the place of [icon].
  final Widget? glyph;
  final String label;
  final String? done;
  final String? semanticLabel;
  final bool first;
  final bool last;
  final VoidCallback onTap;

  BorderRadiusDirectional _radius(double open, double pressed) {
    Radius corner(bool outer) {
      var r = outer ? M3Corners.largeIncreased : M3Corners.extraSmall;
      r += (M3Corners.extraLarge - r) * open;
      r += (M3Corners.medium - r) * .5 * pressed;
      return Radius.circular(r < 0 ? 0 : r);
    }

    return BorderRadiusDirectional.horizontal(
        start: corner(first), end: corner(last));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final confirmed = done != null;
    final shown = done ?? label;
    final direction = Directionality.of(context);
    return M3SpringBuilder(
      target: confirmed ? 1 : 0,
      builder: (context, open, _) => M3SpringBuilder(
        target: confirmed ? 1 : 0,
        spring: (m) => m.effectsDefault,
        builder: (context, tint, _) {
          final fill = Color.lerp(
              scheme.secondaryContainer, scheme.primary, tint)!;
          final ink =
              confirmed ? scheme.onPrimary : scheme.onSecondaryContainer;
          final text = Text(
            shown,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: type.emphasized.labelMedium!.copyWith(color: ink),
          );
          return M3Press(
            onTap: onTap,
            semanticLabel: confirmed ? shown : semanticLabel,
            stateLayerColor: ink,
            stateLayerShape: (pressed) => RoundedRectangleBorder(
                borderRadius: _radius(open, pressed).resolve(direction)),
            builder: (context, pressed, states) => DecoratedBox(
              decoration: BoxDecoration(
                  color: fill, borderRadius: _radius(open, pressed)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 80),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox.square(
                        dimension: 24,
                        child: confirmed
                            ? Icon(Icons.check_rounded, color: ink)
                            : glyph ?? Icon(icon, color: ink),
                      ),
                      const SizedBox(height: 8),
                      // One word shrinks rather than breaking in two.
                      shown.contains(' ')
                          ? text
                          : FittedBox(fit: BoxFit.scaleDown, child: text),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
