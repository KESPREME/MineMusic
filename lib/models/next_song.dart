import 'package:palette_generator/palette_generator.dart';

import 'track.dart';

/// The song that follows, known early enough to be read before it is wanted.
class NextSong {
  const NextSong(this.track, [this.palette]);

  final Track track;

  /// Its cover's colours, once read; null before that, or if it has none.
  final PaletteGenerator? palette;
}
