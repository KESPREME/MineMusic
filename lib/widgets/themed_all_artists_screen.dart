import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/all_artists_screen.dart';
import '../m3/pages/home/m3_artists_page.dart';

class ThemedAllArtistsScreen extends StatelessWidget {
  const ThemedAllArtistsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? const M3ArtistsPage()
        : const AllArtistsScreen();
  }
}

