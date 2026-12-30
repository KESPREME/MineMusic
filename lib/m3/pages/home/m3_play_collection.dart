import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../sheets/m3_sheet_parts.dart';

/// Fetches the songs and starts them; says so when there are none.
Future<void> m3PlayCollection(
  BuildContext context, {
  required String title,
  required Future<List<Track>> Function() load,
  Future<void> Function(MusicProvider music, List<Track> tracks)? play,
  String? emptyMessage,
}) async {
  final music = context.read<MusicProvider>();
  final tell = m3Teller(context);
  List<Track> tracks;
  try {
    tracks = await load();
  } catch (_) {
    tracks = const [];
  }
  if (tracks.isEmpty) {
    tell(emptyMessage ?? 'Couldn\'t load "$title"');
    return;
  }
  if (play != null) {
    await play(music, tracks);
  } else {
    await music.playTrackList(tracks,
        initialIndex: 0, playlistId: MusicProvider.contextNamed(title));
  }
}
