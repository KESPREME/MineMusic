// lib/screens/settings/settings_sub_page.dart
//
// One Settings page, built from the registry: the picture of what it changes,
// then its rows in their groups.

import 'package:flutter/material.dart';

import '../../widgets/settings/artwork_sample.dart';
import '../../widgets/settings/items/lock_screen_items.dart';
import '../../widgets/settings/look_miniature.dart';
import '../../widgets/settings/lyric_sample.dart';
import '../../widgets/settings/setting_anchor.dart';
import '../../widgets/settings/settings_rows.dart';
import '../../widgets/settings/settings_scaffold.dart';
import '../../widgets/settings/storage_card.dart';
import 'about_header.dart';
import '../../widgets/themed_settings_screen.dart';
import 'settings_registry.dart';

class SettingsSubPage extends StatelessWidget {
  const SettingsSubPage({super.key, required this.page, this.highlight});

  final SettingsPageId page;

  /// The setting to scroll to and mark, when a search result led here.
  final String? highlight;

  static Future<void> open(
    BuildContext context,
    SettingsPageId page, {
    String? highlight,
  }) =>
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          // Appearance can change the theme under this very page.
          builder: (_) =>
              ThemedSettingsSubPage(page: page, highlight: highlight),
        ),
      );

  static const double _previewHeight = 168;

  @override
  Widget build(BuildContext context) {
    final groups = <int, List<SettingItem>>{};
    for (final item in settingsRegistry) {
      if (item.page != page) continue;
      if (item.visible != null && !item.visible!(context)) continue;
      (groups[item.group] ??= []).add(item);
    }
    final Widget? picture = switch (page) {
      SettingsPageId.lyrics => const LyricSample(),
      SettingsPageId.artwork => const ArtworkSample(),
      SettingsPageId.storage => const StorageCard(),
      SettingsPageId.about => const AboutHeader(),
      _ => null,
    };
    final preview = page == SettingsPageId.appearance;

    return SettingsPageScaffold(
      title: page.title,
      pinned: preview
          ? const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: LookMiniature(height: _previewHeight),
            )
          : null,
      pinnedHeight: preview ? _previewHeight + 16 : 0,
      children: [
        if (picture != null) picture,
        for (final (i, rows) in groups.values.indexed) ...[
          if (i > 0) const SizedBox(height: 14),
          SettingsGroup(
            key: ValueKey('group_${rows.first.group}'),
            children: [
              for (final item in rows)
                SettingAnchor(
                  id: item.id,
                  marked: item.id == highlight,
                  child: item.builder(),
                ),
            ],
          ),
        ],
        if (page == SettingsPageId.lockScreen) const LockScreenHint(),
      ],
    );
  }
}
