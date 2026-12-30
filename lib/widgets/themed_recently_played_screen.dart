import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/recently_played_screen.dart';
import '../m3/pages/home/m3_recents_page.dart';

class ThemedRecentlyPlayedScreen extends StatelessWidget {
  const ThemedRecentlyPlayedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? const M3RecentsPage()
        : const RecentlyPlayedScreen();
  }
}

