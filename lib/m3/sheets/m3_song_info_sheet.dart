import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../providers/music_provider.dart';
import '../../utils/audio_facts.dart';
import '../components/m3_shaped_art.dart';
import 'm3_sheet_parts.dart';

/// What is known about a song.
Future<void> openM3SongInfo(BuildContext context, Track track) {
  final music = context.read<MusicProvider>();
  // Search results come without a length; the player knows its own song's.
  final length = track.duration ??
      (track.durationMs != null
          ? Duration(milliseconds: track.durationMs!)
          : music.currentTrack?.id == track.id
              ? music.duration
              : null);
  final quality = music.audioFactsFor(track);
  final facts = [
    ('Album', track.albumName.isNotEmpty ? track.albumName : 'Single'),
    ('Duration', _clock(length)),
    ('Source', _source(track.source)),
    ('Song ID', track.id),
  ];
  return openM3Sheet<void>(
    context,
    label: 'Song info',
    builder: (context, controller) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        M3SheetHeading(
          track.trackName,
          subtitle: track.artistName,
          trailing: M3ShapedArt(
              image: m3CoverProvider(track.albumArtUrl), size: 56),
        ),
        Flexible(
          child: FutureBuilder<AudioFacts?>(
            future: quality,
            builder: (context, known) => M3SheetScroll(
              controller: controller,
              children: [
                M3SheetGroup(children: [
                  for (final (name, value) in [
                    ...facts,
                    // Only what the file or the link itself says.
                    if (known.data != null) ('Quality', known.data!.label),
                  ])
                    M3SheetRow(label: name, subtitle: value),
                ]),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

String _clock(Duration? d) {
  if (d == null || d == Duration.zero) return '--:--';
  return '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
}

String _source(String source) => switch (source) {
      '' => 'Mine Music',
      'local' => 'On this phone',
      'youtube' => 'YouTube',
      _ => source[0].toUpperCase() + source.substring(1),
    };
