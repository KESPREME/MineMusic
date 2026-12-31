import 'dart:math';

import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import 'package:music_streaming_app/services/explore/music_quality_filter.dart';

/// A [Random] that draws nothing: an Explore engine given this keeps the order
/// its pools came in, for tests that are about what happens to the feed rather
/// than about what is in it.
class NoChance implements Random {
  @override
  bool nextBool() => false;
  @override
  double nextDouble() => 0;
  @override
  int nextInt(int max) => 0;
}

/// For page tests, whose songs have no cover so that no image is ever asked
/// for (and some no name): the engine as above, with those two rules left out.
ExploreEngine pageTestEngine() =>
    ExploreEngine(random: NoChance(), filter: const _AnyCover());

class _AnyCover extends MusicQualityFilter {
  const _AnyCover();

  @override
  String? rejection(Track track) =>
      super.rejection(track.copyWith(
        albumArtUrl: 'cover',
        trackName: track.trackName.trim().isEmpty ? 'blank' : null,
      ));
}
