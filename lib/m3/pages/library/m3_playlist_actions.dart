import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/playlist.dart';
import '../../../models/track.dart';
import '../../../providers/music_provider.dart';
import '../../../services/innertube/library_playlists_parser.dart';
import '../../../widgets/download_message.dart';
import '../../../widgets/playlist/playlist_cover.dart';
import '../../../widgets/playlist/playlist_options_sheet.dart'
    show playUserPlaylist, playlistSongsText;
import '../../../widgets/themed_playlist_detail_screen.dart';
import '../../../presentation/home/home_collections.dart'
    show loadCollectionTracks;
import '../../sheets/m3_sheet_parts.dart';
import '../../tokens/m3_corners.dart';
import '../detail/m3_playlist_sheets.dart';
import 'm3_collection_sheet.dart';
import 'm3_library_parts.dart';

/// The page of one of the listener's playlists, as it is now.
Widget m3PlaylistPage(Playlist p) => ThemedPlaylistDetailScreen(
      playlistId: p.id,
      playlistName: p.name,
      playlistImage: p.imageUrl,
      cachedTracks: p.tracks,
    );

Widget m3YouTubePlaylistPage(YouTubeLibraryPlaylist y) =>
    ThemedPlaylistDetailScreen(
      playlistId: y.browseId,
      playlistName: y.title,
      playlistImage: y.thumbnailUrl.isEmpty ? null : y.thumbnailUrl,
    );

/// A playlist's picture, filling its square.
Widget m3PlaylistArt(Playlist p) => LayoutBuilder(
      builder: (context, box) => PlaylistCover(
          playlist: p,
          size: box.hasBoundedWidth ? box.biggest.shortestSide : 48,
          radius: 0),
    );

void m3DeletePlaylist(BuildContext context, Playlist p) {
  final music = context.read<MusicProvider>();
  final removed = music.deletePlaylistWithUndo(p.id);
  if (removed == null) return;
  m3Teller(context)('Deleted ${p.name}',
      onUndo: () => music.restorePlaylist(removed));
}

/// The menu of one of the listener's playlists.
Future<void> showM3PlaylistMenu(BuildContext context, Playlist playlist) {
  final music = context.read<MusicProvider>();
  List<Track> current() => List<Track>.of(
      music.playlistById(playlist.id)?.tracks ?? playlist.tracks);
  return showM3CollectionSheet(
    context,
    title: playlist.name,
    subtitle: 'Playlist, ${playlistSongsText(playlist)}',
    cover: ClipRRect(
      borderRadius: BorderRadius.circular(M3Corners.medium),
      child: m3PlaylistArt(playlist),
    ),
    emptyMessage: 'This playlist is empty. Add songs to it first.',
    loadTracks: () async => current(),
    play: (mp, tracks) => playUserPlaylist(mp, playlist, tracks),
    extraRows: [
      M3CollectionRow(
        icon: playlist.pinned
            ? Icons.push_pin_outlined
            : Icons.push_pin_rounded,
        label: playlist.pinned ? 'Unpin' : 'Pin to top',
        onTap: (c) async =>
            c.music.setPlaylistPinned(playlist.id, !playlist.pinned),
      ),
      M3CollectionRow.over(
        icon: Icons.edit_rounded,
        label: 'Edit details',
        over: (c) async {
          final live = c.music.playlistById(playlist.id);
          if (live == null || !c.host.mounted) return false;
          return await showM3PlaylistEditSheet(c.host, existing: live) != null;
        },
      ),
    ],
    dangerRows: [
      M3CollectionRow(
        icon: Icons.delete_outline_rounded,
        label: 'Delete playlist',
        danger: true,
        onTap: (c) async {
          if (c.host.mounted) m3DeletePlaylist(c.host, playlist);
        },
      ),
    ],
  );
}

/// The menu of a playlist from the signed-in YouTube Music account.
Future<void> showM3YouTubeMenu(
    BuildContext context, YouTubeLibraryPlaylist y) {
  final music = context.read<MusicProvider>();
  return showM3CollectionSheet(
    context,
    title: y.title,
    subtitle: 'Playlist from YouTube Music',
    collectionId: y.browseId,
    cover: m3MenuCover(y.thumbnailUrl, icon: Icons.queue_music_rounded),
    loadTracks: () => loadCollectionTracks(music, y.browseId),
    play: (mp, tracks) => mp.playTrack(tracks.first,
        playlistTracks: tracks, playlistId: y.browseId),
    extraRows: [
      M3CollectionRow(
        icon: Icons.library_add_rounded,
        label: 'Save a copy to your playlists',
        onTap: (c) async {
          if (!c.host.mounted) return;
          final tell = m3Teller(c.host);
          tell('Copying ${y.title}');
          final made = await c.music.saveYouTubePlaylistCopy(y);
          tell(made == null
              ? 'Could not copy ${y.title}'
              : 'Saved a copy, ${m3Count(made.tracks.length)}');
        },
      ),
    ],
  );
}

/// Songs of a playlist that are not on the phone yet, asked for.
void m3DownloadPlaylist(BuildContext context, Playlist p) {
  final music = context.read<MusicProvider>();
  final todo = music.notYetDownloaded(p.tracks);
  m3Teller(context)(downloadMessage(p.tracks, todo));
  if (todo.isNotEmpty) unawaited(music.downloadTracks(todo));
}
