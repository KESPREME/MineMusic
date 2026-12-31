import '../../models/bitchord_page_models.dart';
import '../../models/track.dart';
import '../../providers/music_provider.dart';
import '../../services/innertube/innertube_service.dart';

enum ArtistFailure { notFound, empty, failed }

/// Everything an artist page is told by one load. A failed load still carries
/// what it did find (the picture, the channel).
class ArtistPage {
  const ArtistPage({
    this.name,
    this.image,
    this.channelId,
    this.subscriberCountText,
    this.monthlyListenerCount,
    this.description,
    this.topSongs = const [],
    this.shelves = const [],
    this.failure,
  });

  final String? name;
  final String? image;
  final String? channelId;
  final String? subscriberCountText;
  final String? monthlyListenerCount;
  final String? description;
  final List<Track> topSongs;
  final List<DetailShelf> shelves;
  final ArtistFailure? failure;
}

String? _first(Iterable<String?> candidates) {
  for (final c in candidates) {
    if (c != null && c.isNotEmpty) return c;
  }
  return null;
}

Future<ArtistPage> loadArtistPage(
  MusicProvider provider, {
  required String artistId,
  required String artistName,
  String? artistImage,
  bool searchByName = false,
}) async {
  var image = artistImage;
  var id = artistId;
  String? channelId;
  try {
    if (searchByName || id.isEmpty || id.startsWith('artist_') || !id.contains('UC')) {
      final results = await InnerTubeService()
          .searchArtists(artistName, limit: 5)
          .timeout(const Duration(seconds: 10));
      if (results.isEmpty) {
        return ArtistPage(image: image, failure: ArtistFailure.notFound);
      }
      final wanted = artistName.toLowerCase();
      final match = results.firstWhere(
        (t) => t.artistName.toLowerCase() == wanted || t.trackName.toLowerCase() == wanted,
        orElse: () => results.first,
      );
      id = match.id;
      image = _first([image, match.albumArtUrl]);
    }
    if (id.isEmpty) return ArtistPage(image: image, failure: ArtistFailure.notFound);
    channelId = id.startsWith('UC') ? id : null;

    final data = await provider.fetchArtistPageData(id).timeout(const Duration(seconds: 12));
    if (data.topSongs.isNotEmpty || data.shelves.isNotEmpty) {
      return ArtistPage(
        name: data.name.isNotEmpty && data.name != 'Artist' ? data.name : null,
        image: _first([data.heroImageUrl, image, data.topSongs.firstOrNull?.albumArtUrl, artistImage]),
        channelId: channelId,
        subscriberCountText: data.subscriberCountText,
        monthlyListenerCount: data.monthlyListenerCount,
        description: data.description,
        topSongs: data.topSongs,
        shelves: data.shelves,
      );
    }

    final details = await provider.fetchArtistDetails(id).timeout(const Duration(seconds: 10));
    final tracks = details['tracks'] as List<Track>? ?? [];
    DetailShelf shelf(String title, String type, List items) => DetailShelf(
          title: title,
          items: [
            for (final a in items)
              DetailShelfItem(
                title: a.name,
                subtitle: a.artistName,
                browseId: a.id,
                imageUrl: a.imageUrl,
                type: type,
              ),
          ],
        );
    final albums = details['albums'] as List? ?? const [];
    final singles = details['singles'] as List? ?? const [];
    final shelves = [
      if (albums.isNotEmpty) shelf('Albums', 'album', albums),
      if (singles.isNotEmpty) shelf('Singles & EPs', 'single', singles),
    ];
    return ArtistPage(
      image: _first([
        data.heroImageUrl,
        image,
        tracks.firstOrNull?.albumArtUrl,
        shelves.firstOrNull?.items.firstOrNull?.imageUrl,
      ]),
      channelId: channelId,
      topSongs: tracks,
      shelves: shelves,
      failure: tracks.isEmpty && shelves.isEmpty ? ArtistFailure.empty : null,
    );
  } catch (_) {
    return ArtistPage(image: image, channelId: channelId, failure: ArtistFailure.failed);
  }
}
