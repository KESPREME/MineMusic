// lib/widgets/settings/items/lyrics_items.dart
//
// The settings on the Lyrics page.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../../lyric_providers_sheet.dart';
import '../settings_rows.dart';

class SyncedLyricsItem extends StatelessWidget {
  const SyncedLyricsItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Synced lyrics',
      subtitle: 'The words follow the song as it plays',
      value: context
          .select<MusicProvider, bool>((p) => p.syncedLyricsEnabled),
      onChanged: context.read<MusicProvider>().setSyncedLyricsEnabled,
    );
  }
}

class SyllableSyncItem extends StatelessWidget {
  const SyllableSyncItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Prioritise syllable timing',
      subtitle: 'Keeps looking for word-by-word timing, '
          'so the first line can arrive later',
      value: context
          .select<MusicProvider, bool>((p) => p.prioritizeSyllableSync),
      onChanged: context.read<MusicProvider>().setPrioritizeSyllableSync,
    );
  }
}

class LyricProvidersItem extends StatelessWidget {
  const LyricProvidersItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsNavRow(
      title: 'Lyric providers',
      subtitle: 'Which sources are asked, and in what order',
      onTap: () => LyricProvidersSheet.show(context),
    );
  }
}
