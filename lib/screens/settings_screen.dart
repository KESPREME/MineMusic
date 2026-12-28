// lib/screens/settings_screen.dart
//
// Settings: a short first page where the settings that have a shape are drawn
// as what they do (the look, the equalizer, the transitions), and a list of
// focused pages for the rest. Search shows the matching settings themselves.
//
// Every setting is an object in screens/settings/settings_registry.dart; the
// pages and search are both built from those.
//
// The page rebuilds only when something it shows changes: each part selects
// its own values, so player ticks never reach it.

import 'package:flutter/material.dart';

import '../widgets/settings/identity_row.dart';
import '../widgets/settings/root_tiles.dart';
import '../widgets/settings/setting_anchor.dart';
import '../widgets/settings/settings_scaffold.dart';
import '../widgets/settings/settings_search.dart';
import '../widgets/settings/update_notice.dart';
import '../widgets/update/update_actions.dart';
import 'settings/root_sections.dart';
import 'settings/search_results.dart';
import 'settings/settings_registry.dart';

export 'settings/settings_registry.dart'
    show SettingItem, SettingsPageId, settingsRegistry;
export 'settings/settings_sub_page.dart' show SettingsSubPage;

/// Keywords for every setting: the registry itself, so a test that reads it
/// reads what the screen searches.
List<SettingsEntry> get settingsSearchEntries => settingsRegistry;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final updates = maybeUpdateService(context);
    final searching = _query.trim().isNotEmpty;

    return SettingsPageScaffold(
      root: true,
      title: 'Settings',
      children: [
        KeyedSubtree(
          key: const ValueKey('settings_search'),
          child: SettingsSearchField(
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        if (searching)
          SettingsSearchResults(
              key: const ValueKey('settings_results'), query: _query)
        else ...[
          const SizedBox(height: 12),
          SettingAnchor(id: 'account', child: const IdentityRow()),
          if (updates != null)
            UpdateNotice(key: const ValueKey('update'), service: updates),
          const SizedBox(height: 10),
          const LookHero(key: ValueKey('look')),
          const SizedBox(height: 12),
          SettingsTilePair(
            key: const ValueKey('tiles'),
            first: SettingAnchor(id: 'quick.eq', child: const EqualizerTile()),
            second: SettingAnchor(
                id: 'playback.transitions', child: const TransitionsTile()),
          ),
          const SizedBox(height: 20),
          const SettingsPageList(key: ValueKey('pages')),
          const SizedBox(height: 28),
          const SettingsFooter(),
        ],
      ],
    );
  }
}
