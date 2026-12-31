import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/detail/album_page.dart';
import 'package:music_streaming_app/utils/album_match.dart';

import 'detail_fakes.dart';

Track t(String id, String title, String artist, [String album = '']) => Track(
    id: id, trackName: title, artistName: artist, albumName: album, albumArtUrl: '', previewUrl: '');

void main() {
  // The rows the catalogue answered with on 2026-12-30.
  final albums = [
    t('MPREb_cover', "Daft Punk's Random Access Memories", 'Vitamin String Quartet'),
    t('MPREb_remix', 'The Slow Rush B-Sides & Remixes', 'Tame Impala'),
    t('MPREb_slow', 'The Slow Rush', 'Tame Impala'),
    t('MPREb_ram', 'Random Access Memories', 'Daft Punk'),
  ];

  test('the album is the one so called by that artist', () {
    expect(albumIdNamed(albums, 'The Slow Rush', 'Tame Impala'), 'MPREb_slow');
    expect(albumIdNamed(albums, 'the slow rush', 'Justice, Tame Impala'), 'MPREb_slow');
    expect(albumIdNamed(albums, 'Random Access Memories', ''), 'MPREb_ram');
  });

  test('no album is better than another one', () {
    expect(albumIdNamed(albums, 'The Slow Rush', 'Soft Groove'), isNull);
    expect(albumIdNamed(albums, 'Slow Rush', 'Tame Impala'), isNull);
    expect(albumIdNamed([t('vid', 'The Slow Rush', 'Tame Impala')], 'The Slow Rush', 'Tame Impala'), isNull);
  });

  test('a song search only gives up the songs of the album', () {
    final songs = [
      t('1', 'One More Hour', 'Tame Impala', 'The Slow Rush'),
      t('2', 'Leave the Radio Low', 'Soft Groove', 'Evenings'),
      t('3', 'ONE MORE HOUR', 'Someone', 'The Slow Rush'),
    ];
    expect(songsFromAlbum(songs, 'The Slow Rush', 'Tame Impala').map((s) => s.id), ['1']);
    expect(songsFromAlbum(songs, 'Currents', 'Tame Impala'), isEmpty);
  });

  test('an animated cover is of the same release, whatever its edition', () {
    bool same(String title, String wanted, [String by = 'A', String wantedBy = 'A']) =>
        isSameRelease(title, by, wanted, wantedBy);
    expect(same('The Slow Rush', 'The Slow Rush'), isTrue);
    expect(same('Currents (Deluxe Edition)', 'Currents'), isTrue);
    expect(same('Abbey Road (Remastered 2009)', 'Abbey Road [50th Anniversary Edition]'), isTrue);
    expect(same('Loser - Single', 'Loser'), isTrue);
    expect(same('1989', '1989 (Deluxe)'), isTrue);

    expect(same('The Slow Rush B-Sides & Remixes', 'The Slow Rush'), isFalse);
    expect(same("1989 (Taylor's Version)", '1989'), isFalse);
    expect(same('Hits', 'Hits', 'Someone', 'Another'), isFalse);
    expect(same('आशिकी', 'दिल'), isFalse, reason: 'other scripts are not empty titles');
    expect(same('आशिकी', 'आशिकी'), isTrue);
    expect(same('', ''), isFalse);
  });

  test('a page asked for by name shows the real album', () async {
    final provider = await startDetailProvider();
    addTearDown(provider.dispose);
    provider.ids['The Slow Rush'] = 'MPREb_slow';
    final load = loadAlbumPage(provider,
        albumId: 'album_The Slow Rush', albumName: 'The Slow Rush', artistName: 'Tame Impala');
    await pumpEventQueue();
    expect(provider.albums.keys, ['MPREb_slow']);
    expect(provider.byName, isEmpty, reason: 'no song search');
    provider.albums['MPREb_slow']!.complete(AlbumDetailData(
        title: 'The Slow Rush', artistName: 'Tame Impala', coverUrl: '', year: '2020', tracks: [t('1', 'One More Year', 'Tame Impala')]));
    expect((await load).year, '2020');
  });
}
