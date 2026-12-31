import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/next_song.dart';
import '../../models/track.dart';
import '../../providers/mini_player_visibility.dart';
import '../../providers/music_provider.dart';
import '../../utils/app_image_cache.dart';
import '../../widgets/art_hold.dart';
import '../../widgets/covered_gate.dart';
import '../../widgets/fallback_network_image.dart';
import '../../widgets/mini_player_swipe.dart';
import '../../widgets/player_dock.dart';
import '../components/m3_badge.dart';
import '../components/m3_fold.dart';
import '../components/m3_mini_player.dart';
import '../components/m3_press.dart';
import '../components/m3_snack.dart';
import '../tokens/m3_motion.dart';
import 'm3_album_scope.dart';
import 'm3_flight.dart';

/// The mini player of the app: the playing song in an [M3MiniPlayer], in the
/// colours of its cover. A tap or an upward pull opens the player.
class M3MiniBar extends StatelessWidget {
  const M3MiniBar({super.key});

  @override
  Widget build(BuildContext context) {
    final song = context.select<MusicProvider, ({Track? track, bool playing, bool loading})>(
        (p) => (
              track: p.currentTrack,
              playing: p.isPlaying,
              loading: p.isLoadingTrack,
            ));
    final track = song.track;
    if (track == null) return const SizedBox.shrink();
    final music = context.read<MusicProvider>();
    final fold = M3Fold.maybeOf(context);
    final direction = Directionality.of(context);

    return _SongProgress(builder: (context, progress) {
      Widget cover() => M3CoverPicture(
          track: track, width: AppImageCache.thumbnailMemCache);
      // Made once, so that folding does not build the picture again.
      final art = _ahead(music, cover());
      Widget strip({required bool copy}) => M3MiniPlayer(
            title: track.trackName,
            artist: track.artistName,
            playing: song.playing,
            loading: song.loading,
            cover: art,
            coverCopy: copy ? null : (_) => cover(),
            contentOnly: copy,
            progress: progress,
            onTap: () => music.setPlayerExpanded(true),
            onPlayPause: song.playing ? music.pauseTrack : music.resumeTrack,
            onNext: music.skipToNext,
            onPrevious: music.skipToPrevious,
          );

      Widget anchor(bool folded) => M3FlightAnchor(
            end: M3FlightEnd.mini,
            part: M3FlightPart.strip,
            // Folded, the player grows from the badge and lands on it.
            shape: folded ? M3Badge.shape : null,
            bounds: folded
                ? (size) => M3MiniPlayer.margin
                    .inflateRect(M3MiniPlayer.badgeRect(size, direction))
                : null,
            copy: folded
                ? (_) => Padding(
                      padding: M3MiniPlayer.margin,
                      child: M3Badge(progress: progress),
                    )
                : (_) => strip(copy: true),
            child: strip(copy: false),
          );

      final motion = M3Motion.of(context);
      return MiniPlayerSwipe(
        spring: motion.spatialDefault,
        reduced: motion.reduced,
        off: fold?.folded,
        sunk: fold?.sunk,
        onPull: (dy) => PlayerDock.instance.onPull?.call(dy),
        onPullEnd: (v) => PlayerDock.instance.onPullEnd?.call(v),
        onDismissed: () => showM3Snack(
          context,
          message: 'Mini player hidden',
          onUndo: MiniPlayerVisibility.instance.restore,
        ),
        // The colours stand outside the fold, so folding reads none again.
        child: M3AlbumScope(
          child: fold == null
              ? anchor(false)
              : ValueListenableBuilder<bool>(
                  valueListenable: fold.folded,
                  builder: (context, folded, _) => anchor(folded),
                ),
        ),
      );
    });
  }
}

/// How far the playing song is, 0 to 1, while anyone can see it.
class _SongProgress extends StatefulWidget {
  const _SongProgress({required this.builder});

  final Widget Function(
      BuildContext context, ValueListenable<double> progress) builder;

  @override
  State<_SongProgress> createState() => _SongProgressState();
}

