import '../../models/bitchord_page_models.dart';
import '../../models/track.dart';
import '../../providers/music_provider.dart';

/// Everything an album page is told by one load.
class AlbumPage {
  const AlbumPage({
    required this.tracks,
    this.title,
    this.artist,
    this.artistId,
    this.year,
    this.kind,
    this.coverUrl,
    this.description,
    this.shelves = const [],
  });

  final List<Track> tracks;
  final String? title;
  final String? artist;
  final String? artistId;
  final String? year;
  final String? kind;
  final String? coverUrl;
  final String? description;
  final List<DetailShelf> shelves;
}

/// The load answered, with no songs.
class AlbumEmpty implements Exception {
  const AlbumEmpty();

  @override
  String toString() => 'AlbumEmpty';
}

const Duration _pageTimeout = Duration(seconds: 12);
const Duration _fallbackTimeout = Duration(seconds: 10);

String? _given(String? value) {
  final v = value?.trim() ?? '';
  return v.isEmpty ? null : v;
}

bool _isBrowseId(String id) => id.startsWith('MPREb_') || id.startsWith('OLAK');

/// The album behind [albumId], or behind its name when the id is not a browse
/// id. Throws [AlbumEmpty] when there are no songs to show, and whatever the
/// request threw otherwise.
Future<AlbumPage> loadAlbumPage(
  MusicProvider provider, {
  required String albumId,
  required String albumName,
  String? artistName,
}) async {
  if (!_isBrowseId(albumId) && albumName.isNotEmpty) {
    // A song says which album it is from by name only.
    try {
      final found = await provider.findAlbumId(albumName, artistName ?? '').timeout(_fallbackTimeout);
      if (found != null) albumId = found;
    } catch (_) {
      // The song search below is asked instead, and answers for the failure.
    }
  }
  if (_isBrowseId(albumId)) {
    final data = await provider.fetchAlbumPageData(albumId).timeout(_pageTimeout);
    if (data.tracks.isNotEmpty) {
      return AlbumPage(
        tracks: data.tracks,
        title: _given(data.title),
        artist: data.artistName.isEmpty ? null : data.artistName,
        artistId: data.artistBrowseId,
        year: data.year,
        kind: data.kind,
        coverUrl: data.coverUrl.isEmpty ? null : data.coverUrl,
        description: data.description,
        shelves: data.shelves,
      );
    }
    final tracks = await provider.fetchAlbumTracks(albumId).timeout(_fallbackTimeout);
    if (tracks.isEmpty) throw const AlbumEmpty();
    // The header's artist is kept: a track on an album page reads "Unknown
    // Artist".
    return AlbumPage(tracks: tracks, artist: _given(data.artistName));
  }
  if (albumName.isEmpty) throw const AlbumEmpty();
  final album = await provider.loadAlbumByName(albumName, artistName ?? '').timeout(_pageTimeout);
  // The lookup answers null for a failed request as well as for no match.
  if (album == null) throw Exception('No album for "$albumName"');
  if (album.tracks.isEmpty) throw const AlbumEmpty();
  return AlbumPage(tracks: album.tracks);
}
