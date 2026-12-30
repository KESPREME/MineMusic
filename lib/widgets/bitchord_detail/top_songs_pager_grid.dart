import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../jelly_icon_button.dart';
import '../../theme/app_font.dart';

import '../../design/tokens/motion.dart';
import '../../models/track.dart';
import '../../providers/music_provider.dart' show MusicProvider;
import '../../utils/app_image_cache.dart';
import '../../utils/artwork_palette_resolver.dart';
import '../animated_equalizer_icon.dart';
import '../fallback_network_image.dart';
import '../themed_options_sheet.dart';
import '../song_sheet_plan.dart';
import 'bitchord_explicit_badge.dart';
import '../art_placeholder.dart';

/// Multi-column horizontal pager grid for artist Top Songs matching BitChord and Screenshot 7.
///
/// 4 songs per column, up to 20 songs, horizontally scrollable so browsing top songs
/// does not push the discography carousels off screen. A swipe settles on a column.
///
/// Each row follows the player for itself, so a change of track rebuilds the row
/// it leaves and the row it reaches, and nothing else. [currentTrack] and
/// [isPlaying] are only read where there is no [MusicProvider] above.
class TopSongsPagerGrid extends StatefulWidget {
  final List<Track> songs;
  final Function(List<Track> queue, int index) onSongTap;
  final Track? currentTrack;
  final bool isPlaying;
  final Color accentColor;
  final ArtworkPalette? palette;

  const TopSongsPagerGrid({
    super.key,
    required this.songs,
    required this.onSongTap,
    this.currentTrack,
    this.isPlaying = false,
    required this.accentColor,
    this.palette,
  });

  @override
  State<TopSongsPagerGrid> createState() => _TopSongsPagerGridState();
}

class _TopSongsPagerGridState extends State<TopSongsPagerGrid> {
  static const int _rows = 4;
  static const double _rowHeight = 60;
  static const double _columnGap = 12;

  /// The pager as last built. Kept while the songs stay the same: a parent that
  /// rebuilds on every track change then costs nothing here.
  Widget? _pager;
  bool _live = false;

  static List<Track> _top(List<Track> songs) => songs.take(20).toList();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pager = null;
  }

  @override
  void didUpdateWidget(TopSongsPagerGrid old) {
    super.didUpdateWidget(old);
    if (!listEquals(_top(old.songs), _top(widget.songs)) ||
        old.accentColor != widget.accentColor ||
        (!_live && (old.currentTrack != widget.currentTrack || old.isPlaying != widget.isPlaying))) {
      _pager = null;
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    _pager = null;
  }

  Widget _buildPager(List<Track> top) {
    final columnWidth = MediaQuery.sizeOf(context).width * 0.88;
    final extent = columnWidth + _columnGap;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 10.0),
          child: Text(
            'Top songs',
            style: AppFont.style(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        SizedBox(
          height: _rows * _rowHeight,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            physics: _ColumnSnap(extent, parent: const ClampingScrollPhysics()),
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            itemExtent: extent,
            itemCount: (top.length / _rows).ceil(),
            itemBuilder: (context, column) => Padding(
              padding: const EdgeInsets.only(right: _columnGap),
              child: Column(
                children: [
                  for (var i = column * _rows; i < math.min(top.length, (column + 1) * _rows); i++)
                    SizedBox(
                      height: _rowHeight,
                      child: _SongRow(
                        song: top[i],
                        accentColor: widget.accentColor,
                        live: _live,
                        currentTrack: widget.currentTrack,
                        isPlaying: widget.isPlaying,
                        // By position: a song listed twice is two rows.
                        onTap: () => widget.onSongTap(List.of(top), i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.songs.isEmpty) return const SizedBox.shrink();
    _live = Provider.of<MusicProvider?>(context, listen: false) != null;
    return _pager ??= _buildPager(_top(widget.songs));
  }
}

/// Settles on a column, and never goes past it.
class _ColumnSnap extends ScrollPhysics {
  const _ColumnSnap(this.extent, {super.parent});

  final double extent;

  @override
  _ColumnSnap applyTo(ScrollPhysics? ancestor) => _ColumnSnap(extent, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    // Past an end: the parent brings it back.
    if ((velocity <= 0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    var column = position.pixels / extent;
    if (velocity > tolerance.velocity) {
      column += 0.5;
    } else if (velocity < -tolerance.velocity) {
      column -= 0.5;
    }
    final target = (column.roundToDouble() * extent)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    final distance = target - position.pixels;
    if (distance.abs() < tolerance.distance) return null;
    // A critically damped spring passes its target only when thrown at it
    // faster than it can stop: cap the throw there.
    final limit = math.sqrt(Motion.panelSpring.stiffness / Motion.panelSpring.mass) * distance.abs();
    return ScrollSpringSimulation(
      Motion.panelSpring,
      position.pixels,
      target,
      velocity.clamp(-limit, limit),
      tolerance: tolerance,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}

class _SongRow extends StatelessWidget {
  const _SongRow({
    required this.song,
    required this.accentColor,
    required this.live,
    required this.currentTrack,
    required this.isPlaying,
    required this.onTap,
  });

  final Track song;
  final Color accentColor;

  /// Follow the player; otherwise show [currentTrack] and [isPlaying].
  final bool live;
  final Track? currentTrack;
  final bool isPlaying;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (!live) return _body(context, song.isSameTrackAs(currentTrack), isPlaying);
    return Selector<MusicProvider, ({bool current, bool playing})>(
      selector: (_, mp) {
        final current = song.isSameTrackAs(mp.currentTrack);
        return (current: current, playing: current && mp.isPlaying);
      },
      builder: (context, state, _) => _body(context, state.current, state.playing),
    );
  }

  void _showOptions(BuildContext context) =>
      ThemedOptionsSheet.show(context, origin: SongSheetOrigin.artist, track: song);

  Widget _body(BuildContext context, bool isCurrent, bool playing) {
    // Its own Material: ink on the page's would be painted under the artwork
    // wash and the row's tint.
    return Material(
      color: isCurrent ? accentColor.withValues(alpha: 0.12) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        onLongPress: () => _showOptions(context),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 5.0),
          child: Row(
            children: [
              // 48x48 Squircle artwork thumbnail
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (song.albumArt.isEmpty)
                        const ArtPlaceholder()
                      else
                        Image(
                          image: FallbackNetworkImage.providerFor(song.albumArt,
                              memCacheWidth: AppImageCache.thumbnailMemCache),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          frameBuilder: fadeInFrame,
                          errorBuilder: (_, __, ___) => const ArtPlaceholder(),
                        ),
                      if (isCurrent)
                        Container(
                          color: Colors.black.withValues(alpha: 0.45),
                          child: Center(
                            child: playing
                                ? AnimatedEqualizerIcon(
                                    isPlaying: true,
                                    color: accentColor,
                                    size: 18,
                                  )
                                : Icon(
                                    Icons.play_arrow_rounded,
                                    color: accentColor,
                                    size: 20,
                                  ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              // Title & Artist
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (song.isExplicit) ...[
                          const BitchordExplicitBadge(),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            song.trackName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppFont.style(
                              color: isCurrent ? accentColor : Colors.white,
                              fontSize: 15,
                              fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.artistName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppFont.style(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              // More ⋮ button
              JellyIconButton(
                icon: Icon(
                  Icons.more_vert_rounded,
                  color: Colors.white.withValues(alpha: 0.5),
                  size: 20,
                ),
                onPressed: () => _showOptions(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
