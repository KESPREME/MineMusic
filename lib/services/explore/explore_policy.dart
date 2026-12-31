import 'package:music_streaming_app/services/recommendation/candidate.dart';
import 'package:music_streaming_app/services/recommendation/ranker.dart';
import 'package:music_streaming_app/services/recommendation/taste_profile.dart';

/// What a radio grew from, which is how it is named on a card.
enum RadioSeed { played, liked, artist }

/// Explore policy: constants + the discovery-tilted ranking configuration.
/// One shared recommendation stack, one config variant (spec #96/#97).
abstract class ExplorePolicy {
  /// Initial session batch (spec #24: bounded startup, 6–12).
  static const int initialBatch = 12;

  /// Refill batch size.
  static const int refillBatch = 14;

  /// Refill when this many items remain ahead of the user (spec #25).
  static const int refillThreshold = 5;

  /// How many upcoming artworks to prefetch (spec #88).
  static const int prefetchAhead = 3;

  /// Max consecutive pages from one artist (session-level soft cap).
  static const int maxArtistRun = 2;

  /// Max pages from one artist in one batch (soft cap).
  static const int maxPerArtist = 2;

  /// A source's turns in a batch against the others' ("radio:1" is a radio).
  /// A new release by nobody the listener knows has little to speak for it.
  static double shareOf(String source) => switch (source) {
        'account' => 5,
        'chart_regional' => 2,
        'new_release' || 'quick_picks' || 'curated' => 1,
        'new_release_unheard' => 0.25,
        _ => 2,
      };

  /// Minimum dwell (seconds) before a swipe-away counts as neutral
  /// rather than a skip signal.
  static const int skipDwellSeconds = 8;

  /// Discovery tilt: cap the personal blend well below Quick Picks'
  /// warm confidence so popularity/freshness still shape the stream
  /// (spec #11/#18). Cold profiles stay popularity-heavy (#58).
  static RankingConfig ranking(TasteProfile profile) {
    final confidence =
        (profile.personalizationConfidence * 0.75).clamp(0.15, 0.60);
    return RankingConfig.forConfidence(confidence);
  }


  static const Map<String, CandidateReason> _reasonMap = {
    'radio': CandidateReason.relatedToListening,
    'account': CandidateReason.nativeRecommendation,
    'quick_picks': CandidateReason.nativeRecommendation,
    'local_favorites': CandidateReason.favoriteArtist,
    'local_history': CandidateReason.recentlyPlayed,
    'chart_regional': CandidateReason.regionalTrending,
    'curated': CandidateReason.curatedPlaylist,
    'new_release': CandidateReason.newReleaseArtist,
  };

  static CandidateReason reasonFor(String source) =>
      _reasonMap[source] ?? CandidateReason.exploration;

  /// Short user-facing explanation (spec #71). A radio pick names the song or
  /// artist it grew from.
  static String reasonLabel(CandidateReason reason,
      {String? radioName, RadioSeed radioSeed = RadioSeed.played}) {
    if (radioName != null) {
      final name = radioName.length > 28
          ? '${radioName.substring(0, 27).trimRight()}\u2026'
          : radioName;
      return switch (radioSeed) {
        RadioSeed.played => 'Because you played $name',
        RadioSeed.liked => 'Because you like $name',
        RadioSeed.artist => 'More like $name',
      };
    }
    return switch (reason) {
          CandidateReason.relatedToListening => 'Related to current',
          CandidateReason.nativeRecommendation => 'Recommended',
          CandidateReason.recentlyPlayed => 'From your listening',
          CandidateReason.favoriteArtist => 'Artist you like',
          CandidateReason.searchFollowup => 'From your search',
          CandidateReason.regionalTrending => 'Trending near you',
          CandidateReason.globalTrending => 'Trending worldwide',
          CandidateReason.newReleaseArtist => 'New release',
          CandidateReason.genreAffinity => 'Your genres',
          CandidateReason.exploration => 'Discovery',
          CandidateReason.frequentArtist => 'Often played',
          CandidateReason.curatedPlaylist => 'From a curated playlist',
          CandidateReason.playingNow => 'Playing now',
    };
  }
}
