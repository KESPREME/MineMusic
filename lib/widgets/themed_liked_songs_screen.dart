import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/liked_songs_screen.dart';
import '../m3/pages/detail/m3_liked_page.dart';

class ThemedLikedSongsScreen extends StatelessWidget {
  const ThemedLikedSongsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? const M3LikedSongsPage()
        : const LikedSongsScreen();
  }
}

