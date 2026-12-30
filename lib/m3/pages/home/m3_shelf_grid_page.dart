import 'package:flutter/material.dart';

import '../../../models/bitchord_page_models.dart';
import '../../../widgets/themed_album_detail_screen.dart';
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../../widgets/themed_playlist_detail_screen.dart';
import '../../components/m3_empty.dart';
import '../../tokens/m3_corners.dart';
import '../m3_page.dart';
import 'm3_cards.dart';
import 'm3_home_parts.dart';

/// Every item of a shelf as a grid ("Show all").
class M3ShelfGridPage extends StatelessWidget {
  const M3ShelfGridPage(
      {super.key, required this.shelf, this.artistNameHint});

  final DetailShelf shelf;
  final String? artistNameHint;

  // As the shelf's own cards open them.
  Widget _page(DetailShelfItem item) => switch (item.type) {
        'artist' => ThemedArtistDetailScreen(
            artistId: item.browseId,
            artistName: item.title,
            artistImage: item.imageUrl),
        'playlist' => ThemedPlaylistDetailScreen(
            playlistId: item.browseId,
            playlistName: item.title,
            playlistImage: item.imageUrl,
            artistNameHint: artistNameHint),
        _ => ThemedAlbumDetailScreen(
            albumId: item.browseId,
            albumName: item.title,
            artistName: artistNameHint,
            albumImage: item.imageUrl),
      };

  @override
  Widget build(BuildContext context) {
    final items = shelf.items;
    return M3Page(
      title: shelf.title,
      slivers: [
        if (items.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: M3Empty(
                icon: Icons.album_rounded, title: 'Nothing to show here'),
          )
        else
          M3FadeIn.sliver(
            child: SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
              sliver: SliverLayoutBuilder(builder: (context, constraints) {
                final columns =
                    (constraints.crossAxisExtent / 180).floor().clamp(2, 5);
                final width =
                    (constraints.crossAxisExtent - 12 * (columns - 1)) /
                        columns;
                return SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 16,
                    mainAxisExtent: width + m3CaptionHeight(context),
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final artist = item.type == 'artist';
                    return M3Card(
                      url: item.imageUrl,
                      icon: artist
                          ? Icons.person_rounded
                          : Icons.album_rounded,
                      title: item.title,
                      subtitle: item.subtitle,
                      width: width,
                      corner: artist ? width / 2 : M3Corners.large,
                      page: (_) => _page(item),
                    );
                  },
                );
              }),
            ),
          ),
      ],
    );
  }
}