class _SongProgressState extends State<_SongProgress> {
  final ValueNotifier<double> _progress = ValueNotifier(0);
  StreamSubscription<Duration>? _positions;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Nobody sees the line under the open player.
    final covered = CoveredScope.of(context);
    if (covered) {
      _positions?.cancel();
      _positions = null;
    } else if (_positions == null) {
      final music = context.read<MusicProvider>();
      _onPosition(music.position);
      _positions = music.positionStream.listen(_onPosition);
    }
  }

  /// Whole seconds: the line is too short to show more, and each step draws.
  void _onPosition(Duration at) {
    final whole = context.read<MusicProvider>().duration.inSeconds;
    _progress.value = whole <= 0 ? 0 : (at.inSeconds / whole).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _positions?.cancel();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _progress);
}

/// Stands in the nav bar for a mini player that is put away: the same badge the
/// mini player folds into. A tap opens the player.
class M3NowPlayingButton extends StatelessWidget {
  const M3NowPlayingButton({super.key});

  @override
  Widget build(BuildContext context) {
    final track =
        context.select<MusicProvider, Track?>((p) => p.currentTrack);
    if (track == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: M3AlbumScope(
        child: _SongProgress(
          builder: (context, progress) => M3Press(
            onTap: () => MiniPlayerVisibility.instance
                .open(context.read<MusicProvider>()),
            semanticLabel: 'Now playing, ${track.trackName}',
            stateLayerColor: Theme.of(context).colorScheme.onPrimaryContainer,
            stateLayerShape: (_) => M3Badge.shape,
            builder: (context, pressed, _) => Transform.scale(
              scale: 1 - 0.06 * pressed,
              child: M3Badge(
                progress: progress,
                cover: _ahead(
                    context.read<MusicProvider>(),
                    M3CoverPicture(
                        track: track, width: AppImageCache.thumbnailMemCache)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [cover], with the small picture of the song that follows read in good time.
Widget _ahead(MusicProvider music, Widget cover) => ArtAhead<NextSong>(
      next: music.nextSong,
      identity: (next) => M3CoverPicture._identity(next.track),
      providers: (next) => M3CoverPicture._providers(
          next.track, AppImageCache.thumbnailMemCache),
      child: cover,
    );

/// The cover of [track] filling the space it is given. The last picture stays
/// until the next one can be shown.
class M3CoverPicture extends StatelessWidget {
  const M3CoverPicture({super.key, required this.track, required this.width});

  final Track track;

  /// How wide the picture is decoded; part of its key in the image cache.
  final int width;

  static String _identity(Track track) => '${track.id}|${track.albumArtUrl}';

  /// What [build] draws [track] through.
  static List<ImageProvider> _providers(Track track, int width) {
    final url = track.albumArtUrl;
    if (url.isEmpty) return const [];
    if (!url.contains('://')) {
      return [ResizeImage.resizeIfNeeded(width, null, FileImage(File(url)))];
    }
    return [FallbackNetworkImage.providerFor(url, memCacheWidth: width)];
  }

  @override
  Widget build(BuildContext context) {
    return ArtHold<Track>(
      value: track,
      identity: _identity(track),
      providers: (t) => _providers(t, width),
      builder: (context, shown, skip) {
        final url = shown.albumArtUrl;
        final empty = _NoCover();
        if (url.isEmpty) return empty;
        if (!url.contains('://')) {
          return Image.file(
            File(url),
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            cacheWidth: width,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => empty,
          );
        }
        return SizedBox.expand(
          child: FallbackNetworkImage(
            urls: [url],
            memCacheWidth: width,
            fadeInDuration: Duration.zero,
            placeholder: empty,
          ),
        );
      },
    );
  }
}

class _NoCover extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: LayoutBuilder(
        builder: (context, box) => Center(
          child: Icon(Icons.music_note_rounded,
              size: box.biggest.shortestSide * 0.45,
              color: colors.onSurfaceVariant),
        ),
      ),
    );
  }
}
