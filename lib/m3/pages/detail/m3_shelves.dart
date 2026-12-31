import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../models/bitchord_page_models.dart';
import '../../../widgets/picture_flight.dart';
import '../../../widgets/themed_album_detail_screen.dart';
import '../../../widgets/themed_artist_detail_screen.dart';
import '../../../widgets/themed_playlist_detail_screen.dart';
import '../../components/m3_press.dart';
import '../../tokens/m3_corners.dart';
import '../../tokens/m3_type.dart';
import '../m3_open.dart';
import '../m3_page.dart';
import 'm3_detail_art.dart';

/// Past this many, a shelf offers all of them as a grid.
const int kM3ShowAllPast = 5;

const double _card = 152;

/// The page a shelf card leads to.
Widget m3ShelfTarget(DetailShelfItem item, String? artistName) =>
    switch (item.type) {
      'artist' => ThemedArtistDetailScreen(
          artistId: item.browseId,
          artistName: item.title,
          artistImage: item.imageUrl,
        ),
      'playlist' => ThemedPlaylistDetailScreen(
          playlistId: item.browseId,
          playlistName: item.title,
          playlistImage: item.imageUrl,
          artistNameHint: artistName,
        ),
      _ => ThemedAlbumDetailScreen(
          albumId: item.browseId,
          albumName: item.title,
          artistName: artistName,
          albumImage: item.imageUrl,
        ),
    };

double _textHeight(BuildContext context) {
  final scaler = MediaQuery.textScalerOf(context);
  return (scaler.scale(20) + scaler.scale(16) + 16).ceilToDouble();
}

/// A cover that grows into its page, with its name under it.
class M3ShelfCard extends StatelessWidget {
  const M3ShelfCard({
    super.key,
    required this.item,
    required this.width,
    this.artistName,
  });

  final DetailShelfItem item;
  final double width;
  final String? artistName;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final type = M3Type.of(context);
    final round = item.type == 'artist';
    final corner = round ? width / 2 : M3Corners.large;
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          M3Open(
            corner: corner,
            page: (_) => m3ShelfTarget(item, artistName),
            cover: item.imageUrl,
            picture: item.imageUrl.isEmpty
                ? null
                : (_) => M3CoverImage(item.imageUrl),
            builder: (context, open) => M3Press(
              onTap: open,
              semanticLabel: [item.title, item.subtitle]
                  .where((s) => s.isNotEmpty)
                  .join(', '),
              builder: (context, pressed, states) => Transform.scale(
                scale: 1 - .04 * pressed,
                child: PictureTile(
                  corner: corner,
                  child: SizedBox.square(
                    dimension: width,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(corner),
                      child: ExcludeSemantics(
                          child: M3CoverImage(item.imageUrl)),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          // The card's button already says both.
          ExcludeSemantics(
            child: Column(
              crossAxisAlignment: round
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                Text(item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type.emphasized.titleSmall!
                        .copyWith(color: scheme.onSurface)),
                Text(item.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type.baseline.bodySmall!
                        .copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A heading and a row of cards.
class M3Shelf extends StatelessWidget {
  const M3Shelf({super.key, required this.shelf, this.artistName});

  final DetailShelf shelf;
  final String? artistName;

  @override
  Widget build(BuildContext context) {
    if (shelf.items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        M3SectionHeading(
          shelf.title,
          onAction: shelf.items.length > kM3ShowAllPast
              ? () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) =>
                        M3ShelfPage(shelf: shelf, artistName: artistName),
                  ))
              : null,
        ),
        SizedBox(
          height: _card + _textHeight(context),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
            itemCount: shelf.items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, i) => M3ShelfCard(
              item: shelf.items[i],
              width: _card,
              artistName: artistName,
            ),
          ),
        ),
      ],
    );
  }
}

/// Every item of a shelf.
class M3ShelfPage extends StatelessWidget {
  const M3ShelfPage({super.key, required this.shelf, this.artistName});

  final DetailShelf shelf;
  final String? artistName;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final columns = math.max(2, (width / 200).ceil());
    final cell =
        (width - 2 * kM3PageSide - (columns - 1) * 12) / columns;
    return M3Page(
      title: shelf.title,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: kM3PageSide),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 12,
              mainAxisSpacing: 16,
              mainAxisExtent: cell + _textHeight(context),
            ),
            itemCount: shelf.items.length,
            itemBuilder: (context, i) => M3ShelfCard(
              item: shelf.items[i],
              width: cell,
              artistName: artistName,
            ),
          ),
        ),
      ],
    );
  }
}
