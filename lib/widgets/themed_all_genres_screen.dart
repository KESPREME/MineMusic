import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/theme_provider.dart';
import '../screens/all_genres_screen.dart';
import '../m3/pages/home/m3_genres_page.dart';

class ThemedAllGenresScreen extends StatelessWidget {
  const ThemedAllGenresScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final themeProvider = Provider.of<ThemeProvider>(context);
    return themeProvider.isMaterialYou
        ? const M3GenresPage()
        : const AllGenresScreen();
  }
}

