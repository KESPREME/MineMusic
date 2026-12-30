import 'package:flutter/material.dart';

import '../m3/pages/settings/m3_settings_page.dart';
import '../screens/settings_screen.dart';
import 'themed_extra_screens.dart' show isM3Theme;

/// Themed Settings Screen Wrapper
/// Both themes draw the settings of the one registry.
class ThemedSettingsScreen extends StatelessWidget {
  const ThemedSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      isM3Theme(context) ? const M3SettingsPage() : const SettingsScreen();
}

/// A settings page. It follows the theme, which Appearance can switch while
/// the page is open.
class ThemedSettingsSubPage extends StatelessWidget {
  const ThemedSettingsSubPage({super.key, required this.page, this.highlight});

  final SettingsPageId page;
  final String? highlight;

  @override
  Widget build(BuildContext context) => isM3Theme(context)
      ? M3SettingsSubPage(page: page, highlight: highlight)
      : SettingsSubPage(page: page, highlight: highlight);
}
