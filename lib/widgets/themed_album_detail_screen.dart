import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../models/track.dart';
import '../screens/album_detail_screen.dart';
import '../m3/pages/detail/m3_album_page.dart';

class ThemedAlbumDetailScreen extends StatelessWidget {
  final String albumId;
  final String albumName;
  final String? artistName;
  final String? albumImage;
  final List<Track>? cachedTracks;
  final bool searchByName;

  const ThemedAlbumDetailScreen({
    super.key,
    required this.albumId,
    required this.albumName,
    this.artistName,
    this.albumImage,
    this.cachedTracks,
    this.searchByName = false,
  });

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? M3AlbumPage(
            albumId: albumId,
            albumName: albumName,
            artistName: artistName,
            albumImage: albumImage,
            cachedTracks: cachedTracks,
          )
        : AlbumDetailScreen(
            albumId: albumId,
            albumName: albumName,
            artistName: artistName,
            albumImage: albumImage,
            cachedTracks: cachedTracks,
            searchByName: searchByName,
          );
  }
}
