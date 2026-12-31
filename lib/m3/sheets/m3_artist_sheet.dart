import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/navigation/root_navigator.dart';
import '../../providers/music_provider.dart';
import '../../widgets/artist_picker_sheet.dart' show ArtistPickerSheet;
import '../../widgets/themed_artist_detail_screen.dart';
import 'm3_sheet_parts.dart';

/// The first name of a joint credit.
String m3PrimaryArtist(String credit) =>
    ArtistPickerSheet.getPrimaryArtist(credit);

/// The artist's page, asking which one first when [credit] names several.
/// [onLeaving] runs just before the page, to close what the asking was over.
Future<void> openM3ArtistOrPicker(BuildContext context, String credit,
    {String? fallbackImage, VoidCallback? onLeaving}) async {
  final music = context.read<MusicProvider>();
  final navigator = Navigator.of(context);
  final artists = ArtistPickerSheet.parseArtists(credit);
  if (artists.length <= 1) {
    _open(music, navigator, credit.trim(), fallbackImage);
    return;
  }
  final picked = await pickM3Artist(context, credit);
  if (picked != null && navigator.mounted) {
    onLeaving?.call();
    _open(music, navigator, picked, fallbackImage);
  }
}

/// Which of the artists [credit] names, or null if none was picked.
Future<String?> pickM3Artist(BuildContext context, String credit) async {
  final music = context.read<MusicProvider>();
  final artists = ArtistPickerSheet.parseArtists(credit);
  final wasHidden = music.hideMiniPlayer;
  music.setHideMiniPlayer(true);
  try {
    return await openM3Sheet<String>(
      context,
      label: 'Choose artist',
      builder: (context, controller) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const M3SheetHeading('Choose artist'),
          Flexible(
            child: M3SheetScroll(
              controller: controller,
              children: [
                M3SheetGroup(children: [
                  for (final name in artists)
                    M3SheetRow(
                      icon: Icons.person_rounded,
                      label: name,
                      onTap: () => Navigator.of(context).pop(name),
                    ),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  } finally {
    if (!wasHidden) music.setHideMiniPlayer(false);
  }
}

void _open(MusicProvider music, NavigatorState fallback, String name,
    String? fallbackImage) {
  music.setHideMiniPlayer(false);
  music.setPlayerExpanded(false);
  music.playerNavigatorKey.currentState?.popUntil((r) => r.isFirst);
  (mainNavigatorKey.currentState ?? rootNavigatorKey.currentState ?? fallback)
      .push(MaterialPageRoute<void>(
    builder: (_) => ThemedArtistDetailScreen(
      artistId: 'artist_$name',
      artistName: name,
      searchByName: true,
      fallbackImage: fallbackImage,
    ),
  ));
}
