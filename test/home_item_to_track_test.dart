// A feed item is turned into a Track once, not on every build.
//
// `homeItemToTrack` runs the metadata enricher (a dozen regular expressions) and
// Home calls it for every item of every shelf in each of its builds: the planner,
// the "does this shelf render" check and the shelf itself. A profile of Home
// showed it at 319 of 5143 samples. A `HomeItem` is immutable and the feed hands
// the same instances to every build, so the Track is remembered per item.

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/presentation/home/home_presentation.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:music_streaming_app/services/metadata/track_metadata_enricher.dart';

HomeItem _item({
  String id = 'abcdefghijk',
  String? videoId = 'abcdefghijk',
  String title = 'Blinding Lights',
  String subtitle = 'The Weeknd',
  List<String> artists = const [],
}) =>
    HomeItem(
      id: id,
      videoId: videoId,
      title: title,
      subtitle: subtitle,
      artworkUrl: 'https://example.com/$id.jpg',
      contentType: HomeContentType.song,
      artists: artists,
    );

void main() {
  // Messy bylines the enricher exists for: a Topic channel, an explicit tag, the
  // title leaking into the artist, an album in the artist, a structured list.
  final fixtures = <HomeItem>[
    _item(),
    _item(id: 'topic000001', videoId: 'topic000001', subtitle: 'Daft Punk - Topic'),
    _item(id: 'expl0000001', videoId: 'expl0000001', title: 'Song (Explicit)'),
    _item(
      id: 'leak0000001',
      videoId: 'leak0000001',
      title: 'Blinding Lights',
      subtitle: 'Blinding Lights, The Weeknd',
    ),
    _item(
      id: 'album000001',
      videoId: 'album000001',
      subtitle: 'The Weeknd - After Hours',
    ),
    _item(
      id: 'list0000001',
      videoId: 'list0000001',
      subtitle: 'ignored when artists is set',
      artists: ['Artist A', 'Artist B'],
    ),
    _item(id: 'empty000001', videoId: 'empty000001', title: '', subtitle: ''),
  ];

  group('homeItemToTrack', () {
    test('makes the same Track the enricher would, for each fixture', () {
      for (final item in fixtures) {
        final rawArtist =
            item.artists.isNotEmpty ? item.artists.join(', ') : item.subtitle;
        final fresh = TrackMetadataEnricher.sanitize(
          title: item.title,
          artist: rawArtist,
          album: '',
        );

        final track = homeItemToTrack(item)!;

        expect(track.id, item.videoId, reason: item.id);
        expect(track.trackName, fresh.title, reason: item.id);
        expect(track.artistName, fresh.artist, reason: item.id);
        expect(track.albumName, fresh.album, reason: item.id);
        expect(track.albumArtUrl, item.artworkUrl, reason: item.id);
        expect(track.previewUrl, '', reason: item.id);
        expect(track.source, 'youtube', reason: item.id);
      }
    });

    test('a second call for the same item returns the same Track, with no '
        'enricher work', () {
      for (final item in fixtures) {
        final first = homeItemToTrack(item)!;
        final second = homeItemToTrack(item)!;
        expect(identical(second, first), isTrue,
            reason: '${item.id}: a rebuilt Track means the enricher ran again');
        expect(second, first);
      }
    });

    test('an item without a videoId is not a Track, and stays that way', () {
      final item = _item(id: 'MPREb_album', videoId: null);
      expect(homeItemToTrack(item), isNull);
      expect(homeItemToTrack(item), isNull);
    });

    test('two items with the same text are two Tracks, each its own', () {
      final a = _item(id: 'same0000001', videoId: 'same0000001');
      final b = _item(id: 'same0000002', videoId: 'same0000002');
      final ta = homeItemToTrack(a)!;
      final tb = homeItemToTrack(b)!;
      expect(ta.id, 'same0000001');
      expect(tb.id, 'same0000002');
      expect(identical(ta, tb), isFalse);
    });

    test('a changed item (a new instance) is made afresh', () {
      final before = _item(id: 'chg00000001', videoId: 'chg00000001', title: 'Old');
      final after = _item(id: 'chg00000001', videoId: 'chg00000001', title: 'New');
      expect(homeItemToTrack(before)!.trackName, 'Old');
      expect(homeItemToTrack(after)!.trackName, 'New');
      expect(homeItemToTrack(before)!.trackName, 'Old');
    });
  });
}
