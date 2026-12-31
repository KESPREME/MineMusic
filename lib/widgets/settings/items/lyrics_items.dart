// lib/widgets/settings/items/lyrics_items.dart
//
// The settings on the Lyrics page.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../providers/lyrics_hiding.dart';
import '../../../providers/music_provider.dart';
import '../../lyric_providers_sheet.dart';
import '../settings_rows.dart';
import '../settings_segmented.dart';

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

class LyricsHideOnScrollItem extends StatelessWidget {
  const LyricsHideOnScrollItem({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: LyricsHiding.instance,
        builder: (context, _) => SettingsSwitchRow(
          title: 'Hide controls while scrolling',
          subtitle: 'On the lyrics screen',
          value: LyricsHiding.instance.onScroll,
          onChanged: LyricsHiding.instance.setOnScroll,
        ),
      );
}

/// What a choice of [LyricsHiding.choices] is called, in both themes.
String lyricsHideAfterLabel(int seconds) =>
    seconds == 0 ? 'Off' : '$seconds s';

class LyricsHideAfterItem extends StatelessWidget {
  const LyricsHideAfterItem({super.key});

  @override
  Widget build(BuildContext context) => SettingsBlock(
        title: 'Hide controls after',
        detail: 'On the lyrics screen, when nothing is touched',
        child: ListenableBuilder(
          listenable: LyricsHiding.instance,
          builder: (context, _) => SettingsSegmented<int>(
            options: [
              for (final s in LyricsHiding.choices)
                (s, lyricsHideAfterLabel(s)),
            ],
            selected: LyricsHiding.instance.seconds,
            onChanged: LyricsHiding.instance.setSeconds,
            semanticPrefix: 'Hide controls after',
          ),
        ),
      );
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
