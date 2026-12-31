// lib/presentation/liked/liked_view.dart
//
// What a Liked Songs page works out from the list, kept until the list, the
// query, the downloads or the play log change. Both themes use it.

import '../../models/track.dart';
import '../../services/downloads/download_manager.dart';
import '../../services/listening_stats.dart';
import '../../utils/last_result.dart';
import 'liked_songs_query.dart';

class LikedView {
  final _visible = LastResult<List<Track>>();
  final _chips = LastResult<List<LikedFilter>>();
  final _ids = LastResult<Set<String>>();
  final _duration = LastResult<String?>();
  final _visibleIds = LastResult<List<String>>();
  final _rows = LastResult<Map<String, int>>();

  List<Track> visible(
    List<Track> liked,
    LikedQuery query, {
    required ListeningStats Function() stats,
    required bool Function(String id) isDownloaded,
  }) {
    final byPlays = query.sort == LikedSort.mostPlayed;
    final log = byPlays ? stats() : null;
    return _visible.of(liked, [
      query.sort,
      query.filter?.kind,
      query.filter?.value,
      query.search,
      if (log != null) log.revision,
      if (query.filter?.kind == LikedFilterKind.downloaded)
        DownloadManager.libraryRevision,
    ], () {
      return applyLikedQuery(liked, query,
          playCounts: log?.playCounts() ?? const {},
          isDownloaded: isDownloaded);
    });
  }

  List<LikedFilter> chips(
          List<Track> liked, bool Function(String id) isDownloaded) =>
      _chips.of(liked, [DownloadManager.libraryRevision],
          () => likedFilterChips(liked, isDownloaded: isDownloaded));

  Set<String> ids(List<Track> liked) =>
      _ids.of(liked, const [], () => {for (final t in liked) t.id});

  /// The ids of [visible], in its order.
  List<String> idList(List<Track> songs) => _visibleIds.of(
      songs, const [], () => [for (final t in songs) t.id]);

  String? duration(List<Track> liked) =>
      _duration.of(liked, const [], () => formatCollectionDuration(liked));

  /// Row position by the row's key, `liked_<id>`.
  Map<String, int> rows(List<Track> songs) => _rows.of(
      songs,
      const [],
      () => {
            for (var i = songs.length - 1; i >= 0; i--) 'liked_${songs[i].id}': i
          });
}
