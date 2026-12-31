// lib/widgets/settings/items/storage_items.dart
//
// Downloads and Clear cache.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../../themed_downloaded_songs_screen.dart';
import '../clear_cache_sheet.dart';
import '../settings_rows.dart';

/// "1 song", "12 songs".
String songCount(int n) => n == 1 ? '1 song' : '$n songs';

class DownloadsItem extends StatelessWidget {
  const DownloadsItem({super.key});

  @override
  Widget build(BuildContext context) {
    final count = context
        .select<MusicProvider, int>((p) => p.downloads.metadata.length);
    return SettingsNavRow(
      title: 'Downloads',
      value: songCount(count),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => const ThemedDownloadedSongsScreen(),
        ),
      ),
    );
  }
}

class ClearCacheItem extends StatelessWidget {
  const ClearCacheItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsNavRow(
      title: 'Clear cache',
      subtitle: 'Saved lyrics and song lists. Downloads stay.',
      onTap: () => confirmClearCache(context),
    );
  }
}
