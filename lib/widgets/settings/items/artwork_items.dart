// lib/widgets/settings/items/artwork_items.dart
//
// The settings on the Artwork & motion page.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../providers/music_provider.dart';
import '../settings_rows.dart';

class AnimatedCoverItem extends StatelessWidget {
  const AnimatedCoverItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Animated cover art',
      subtitle: 'Plays a looping video cover when a song has one',
      value: context
          .select<MusicProvider, bool>((p) => p.animatedCanvasEnabled),
      onChanged: context.read<MusicProvider>().setAnimatedCanvasEnabled,
    );
  }
}

class FullBleedItem extends StatelessWidget {
  const FullBleedItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Full-bleed artwork',
      subtitle: 'Runs the cover to the edges of the screen',
      value:
          context.select<MusicProvider, bool>((p) => p.fullBleedArtwork),
      onChanged: context.read<MusicProvider>().setFullBleedArtwork,
    );
  }
}

class ArtistPhotosItem extends StatelessWidget {
  const ArtistPhotosItem({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsSwitchRow(
      title: 'Artist photos from Apple Music',
      subtitle: "Looks up the artist's name on Apple's public pages",
      value: context
          .select<MusicProvider, bool>((p) => p.artistPhotosFromApple),
      onChanged: context.read<MusicProvider>().setArtistPhotosFromApple,
    );
  }
}
