import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/playlist_import_screen.dart';
import '../m3/pages/library/m3_import_page.dart';

class ThemedPlaylistImportScreen extends StatelessWidget {
  const ThemedPlaylistImportScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? const M3ImportPage()
        : const PlaylistImportScreen();
  }
}

