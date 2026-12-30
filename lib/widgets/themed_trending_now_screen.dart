import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/trending_now_screen.dart';
import '../m3/pages/home/m3_trending_page.dart';

class ThemedTrendingNowScreen extends StatelessWidget {
  const ThemedTrendingNowScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? const M3TrendingPage()
        : const TrendingNowScreen();
  }
}

