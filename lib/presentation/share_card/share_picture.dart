// What a "see it, then share it" screen shows, the same in both themes.

import 'package:flutter/foundation.dart';

@immutable
class SharePicture {
  const SharePicture({
    required this.name,
    required this.description,
    required this.text,
    required this.render,
    this.sizes = 1,
  });

  /// Of the file.
  final String name;

  /// Of the picture, for a screen reader.
  final String description;

  /// The words alone, at a size.
  final String Function(int size) text;

  /// Draws the picture at a size, from 1 to [sizes].
  final Future<Uint8List> Function(int size) render;

  /// How many sizes there are to choose from: lines of a lyric.
  final int sizes;
}
