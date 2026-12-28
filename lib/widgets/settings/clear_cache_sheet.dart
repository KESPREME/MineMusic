// lib/widgets/settings/clear_cache_sheet.dart
//
// Says exactly what `MusicProvider.clearAllCaches` removes, and what it leaves,
// before it runs; then measures the storage again.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/music_provider.dart';
import '../../theme/glass_theme.dart';
import 'settings_sheet.dart';
import 'settings_style.dart';
import 'storage_card.dart';

const String kClearCacheDeleted =
    'Saved lyrics, and the song lists held in memory. They load again.';
const String kClearCacheKept =
    'Downloads, liked songs, playlists, cached images and streamed audio.';

Future<void> confirmClearCache(BuildContext context) async {
  final music = context.read<MusicProvider>();
  final messenger = ScaffoldMessenger.of(context);
  final yes = await showSettingsSheet<bool>(
    context,
    builder: (sheet) {
      final accent = Theme.of(sheet).colorScheme.primary;
      Widget line(IconData icon, String head, String body) => Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 20, color: SettingsStyle.icon),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(head, style: SettingsStyle.title()),
                        const SizedBox(height: 2),
                        Text(body, style: SettingsStyle.detail()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Clear cache?',
            style: SettingsStyle.title()
                .copyWith(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 16),
          line(Icons.delete_outline_rounded, 'Deleted', kClearCacheDeleted),
          line(Icons.lock_outline_rounded, 'Kept', kClearCacheKept),
          const SizedBox(height: 4),
          FilledButton(
            onPressed: () => Navigator.pop(sheet, true),
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: GlassTheme.onAccent(accent),
              minimumSize: const Size.fromHeight(52),
            ),
            child: Text(
              'Clear cache',
              style: SettingsStyle.title()
                  .copyWith(color: GlassTheme.onAccent(accent)),
            ),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.pop(sheet, false),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
            ),
            child: Text('Cancel', style: SettingsStyle.title()),
          ),
        ],
      );
    },
  );
  if (yes != true) return;
  HapticFeedback.mediumImpact();
  await music.clearAllCaches();
  await StorageMeter.instance.refresh();
  messenger.showSnackBar(const SnackBar(content: Text('Cache cleared')));
}
