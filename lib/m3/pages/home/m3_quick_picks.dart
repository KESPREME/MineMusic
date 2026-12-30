import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../components/m3_buttons.dart';
import '../../components/m3_track_row.dart';
import '../../player/m3_queue_rows.dart' show m3QueueCover;
import 'm3_home_items.dart';

/// Height of one row at the reader's text size.
double _rowHeight(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  return math
      .max(64.0, 16 + scaler.scale(24) + scaler.scale(20))
      .ceilToDouble();
}

/// One song of a Home list: a tap plays it in the list, a hold or the dots
/// open its sheet. No swipes, so that the pages can be swiped.
class M3HomeSongRow extends StatelessWidget {
  const M3HomeSongRow({
    super.key,
    required this.track,
    required this.onPlay,
    this.recentlyPlayed = false,
  });

  final Track track;
  final VoidCallback onPlay;
  final bool recentlyPlayed;

  @override
  Widget build(BuildContext context) {
    final (current, playing) = context.select<MusicProvider, (bool, bool)>((p) {
      final current = p.currentTrack?.id == track.id;
      return (current, current && p.isPlaying);
    });
    void more() =>
        m3SongOptions(context, track, recentlyPlayed: recentlyPlayed);
    return M3TrackRow(
      title: track.trackName,
      subtitle: track.artistName,
      cover: m3QueueCover(context, track),
      explicit: track.isExplicit,
      current: current,
      playing: playing,
      onTap: () {
        final music = context.read<MusicProvider>();
        if (current) {
          playing ? music.pauseTrack() : music.resumeTrack();
        } else {
          onPlay();
        }
      },
      onLongPress: more,
      trailing: M3IconButton(
        icon: Icons.more_vert_rounded,
        semanticLabel: 'More for ${track.trackName}',
        onPressed: more,
      ),
    );
  }
}

/// Songs as grouped rows, in pages of four side by side.
class M3SongPages extends StatefulWidget {
  const M3SongPages({
    super.key,
    required this.storageKey,
    required this.tracks,
    required this.onPlay,
    this.recentlyPlayed = false,
  });

  static const int perPage = 4;

  final String storageKey;
  final List<Track> tracks;
  final ValueChanged<Track> onPlay;
  final bool recentlyPlayed;

  @override
  State<M3SongPages> createState() => _M3SongPagesState();
}

class _M3SongPagesState extends State<M3SongPages> {
  final PageController _pages = PageController(viewportFraction: .94);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracks = widget.tracks;
    const per = M3SongPages.perPage;
    final rows = math.min(per, tracks.length);
    final row = _rowHeight(context);
    return SizedBox(
      height: rows * row + math.max(0, rows - 1) * kM3RowGap,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16),
        child: PageView.builder(
          key: PageStorageKey(widget.storageKey),
          controller: _pages,
          padEnds: false,
          itemCount: (tracks.length / per).ceil(),
          itemBuilder: (context, page) => Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Align(
              alignment: Alignment.topCenter,
              child: M3RowGroup(children: [
                for (final t in tracks.skip(page * per).take(per))
                  SizedBox(
                    key: ValueKey(t.id),
                    height: row,
                    child: M3HomeSongRow(
                      track: t,
                      recentlyPlayed: widget.recentlyPlayed,
                      onPlay: () => widget.onPlay(t),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
