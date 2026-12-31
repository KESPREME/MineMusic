import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../providers/mini_player_visibility.dart';
import '../../providers/music_provider.dart';
import '../../utils/app_image_cache.dart';
import '../../widgets/art_hold.dart';
import '../../widgets/covered_gate.dart';
import '../../widgets/fallback_network_image.dart';
import '../../widgets/mini_player_swipe.dart';
import '../../widgets/player_dock.dart';
import '../components/m3_mini_player.dart';
import '../components/m3_press.dart';
import '../components/m3_snack.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_motion.dart';
import 'm3_album_scope.dart';
import 'm3_flight.dart';

/// The mini player of the app: the playing song in an [M3MiniPlayer], in the
/// colours of its cover. A tap or an upward pull opens the player.
class M3MiniBar extends StatefulWidget {
  const M3MiniBar({super.key});

  @override
  State<M3MiniBar> createState() => _M3MiniBarState();
}

class _M3MiniBarState extends State<M3MiniBar> {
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

    Widget cover() => M3CoverPicture(
        track: track, width: AppImageCache.thumbnailMemCache);
    Widget strip({required bool copy}) => M3MiniPlayer(
          title: track.trackName,
          artist: track.artistName,
          playing: song.playing,
          loading: song.loading,
          cover: cover(),
          coverCopy: copy ? null : (_) => cover(),
          contentOnly: copy,
          progress: _progress,
          onTap: () => music.setPlayerExpanded(true),
          onPlayPause: song.playing ? music.pauseTrack : music.resumeTrack,
          onNext: music.skipToNext,
          onPrevious: music.skipToPrevious,
        );

    final motion = M3Motion.of(context);
    return MiniPlayerSwipe(
      spring: motion.spatialDefault,
      reduced: motion.reduced,
      onPull: (dy) => PlayerDock.instance.onPull?.call(dy),
      onPullEnd: (v) => PlayerDock.instance.onPullEnd?.call(v),
      onDismissed: () => showM3Snack(
        context,
        message: 'Mini player hidden',
        onUndo: MiniPlayerVisibility.instance.restore,
      ),
      child: M3AlbumScope(
        child: M3FlightAnchor(
          end: M3FlightEnd.mini,
          part: M3FlightPart.strip,
          copy: (_) => strip(copy: true),
          child: strip(copy: false),
        ),
      ),
    );
  }
}

/// Stands in the nav bar for a mini player that is put away: the playing
/// song's cover in a shape. A tap opens the player.
class M3NowPlayingButton extends StatelessWidget {
  const M3NowPlayingButton({super.key});

  static final ShapeBorder _shape = M3ShapeBorder(M3Shapes.cookie9Sided);

  @override
  Widget build(BuildContext context) {
    final track =
        context.select<MusicProvider, Track?>((p) => p.currentTrack);
    if (track == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4, top: 8),
      child: M3Press(
        onTap: () =>
            MiniPlayerVisibility.instance.open(context.read<MusicProvider>()),
        semanticLabel: 'Now playing, ${track.trackName}',
        stateLayerShape: (_) => _shape,
        builder: (context, pressed, _) => ClipPath(
          clipper: ShapeBorderClipper(shape: _shape),
          child: SizedBox.square(
            dimension: 48,
            child: M3CoverPicture(
                track: track, width: AppImageCache.thumbnailMemCache),
          ),
        ),
      ),
    );
  }
}

/// The cover of [track] filling the space it is given. The last picture stays
/// until the next one can be shown.
class M3CoverPicture extends StatelessWidget {
  const M3CoverPicture({super.key, required this.track, required this.width});

  final Track track;

  /// How wide the picture is decoded; part of its key in the image cache.
  final int width;

  @override
  Widget build(BuildContext context) {
    return ArtHold<Track>(
      value: track,
      identity: '${track.id}|${track.albumArtUrl}',
      providers: (t) {
        final url = t.albumArtUrl;
        if (url.isEmpty) return const [];
        if (!url.contains('://')) {
          return [ResizeImage.resizeIfNeeded(width, null, FileImage(File(url)))];
        }
        return [FallbackNetworkImage.providerFor(url, memCacheWidth: width)];
      },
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
