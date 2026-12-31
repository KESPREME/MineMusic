import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../models/next_song.dart';
import '../../models/track.dart';
import '../../providers/music_provider.dart';
import '../../utils/app_image_cache.dart';
import '../../utils/image_quality_utils.dart';
import '../../widgets/art_hold.dart';
import '../../widgets/fallback_network_image.dart';
import '../../widgets/in_place_canvas_player.dart';
import '../../widgets/mix_overlays.dart';
import '../motion/m3_spring.dart';
import '../tokens/m3_haptics.dart';
import '../tokens/m3_motion.dart';
import 'm3_flight.dart';
import 'm3_player_swap.dart';

/// The playing cover, filling its box: it waits for the next picture before it
/// changes, slides it in from the side the song came from, lets a finger swipe
/// to the song before or after, and carries the animated cover.
class M3PlayerCover extends StatefulWidget {
  const M3PlayerCover({
    super.key,
    required this.provider,
    required this.track,
    required this.side,
    required this.corner,
    required this.scale,
    required this.shaping,
    required this.from,
    required this.playing,
    required this.canvas,
    required this.compact,
    required this.onTap,
    required this.onNext,
    required this.onPrevious,
  });

  final MusicProvider provider;
  final Track track;

  /// The side of the box it is laid out in.
  final double side;

  /// The corner now, in the box's own dp, and how much the box is scaled. Both
  /// move with [shaping].
  final double Function() corner;
  final double Function() scale;
  final Listenable shaping;

  /// How far to the side the next picture starts; negative for the left.
  final double from;

  final bool playing;

  /// Show the animated cover.
  final bool canvas;

  /// In the header: a tap goes back, and there is nothing to swipe.
  final bool compact;

  final VoidCallback onTap;
  final VoidCallback onNext;
  final VoidCallback onPrevious;

  @override
  State<M3PlayerCover> createState() => _M3PlayerCoverState();
}

