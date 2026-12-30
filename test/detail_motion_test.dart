import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/screens/album_detail_screen.dart';
import 'package:music_streaming_app/screens/artist_detail_screen.dart';

import 'detail_fakes.dart';

/// Arrival: nothing jumps, and what is pressed early is not lost.

ArtistDetailData _artist() => ArtistDetailData(
      name: 'Artist',
      heroImageUrl: '',
      monthlyListenerCount: '12M monthly audience',
      topSongs: [for (var i = 0; i < 8; i++) detailTrack('s$i')],
    );

void main() {
  late DetailProvider p;

  setUpAll(() async => p = await startDetailProvider());
  setUp(() => p.reset());

  const artistPage = ArtistDetailScreen(artistId: 'UCx', artistName: 'Artist');
  const albumPage = AlbumDetailScreen(albumId: 'MPREb_x', albumName: 'Record');

  testWidgets('the artist\'s name is where it will be, from the first frame', (tester) async {
    await pumpDetailApp(tester, p, artistPage);
    await tester.pump(const Duration(milliseconds: 100));
    final name = find.byKey(const ValueKey('artist_name'));
    final before = tester.getRect(name);
    expect(find.bySemanticsLabel('Shuffle'), findsOneWidget);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    p.artists.single.complete(_artist());
    await arrive(tester);
    expect(find.byKey(const ValueKey('artist_listeners')), findsOneWidget);
    expect(tester.getRect(name), before);
  });

  testWidgets('the album title is where it will be, artist known or not', (tester) async {
    await pumpDetailApp(tester, p, albumPage);
    await tester.pump(const Duration(milliseconds: 100));
    final title = find.text('Record').first;
    final before = tester.getRect(title);
    final play = tester.getRect(find.bySemanticsLabel('Play'));
    p.albums['MPREb_x']!.complete(albumData([detailTrack('a'), detailTrack('b')]));
    await arrive(tester);
    expect(find.byKey(const ValueKey('album_meta')), findsOneWidget);
    expect(tester.getRect(title), before);
    expect(tester.getRect(find.bySemanticsLabel('Play')), play);
  });

  testWidgets('album: Play pressed early starts the songs when they land', (tester) async {
    await pumpDetailApp(tester, p, albumPage);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    expect(find.bySemanticsLabel('Starting…'), findsOneWidget);
    expect(p.played, isEmpty);
    p.albums['MPREb_x']!.complete(albumData([detailTrack('a'), detailTrack('b')]));
    await arrive(tester);
    expect(p.played, [['a', 'b']]);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
  });

  testWidgets('artist: Shuffle pressed early starts the songs when they land', (tester) async {
    await pumpDetailApp(tester, p, artistPage);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.bySemanticsLabel('Shuffle'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    p.artists.single.complete(_artist());
    await arrive(tester);
    expect(p.played.single, hasLength(8));
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('another song started meanwhile wins over the early press', (tester) async {
    await pumpDetailApp(tester, p, artistPage);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    p.setPlayback(detailTrack('elsewhere'), isPlaying: true);
    p.artists.single.complete(_artist());
    await arrive(tester);
    expect(p.played, isEmpty);
  });
}
