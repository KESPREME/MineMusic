import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../models/track.dart';
import '../screens/playlist_detail_screen.dart';
import '../m3/pages/detail/m3_album_page.dart';
import '../m3/pages/detail/m3_own_playlist_page.dart';
import '../m3/pages/detail/m3_playlist_page.dart';
import '../providers/music_provider.dart';

import '../screens/album_detail_screen.dart';

class ThemedPlaylistDetailScreen extends StatelessWidget {
  final String playlistId;
  final String playlistName;
  final String? playlistImage;
  final List<Track>? cachedTracks;
  final bool searchAlbumByName;
  final String? artistNameHint;

  const ThemedPlaylistDetailScreen({
    required this.playlistId,
    required this.playlistName,
    this.playlistImage,
    this.cachedTracks,
    this.searchAlbumByName = false,
    this.artistNameHint,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    final isAlbum = searchAlbumByName ||
        playlistId.startsWith('MPREb_') ||
        playlistId.startsWith('OLAK');

    if (themeProvider.isMaterialYou) {
      if (isAlbum) {
        return M3AlbumPage(
          albumId: playlistId,
          albumName: playlistName,
          artistName: artistNameHint,
          albumImage: playlistImage,
          cachedTracks: cachedTracks,
        );
      }
      // One of the listener's own is read live, so that edits show.
      if (context.read<MusicProvider>().playlistById(playlistId) != null) {
        return M3OwnPlaylistPage(playlistId: playlistId);
      }
      return M3PlaylistPage(
        playlistId: playlistId,
        playlistName: playlistName,
        playlistImage: playlistImage,
        cachedTracks: cachedTracks,
        curatorHint: artistNameHint,
      );
    }

    if (isAlbum) {
      return AlbumDetailScreen(
        albumId: playlistId,
        albumName: playlistName,
        artistName: artistNameHint,
        albumImage: playlistImage,
        cachedTracks: cachedTracks,
        searchByName: searchAlbumByName,
      );
    }

    return PlaylistDetailScreen(
      playlistId: playlistId,
      playlistName: playlistName,
      playlistImage: playlistImage,
      cachedTracks: cachedTracks,
      searchAlbumByName: searchAlbumByName,
      artistNameHint: artistNameHint,
    );
  }
}

