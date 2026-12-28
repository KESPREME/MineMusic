// lib/screens/settings/search_results.dart
//
// What a search shows on the first page: the matching settings themselves,
// working, under the name of the page each one lives on.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../widgets/settings/setting_anchor.dart';
import '../../widgets/settings/settings_rows.dart';
import '../../widgets/settings/settings_search.dart';
import '../../widgets/settings/settings_style.dart';
import 'settings_registry.dart';
import 'settings_sub_page.dart';

class SettingsSearchResults extends StatelessWidget {
  const SettingsSearchResults({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final index = SettingsSearchIndex(query)..registerAll(settingsRegistry);
    final pages = <SettingsPageId, List<SettingItem>>{};
    for (final item in settingsRegistry) {
      // `visible` reads providers, so it is asked for every item on every
      // build, not only for the ones that match.
      final shown = item.visible?.call(context) ?? true;
      if (shown && index.matches(item.id)) {
        (pages[item.page] ??= []).add(item);
      }
    }
    if (pages.isEmpty) return SettingsSearchEmpty(query: index.needle);

    void jump(SettingItem item) {
      FocusManager.instance.primaryFocus?.unfocus();
      HapticFeedback.lightImpact();
      SettingsSubPage.open(context, item.page, highlight: item.id);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final MapEntry(key: page, value: items) in pages.entries) ...[
          _Caption(
            key: ValueKey('caption_${page.name}'),
            title: page.title,
            onTap:
                page == SettingsPageId.root ? null : () => jump(items.first),
          ),
          SettingsGroup(
            key: ValueKey('results_${page.name}'),
            children: [
              for (final item in items)
                SettingAnchor(
                  id: item.id,
                  // A row that leads somewhere goes to its place on its page;
                  // the first page's rows open what they name.
                  child: item.inline || page == SettingsPageId.root
                      ? item.builder()
                      : SettingsRedirect(
                          open: () => jump(item),
                          child: item.builder(),
                        ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Caption extends StatelessWidget {
  const _Caption({super.key, required this.title, required this.onTap});

  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final line = Padding(
      padding: const EdgeInsets.fromLTRB(36, 8, 20, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            Flexible(child: Text(title, style: SettingsStyle.caption())),
            if (onTap != null)
              const Icon(Icons.chevron_right_rounded,
                  size: 18, color: SettingsStyle.secondary),
          ],
        ),
      ),
    );
    if (onTap == null) {
      return Semantics(header: true, child: line);
    }
    return Semantics(
      container: true,
      button: true,
      header: true,
      label: 'Open $title',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: line,
      ),
    );
  }
}
