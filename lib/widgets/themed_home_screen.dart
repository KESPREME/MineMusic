import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/home_screen.dart';
import '../m3/pages/home/m3_home_page.dart';

/// Theme-aware wrapper for Home Screen
/// Switches between HomeScreen (Glassmorphism) and M3HomePage (Material You)
class ThemedHomeScreen extends StatelessWidget {
  const ThemedHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    
    return themeProvider.isMaterialYou
        ? const M3HomePage()
        : const HomeScreen();
  }
}