class _M3PlayerCoverState extends State<M3PlayerCover>
    with SingleTickerProviderStateMixin {
  /// A swipe this long commits; a shorter one only if it was flicked.
  static const double _commitDistance = 72;
  static const double _flickDistance = 16;
  static const double _flickVelocity = 700;

  late final M3Spring _drag = M3Spring(vsync: this, tolerance: M3Spring.pixels);

  /// How far the finger has gone, before resistance.
  double _pull = 0;

  /// The system took the finger away, which the drag reports as its end.
  bool _lost = false;

  /// Embedded covers of files on the phone, read once.
  final Map<String, Uint8List?> _local = {};

  late Track _shown = widget.track;

  /// The song whose picture was waited for, under the one before it.
  String? _waited;

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  bool get _rtl => Directionality.of(context) == TextDirection.rtl;

  bool _isNext(double pull) => _rtl ? pull > 0 : pull < 0;

  double _resisted(double pull) =>
      pull.sign * widget.side * (1 - 1 / (pull.abs() * 0.9 / widget.side + 1));

  void _dragStart(DragStartDetails details) {
    _lost = false;
    // Picks up a cover still on its way home where it is.
    final at = _drag.value;
    final share = (at.abs() / widget.side).clamp(0.0, 0.9);
    _pull = at.sign * widget.side / 0.9 * (1 / (1 - share) - 1);
    _drag.jumpTo(at);
  }

  void _dragUpdate(DragUpdateDetails details) {
    _pull += details.primaryDelta!;
    _drag.jumpTo(_resisted(_pull));
  }

  void _dragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final pull = _pull;
    _pull = 0;
    final commit = !_lost &&
        (pull.abs() >= _commitDistance ||
            (pull.abs() >= _flickDistance &&
                velocity.abs() >= _flickVelocity &&
                velocity.sign == pull.sign));
    if (commit) {
      M3Haptics.commit();
      _isNext(pull) ? widget.onNext() : widget.onPrevious();
    }
    _home(velocity * 0.6);
  }

  void _home([double velocity = 0]) {
    final motion = M3Motion.of(context);
    if (motion.reduced) {
      _drag.jumpTo(0);
    } else {
      _drag.animateTo(0, motion.spatialDefault, velocity: velocity);
    }
  }

  /// Covers kept on the phone, looked for once: the flight asks every frame.
  final Map<String, File?> _files = {};

  File? _file(Track track) {
    final art = ImageQualityUtils.getHighResArtwork(track.albumArtUrl);
    if (art.isEmpty || art.contains('://')) return null;
    return _files.putIfAbsent(art, () {
      final file = File(art);
      return file.existsSync() ? file : null;
    });
  }

  /// The embedded cover, if this file has no other; asks for it once.
  Uint8List? _embedded(Track track) {
    if (track.source != 'local' || track.albumArtUrl.isNotEmpty) return null;
    final path = track.previewUrl.isNotEmpty ? track.previewUrl : track.id;
    if (_local.containsKey(path)) return _local[path];
    _local[path] = null;
    widget.provider.localArtwork(path, size: AppImageCache.heroMemCache).then(
        (bytes) {
      if (mounted && bytes != null && bytes.isNotEmpty) {
        setState(() => _local[path] = bytes);
      }
    }, onError: (Object _) {});
    return null;
  }

  static String _identity(Track track) =>
      track.albumArtUrl.isEmpty ? track.id : track.albumArtUrl;

  /// What [_image] draws [track] through, best first: the same providers as the
  /// glass player's, so one decode serves both and the flight.
  List<ImageProvider> _providers(Track track) {
    ImageProvider resized(ImageProvider p) =>
        ResizeImage.resizeIfNeeded(AppImageCache.heroMemCache, null, p);
    final file = _file(track);
    if (file != null) return [resized(FileImage(file))];
    final bytes = _embedded(track);
    if (bytes != null) return [resized(MemoryImage(bytes))];
    return [
      for (final url in ImageQualityUtils.candidates(track.albumArtUrl))
        if (url.contains('://'))
          FallbackNetworkImage.providerFor(url,
              memCacheWidth: AppImageCache.heroMemCache),
    ];
  }

  Widget _image(Track track, [int skip = 0]) {
    const size = AppImageCache.heroMemCache;
    const placeholder = _Placeholder();
    final file = _file(track);
    if (file != null) {
      return Image.file(file,
          fit: BoxFit.cover,
          cacheWidth: size,
          gaplessPlayback: true,
          excludeFromSemantics: true);
    }
    final bytes = _embedded(track);
    if (bytes != null) {
      return Image.memory(bytes,
          fit: BoxFit.cover,
          cacheWidth: size,
          gaplessPlayback: true,
          excludeFromSemantics: true);
    }
    final urls = ImageQualityUtils.candidates(track.albumArtUrl)
        .where((u) => u.contains('://'));
    if (urls.isEmpty) return placeholder;
    return FallbackNetworkImage(
      urls: urls.skip(skip).toList(),
      fit: BoxFit.cover,
      memCacheWidth: size,
      fadeInDuration: M3Motion.pictureIn,
      placeholder: placeholder,
    );
  }

  Widget _cut(Widget child) => AnimatedBuilder(
        animation: widget.shaping,
        child: RepaintBoundary(child: child),
        builder: (context, child) => ClipRRect(
          borderRadius: BorderRadius.circular(widget.corner()),
          child: child,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final provider = widget.provider;
    final handedOver = provider.sessionHandover.value?.toId == track.id;

    final hold = ArtHold<Track>(
      value: track,
      identity: _identity(track),
      providers: _providers,
      builder: (context, shown, skip) {
        _shown = shown;
        if (shown.id != track.id) _waited = track.id;
        // After a handoff the old cover is MixOutgoingArt's to take away: a
        // picture already there is simply under it, one that came late crosses.
        final late = _waited == shown.id;
        return M3Swap(
          identity: shown.id,
          from: handedOver ? Offset.zero : Offset(widget.from, 0),
          animate: handedOver ? late : !widget.compact,
          child: _cut(Stack(
            fit: StackFit.expand,
            children: [
              _image(shown, skip),
              MixOutgoingArt(
                state: provider.transitionState,
                trackFor: provider.windowedTrack,
                buildArt: _image,
                crossMs: M3Motion.mixCoverMs,
                curve: M3Motion.mixCover,
              ),
              if (widget.canvas && shown.id == track.id)
                Positioned.fill(
                  child: InPlaceCanvasPlayer(
                      track: track, isPlaying: widget.playing),
                ),
            ],
          )),
        );
      },
    );

    final art = ArtAhead<NextSong>(
      next: provider.nextSong,
      identity: (next) => _identity(next.track),
      providers: (next) => _providers(next.track),
      child: hold,
    );

    final swipes = !widget.compact;
    return Semantics(
      container: true,
      button: true,
      image: true,
      label: widget.compact ? 'Cover, back to song' : 'Cover, show lyrics',
      onTap: widget.onTap,
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Next'): widget.onNext,
        const CustomSemanticsAction(label: 'Previous'): widget.onPrevious,
      },
      child: Listener(
        onPointerCancel: (_) => _lost = true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: widget.onTap,
          onHorizontalDragStart: swipes ? _dragStart : null,
          onHorizontalDragUpdate: swipes ? _dragUpdate : null,
          onHorizontalDragEnd: swipes ? _dragEnd : null,
          onHorizontalDragCancel: swipes
              ? () {
                  _pull = 0;
                  _home();
                }
              : null,
          child: AnimatedBuilder(
            animation: _drag,
            builder: (context, child) => Transform.translate(
                offset: Offset(_drag.value, 0), child: child),
            child: AnimatedBuilder(
              animation: widget.shaping,
              child: art,
              builder: (context, child) => M3FlightAnchor(
                end: M3FlightEnd.player,
                part: M3FlightPart.cover,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                      math.max(0, widget.corner() * widget.scale())),
                ),
                copy: (context) => _image(_shown),
                child: child!,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: LayoutBuilder(
        builder: (context, box) => Center(
          child: Icon(
            Icons.music_note_rounded,
            size: math.min(96, box.biggest.shortestSide * 0.4),
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
