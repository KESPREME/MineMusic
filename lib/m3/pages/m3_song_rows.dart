import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../providers/music_provider.dart';
import '../../widgets/song_sheet_plan.dart';
import '../components/m3_buttons.dart';
import '../components/m3_snack.dart';
import '../components/m3_track_row.dart';
import '../sheets/m3_song_sheets.dart';
import 'm3_page.dart';
import 'm3_song_cover.dart';

/// Songs as a sliver of grouped rows: a tap plays, a hold or the dots open the
/// song's sheet, a swipe queues it. The playing song shows by itself.
class M3SongRows extends StatelessWidget {
  const M3SongRows({
    super.key,
    required this.tracks,
    this.onPlay,
    this.playlistId,
    this.origin = SongSheetOrigin.auto,
    this.subtitle,
    this.leading,
    this.endAction,
    this.selected,
    this.onSelect,
  }) : boxed = false;

  /// The same rows as a box, all of them built: for a few, where a sliver
  /// cannot go.
  const M3SongRows.box({super.key, required this.tracks, this.onPlay})
      : playlistId = null,
        origin = SongSheetOrigin.auto,
        subtitle = null,
        leading = null,
        endAction = null,
        selected = null,
        onSelect = null,
        boxed = true;

  final bool boxed;
  final List<Track> tracks;

  /// Plays the list from this place by itself.
  final ValueChanged<int>? onPlay;
  final String? playlistId;
  final SongSheetOrigin origin;

  /// The artist, unless the page has more to say.
  final String? Function(Track track, int index)? subtitle;

  /// In place of the picture, such as a number on an album.
  final Widget? Function(BuildContext context, Track track, int index)? leading;

  /// Swiping towards the start, such as removing.
  final M3RowAction? Function(Track track, int index)? endAction;

  /// Ids picked out, while picking; null when not.
  final Set<String>? selected;
  final ValueChanged<Track>? onSelect;

  @override
  Widget build(BuildContext context) {
    // Keyed where rows can leave, so that the next one does not take on the
    // swipe of the one gone.
    Widget row(BuildContext context, int i) => _SongRow(this, tracks[i], i,
        key: endAction == null ? null : ValueKey(tracks[i].id));
    const sides = EdgeInsets.symmetric(horizontal: kM3PageSide);
    if (boxed) {
      return Padding(
        padding: sides,
        child: M3RowGroup(children: [
          for (var i = 0; i < tracks.length; i++) row(context, i),
        ]),
      );
    }
    return SliverPadding(
      padding: sides,
      sliver:
          M3RowGroup.sliver(itemCount: tracks.length, itemBuilder: row),
    );
  }
}

class _SongRow extends StatelessWidget {
  const _SongRow(this.list, this.track, this.index, {super.key});

  final M3SongRows list;
  final Track track;
  final int index;

  @override
  Widget build(BuildContext context) {
    final (current, playing) = context.select<MusicProvider, (bool, bool)>((p) {
      final current = p.currentTrack?.id == track.id;
      return (current, current && p.isPlaying);
    });
    final music = context.read<MusicProvider>();
    final picked = list.selected;
    final picking = picked != null;
    void more() => showM3SongSheet(context,
        track: track, playlistId: list.playlistId, origin: list.origin);

    return M3TrackRow(
      title: track.trackName,
      subtitle: list.subtitle?.call(track, index) ?? track.artistName,
      cover: list.leading?.call(context, track, index) ??
          m3SongCover(track),
      coverIsPicture: list.leading == null,
      explicit: track.isExplicit,
      current: current,
      playing: playing,
      selected: picking && picked.contains(track.id),
      onTap: () {
        if (picking) return list.onSelect?.call(track);
        if (current) {
          playing ? music.pauseTrack() : music.resumeTrack();
        } else if (list.onPlay case final play?) {
          play(index);
        } else {
          music.playTrackList(list.tracks,
              initialIndex: index, playlistId: list.playlistId);
        }
      },
      onLongPress:
          list.onSelect == null ? more : () => list.onSelect!(track),
      startAction: picking
          ? null
          : M3RowAction(
              icon: Icons.queue_music_rounded,
              label: 'Add to queue',
              onCommit: () {
                music.addToQueue(track);
                showM3Snack(context,
                    message: 'Added ${track.trackName} to queue');
              },
            ),
      endAction: picking ? null : list.endAction?.call(track, index),
      trailing: picking
          ? null
          : M3IconButton(
              icon: Icons.more_vert_rounded,
              semanticLabel: 'More for ${track.trackName}',
              onPressed: more,
            ),
    );
  }
}
