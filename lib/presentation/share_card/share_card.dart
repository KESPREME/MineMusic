// A PICTURE TO SHARE, described rather than built: blocks from top to bottom
// over a backdrop tinted by a cover, drawn off screen to a PNG
// (share_card_renderer.dart). Replay uses it; a lyric line or anything else can:
//
//   ShareCard(
//     cover: shareArt(track.albumArtUrl),
//     blocks: [
//       ShareCover(shareArt(track.albumArtUrl), 420),
//       const ShareGap(64),
//       ShareText(line, ShareType.quote, maxLines: 8),
//       const ShareGap(32),
//       ShareText('${track.trackName} - ${track.artistName}', ShareType.body),
//     ],
//   )
//
// The Mine Music mark and name are drawn at the foot of every card. A card
// holds nothing about who made it.

import 'package:flutter/widgets.dart';

import 'share_art.dart';

export 'share_art.dart';

/// The text styles a card has.
enum ShareType {
  /// Small capitals above a title.
  eyebrow,

  /// A section's name.
  heading,

  /// One huge number or word.
  display,

  /// A line being quoted.
  quote,
  body,
  caption,
}

@immutable
sealed class ShareBlock {
  const ShareBlock();
}

class ShareText extends ShareBlock {
  const ShareText(this.text, this.type, {this.maxLines = 2});

  final String text;
  final ShareType type;
  final int maxLines;
}

class ShareGap extends ShareBlock {
  const ShareGap(this.height);

  final double height;
}

/// A cover on its own, centred. [art] null draws the placeholder.
class ShareCover extends ShareBlock {
  const ShareCover(this.art, this.side);

  final ShareArt? art;
  final double side;
}

/// Two to four numbers side by side, each with its name under it.
class ShareStats extends ShareBlock {
  const ShareStats(this.stats);

  final List<(String value, String label)> stats;
}

@immutable
class ShareItem {
  const ShareItem(this.title, {this.subtitle = '', this.art});

  final String title;
  final String subtitle;
  final ShareArt? art;
}

/// A numbered list, a cover beside each row.
class ShareRanked extends ShareBlock {
  const ShareRanked(this.items);

  final List<ShareItem> items;
}

/// Up to five round pictures in a row with a name under each.
class ShareCircles extends ShareBlock {
  const ShareCircles(this.items);

  final List<ShareItem> items;
}

@immutable
class ShareCard {
  const ShareCard({
    required this.blocks,
    this.cover,
    this.fallbackTint = const Color(0xFF3A3A46),
    this.size = const Size(1080, 1920),
  });

  final List<ShareBlock> blocks;

  /// Its colour washes the backdrop.
  final ShareArt? cover;

  /// When there is no cover to take a colour from.
  final Color fallbackTint;
  final Size size;
}
