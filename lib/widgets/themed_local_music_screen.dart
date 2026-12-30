import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/local_music_screen.dart';
import '../m3/pages/library/m3_local_page.dart';

class ThemedLocalMusicScreen extends StatelessWidget {
  const ThemedLocalMusicScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? const M3LocalPage()
        : const LocalMusicScreen();
  }
}

