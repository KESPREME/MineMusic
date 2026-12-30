import 'package:flutter/material.dart';
import '../screens/settings_screen.dart';

/// Themed Settings Screen Wrapper
/// One screen for both themes: every setting comes from the registry.
class ThemedSettingsScreen extends StatelessWidget {
  const ThemedSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const SettingsScreen();
  }
}

