/// Candidate provenance for the recommendation engine (spec #4/#42/#80).
/// Every candidate carries an explainable reason.
library;

/// Why this candidate was considered.
enum CandidateReason {
  favoriteArtist,
  recentlyPlayed,
  frequentArtist,
  searchFollowup,
  relatedToListening,
  regionalTrending,
  globalTrending,
  newReleaseArtist,
  nativeRecommendation,
  genreAffinity,
  exploration,
  curatedPlaylist,
  playingNow,
}
