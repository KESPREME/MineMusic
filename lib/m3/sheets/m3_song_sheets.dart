import 'package:flutter/material.dart';

import '../../models/track.dart';
import '../../widgets/song_sheet_plan.dart';
import '../../widgets/themed_options_sheet.dart';

/// What can be done with a song.
Future<void> showM3SongSheet(
  BuildContext context, {
  required Track track,
  String? playlistId,
  bool inQueue = false,
  bool recentlyPlayed = false,
  SongSheetOrigin origin = SongSheetOrigin.auto,
}) =>
    ThemedOptionsSheet.show(
      context,
      track: track,
      playlistId: playlistId,
      isInQueueContext: inQueue,
      isRecentlyPlayedContext: recentlyPlayed,
      origin: origin,
    );

/// When to stop playing.
Future<void> showM3SleepTimerSheet(BuildContext context) async {}

/// Where the sound comes out, and how loud.
Future<void> showM3OutputSheet(BuildContext context) async {}

/// Which source the words come from.
Future<void> showM3LyricsSourceSheet(BuildContext context) async {}
