import 'package:flutter/material.dart';

import '../../models/track.dart';
import '../../widgets/song_sheet_plan.dart';
import 'm3_add_to_playlist_sheet.dart';
import 'm3_lyrics_source_sheet.dart';
import 'm3_output_sheet.dart';
import 'm3_sleep_timer_sheet.dart';
import 'm3_song_menu_sheet.dart';

export 'm3_song_menu_sheet.dart' show M3SongMenu;

/// What can be done with a song. [onDislike] adds "Not interested".
Future<void> showM3SongSheet(
  BuildContext context, {
  required Track track,
  String? playlistId,
  bool inQueue = false,
  bool recentlyPlayed = false,
  SongSheetOrigin origin = SongSheetOrigin.auto,
  VoidCallback? onDislike,
  VoidCallback? onRemoveFromQueue,
}) =>
    openM3SongMenu(
      context,
      track: track,
      playlistId: playlistId,
      inQueue: inQueue,
      recentlyPlayed: recentlyPlayed,
      origin: origin,
      onDislike: onDislike,
      onRemoveFromQueue: onRemoveFromQueue,
    );

/// When to stop playing.
Future<void> showM3SleepTimerSheet(BuildContext context) =>
    openM3SleepTimer(context);

/// Where the sound comes out, and how loud.
Future<void> showM3OutputSheet(BuildContext context) => openM3Output(context);

/// Which source the words come from.
Future<void> showM3LyricsSourceSheet(BuildContext context) =>
    openM3LyricsSource(context);

/// Which playlists [tracks] go in.
Future<bool> showM3AddToPlaylistSheet(
        BuildContext context, List<Track> tracks) =>
    openM3AddToPlaylist(context, tracks);
