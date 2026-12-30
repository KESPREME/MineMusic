import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/user_playlist_screen.dart';
import '../m3/pages/library/m3_playlists_page.dart';

class ThemedUserPlaylistScreen extends StatelessWidget {
  const ThemedUserPlaylistScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? const M3PlaylistsPage()
        : const UserPlaylistScreen();
  }
}

