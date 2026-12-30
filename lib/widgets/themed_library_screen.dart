import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/library_screen.dart';
import '../m3/pages/library/m3_library_page.dart';

/// Theme-aware wrapper for Library Screen
/// Switches between LibraryScreen (Glassmorphism) and M3LibraryPage (Material You)
class ThemedLibraryScreen extends StatelessWidget {
  const ThemedLibraryScreen({super.key, this.isActive = true});

  /// Whether the Library tab is the visible tab. Forwarded to the glass
  /// library so its per-pixel Liquid Orb stops ticking while off-screen.
  /// The Material You page does not need it.
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);

    return themeProvider.isMaterialYou
        ? const M3LibraryPage()
        : LibraryScreen(isActive: isActive);
  }
}

