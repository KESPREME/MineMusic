import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_sheet.dart';
import 'package:music_streaming_app/m3/components/m3_track_row.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_album_page.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_artist_page.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_liked_page.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_own_playlist_page.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_playlist_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_collection_sheet.dart';
import 'package:music_streaming_app/m3/pages/library/m3_playlist_actions.dart';
import 'package:music_streaming_app/m3/player/m3_queue_list.dart';
import 'package:music_streaming_app/m3/sheets/m3_sheet_parts.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/detail/detail_canvas.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'host.dart';

Track _song(String name, {int seconds = 200}) => Track(
      id: name,
      trackName: name,
      artistName: 'The Artist',
      albumName: 'Record',
      albumArtUrl: '',
      previewUrl: '',
      duration: Duration(seconds: seconds),
    );

class _Music extends MusicProvider {
  final played = <(List<String>, int, String?)>[];
  PlaylistDetailData? playlist;
  ArtistDetailData? artist;

  @override
  Future<void> playTrack(
    Track track, {
    String? playlistId,
    List<Track>? playlistTracks,
    bool setContext = true,
    bool clearQueue = true,
    bool prefetchMetadata = true,
    bool recordHistory = true,
    bool byListener = true,
  }) async {
    final list = playlistTracks ?? [track];
    played.add((
      [for (final t in list) t.trackName],
      list.indexWhere((t) => t.id == track.id),
      playlistId
    ));
  }

  @override
  Future<PlaylistDetailData> fetchPlaylistPageData(String browseId) async =>
      playlist!;

  @override
  Future<ArtistDetailData> fetchArtistPageData(String browseId) async =>
      artist!;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 90; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _show(
  WidgetTester tester,
  _Music music,
  Widget page, {
  Size size = const Size(360, 1400),
  double textScale = 1,
  bool rtl = false,
  bool reduced = false,
}) async {
  // Above the app, so that sheets and pushed pages find it.
  await pumpHost(
    tester,
    ChangeNotifierProvider<MusicProvider>.value(value: music, child: page),
    size: size,
    textScale: textScale,
    rtl: rtl,
    reduced: reduced,
  );
  await _settle(tester);
}

/// As the app does it: the provider over the navigator.
Future<void> _showWithSheets(
    WidgetTester tester, _Music music, Widget page) async {
  tester.view
    ..physicalSize = const Size(360, 1400)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: music,
    child: MaterialApp(home: page),
  ));
  await _settle(tester);
}

Finder _row(String name) =>
    find.byWidgetPredicate((w) => w is M3TrackRow && w.title == name,
        description: 'row $name');

List<String> _rows(WidgetTester tester) => [
      for (final row in tester.widgetList<M3TrackRow>(find.byType(M3TrackRow)))
        row.title
    ];

Widget _album() => M3AlbumPage(
      albumId: 'MPREb_x',
      albumName: 'Record',
      artistName: 'The Artist',
      cachedTracks: [
        _song('Charlie', seconds: 100),
        _song('Alpha', seconds: 300),
        _song('Bravo', seconds: 200),
      ],
    );

Future<String> _playlist(_Music music, List<String> songs) async {
  final made = await music.createPlaylistWith(
      name: 'Mine', tracks: [for (final s in songs) _song(s)]);
  return made!.id;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DetailCanvas.debugResolve = (_, __) async => null;
  });

  group('album', () {
    testWidgets('facts, numbered rows, and a row tap plays from it',
        (tester) async {
      final music = _Music();
      await _show(tester, music, _album());

      expect(find.text('Album · 3 songs · 10 min'), findsOneWidget);
      expect(_rows(tester), ['Charlie', 'Alpha', 'Bravo']);
      await tester.tap(_row('Alpha'));
      expect(music.played.single.$1, ['Charlie', 'Alpha', 'Bravo']);
      expect(music.played.single.$2, 1);
    });

    testWidgets('the queue follows the sort', (tester) async {
      final music = _Music();
      await _showWithSheets(tester, music, _album());

      await tester.tap(find.bySemanticsLabel('Sort'));
      await _settle(tester);
      await tester.tap(find.text('Title'));
      await _settle(tester);

      expect(_rows(tester), ['Alpha', 'Bravo', 'Charlie']);
      await tester.tap(find.text('Play'));
      expect(music.played.single.$1, ['Alpha', 'Bravo', 'Charlie']);
    });

    testWidgets('search narrows the rows and back closes it', (tester) async {
      final music = _Music();
      await _show(tester, music, _album());

      await tester.tap(find.bySemanticsLabel('Search'));
      await _settle(tester);
      await tester.enterText(find.byType(EditableText), 'brav');
      await _settle(tester);
      expect(_rows(tester), ['Bravo']);

      // The whole album stays the queue.
      await tester.tap(_row('Bravo'));
      expect(music.played.single.$1, ['Charlie', 'Alpha', 'Bravo']);
      expect(music.played.single.$2, 2);

      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(_rows(tester), hasLength(3));
    });
  });

  group('own playlist', () {
    testWidgets('a swipe removes and undo puts it back', (tester) async {
      final music = _Music();
      final id = await _playlist(music, ['One', 'Two']);
      await _show(tester, music, M3OwnPlaylistPage(playlistId: id));

      await tester.drag(_row('One'), const Offset(-300, 0));
      await _settle(tester);
      expect(music.playlistById(id)!.tracks.map((t) => t.id), ['Two']);

      await tester.tap(find.text('Undo'));
      await _settle(tester);
      expect(music.playlistById(id)!.tracks.map((t) => t.id), ['One', 'Two']);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('play names the playlist, and edits show at once',
        (tester) async {
      final music = _Music();
      final id = await _playlist(music, ['One', 'Two']);
      await _show(tester, music, M3OwnPlaylistPage(playlistId: id));

      await tester.tap(find.text('Play'));
      expect(music.played.single.$3, id);

      await music.updatePlaylist(id, name: 'Renamed');
      await _settle(tester);
      expect(find.text('Renamed'), findsWidgets);
    });

    testWidgets('reorder mode moves a song', (tester) async {
      final music = _Music();
      final id = await _playlist(music, ['One', 'Two', 'Three']);
      await _showWithSheets(
          tester, music, M3OwnPlaylistPage(playlistId: id));

      await tester.tap(find.bySemanticsLabel('More').first);
      await _settle(tester);
      await tester.tap(find.text('Reorder songs'));
      await _settle(tester);
      expect(find.byType(M3QueueList), findsOneWidget);

      final handle = find.byIcon(Icons.drag_handle_rounded).first;
      final gesture = await tester.startGesture(tester.getCenter(handle));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 17));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await _settle(tester);
      expect(music.playlistById(id)!.tracks.map((t) => t.id).first, 'Two');

      await tester.tap(find.text('Done'));
      await _settle(tester);
      expect(find.byType(M3QueueList), findsNothing);
    });

    testWidgets('long press picks songs and back stops picking',
        (tester) async {
      final music = _Music();
      final id = await _playlist(music, ['One', 'Two']);
      await _show(tester, music, M3OwnPlaylistPage(playlistId: id));

      await tester.longPress(_row('One'));
      await _settle(tester);
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Select all'));
      await _settle(tester);
      expect(find.text('2 selected'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('2 selected'), findsNothing);
    });

    testWidgets('an empty playlist offers Add songs', (tester) async {
      final music = _Music();
      final id = await _playlist(music, []);
      await _show(tester, music, M3OwnPlaylistPage(playlistId: id));

      expect(find.text('This playlist is empty'), findsOneWidget);
    });
  });

  group('liked songs', () {
    testWidgets('unlike with undo, and the sort is kept', (tester) async {
      final music = _Music()
        ..likeSong(_song('Alpha'))
        ..likeSong(_song('Bravo'));
      await _showWithSheets(tester, music, const M3LikedSongsPage());
      expect(_rows(tester), ['Bravo', 'Alpha']);

      await tester.tap(find.bySemanticsLabel('Sort'));
      await _settle(tester);
      await tester.tap(find.text('Title'));
      await _settle(tester);
      expect(_rows(tester), ['Alpha', 'Bravo']);
      expect((await SharedPreferences.getInstance()).getString('liked_sort_v1'),
          'title');

      await tester.drag(_row('Alpha'), const Offset(-300, 0));
      await _settle(tester);
      expect(music.likedSongs.map((t) => t.id), ['Bravo']);
      await tester.tap(find.text('Undo'));
      await _settle(tester);
      expect(music.likedSongs, hasLength(2));
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('nothing liked has a way out', (tester) async {
      final music = _Music();
      await _show(tester, music, const M3LikedSongsPage());

      expect(find.text('Songs you like live here'), findsOneWidget);
      expect(find.text('Find music'), findsOneWidget);
    });
  });

  testWidgets('a remote playlist loads, with its suggestions', (tester) async {
    final music = _Music()
      ..playlist = PlaylistDetailData(
        title: 'Theirs',
        curatorName: 'Someone',
        coverUrl: '',
        tracks: [_song('One')],
        suggestedTracks: [_song('Other')],
      );
    await _show(tester, music,
        const M3PlaylistPage(playlistId: 'PL1', playlistName: 'Theirs'));

    expect(find.text('Someone'), findsOneWidget);
    expect(_rows(tester), ['One', 'Other']);
    expect(find.text('Suggested'), findsOneWidget);
  });

  testWidgets('a remote playlist can pick songs', (tester) async {
    final music = _Music();
    await _showWithSheets(
        tester,
        music,
        M3PlaylistPage(
          playlistId: 'PL1',
          playlistName: 'Theirs',
          cachedTracks: [_song('One'), _song('Two')],
        ));

    await tester.tap(find.bySemanticsLabel('More').first);
    await _settle(tester);
    await tester.tap(find.text('Select songs'));
    await _settle(tester);
    await tester.tap(_row('Two'));
    await _settle(tester);
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Play').last);
    expect(music.played.single.$1, ['One', 'Two']);
  });

  testWidgets('an artist shows five top songs until asked', (tester) async {
    final music = _Music()
      ..artist = ArtistDetailData(
        name: 'The Artist',
        heroImageUrl: '',
        topSongs: [for (var i = 0; i < 8; i++) _song('Song $i')],
        shelves: const [
          DetailShelf(title: 'Albums', items: [
            DetailShelfItem(
                title: 'Record',
                subtitle: '2008',
                browseId: 'MPREb_x',
                imageUrl: ''),
          ]),
        ],
      );
    await _show(tester, music,
        const M3ArtistPage(artistId: 'UCx', artistName: 'The Artist'),
        size: const Size(360, 2000));

    expect(_rows(tester), hasLength(5));
    expect(find.text('Latest release · Album · 2008'), findsOneWidget);
    await tester.tap(find.text('Show all'));
    await _settle(tester);
    expect(_rows(tester), hasLength(8));
  });

  for (final (name, rtl, reduced) in [
    ('large text, right to left', true, false),
    ('reduced motion', false, true),
  ]) {
    testWidgets('small screen, $name: nothing overflows', (tester) async {
      final music = _Music()..likeSong(_song('A rather long song title ' * 3));
      final id = await _playlist(music, ['One', 'Two']);
      for (final page in [
        _album(),
        M3OwnPlaylistPage(playlistId: id),
        const M3LikedSongsPage(),
      ]) {
        await _show(tester, music, page,
            size: const Size(360, 640),
            textScale: 1.3,
            rtl: rtl,
            reduced: reduced);
        expect(tester.takeException(), isNull);
        await tester.drag(
            find.byType(CustomScrollView).first, const Offset(0, -500));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  group('a menu that opens another sheet stays under it', () {
    Finder sheets() => find.byType(M3Sheet);

    Future<void> tap(WidgetTester tester, Finder what) async {
      await tester.ensureVisible(what);
      await tester.tap(what);
      await _settle(tester);
    }

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await _settle(tester);
    }

    Future<_Music> liked(WidgetTester tester) async {
      final music = _Music()
        ..likeSong(_song('Bravo'))
        ..likeSong(_song('Alpha'));
      // In the order liked: Alpha last, so it leads.
      await _showWithSheets(tester, music, const M3LikedSongsPage());
      await tap(tester, find.bySemanticsLabel('More'));
      return music;
    }

    testWidgets('a sort is adjusted and the menu shows it', (tester) async {
      await liked(tester);
      // What the menu's row shows as chosen.
      Finder chosen(String sort) => find.descendant(
          of: find.ancestor(
              of: find.text('Sort by'), matching: find.byType(M3SheetRow)),
          matching: find.text(sort));
      expect(chosen('Recently added'), findsOneWidget);
      await tap(tester, find.text('Sort by'));
      expect(sheets(), findsNWidgets(2));
      await tap(tester, find.text('Title').last);
      expect(sheets(), findsOneWidget);
      expect(chosen('Title'), findsOneWidget);
    });

    testWidgets('saving as a playlist closes both, leaving it closes one',
        (tester) async {
      final music = await liked(tester);
      await tap(tester, find.text('Save as playlist'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
      await tap(tester, find.text('Save as playlist'));
      await tester.enterText(find.byType(TextField).first, 'Kept');
      await tester.pump();
      await tap(tester, find.text('Save'));
      expect(music.userPlaylists.map((p) => p.name), contains('Kept'));
      expect(sheets(), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('an album: add to a playlist', (tester) async {
      final music = _Music();
      await _playlist(music, []);
      await _showWithSheets(tester, music, _album());
      await tap(tester, find.bySemanticsLabel('More'));
      await tap(tester, find.text('Add to a playlist'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
      await tap(tester, find.text('Add to a playlist'));
      await tap(tester, find.text('Mine').last);
      await tap(tester, find.text('Add to Mine'));
      expect(sheets(), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a playlist of your own: edit, and add songs', (tester) async {
      final music = _Music()..likeSong(_song('Zulu'));
      final id = await _playlist(music, ['Alpha']);
      await _showWithSheets(tester, music, M3OwnPlaylistPage(playlistId: id));
      await tap(tester, find.bySemanticsLabel('More'));
      for (final row in ['Edit details', 'Add songs']) {
        await tap(tester, find.text(row).last);
        expect(sheets(), findsNWidgets(2), reason: row);
        await back(tester);
        expect(sheets(), findsOneWidget, reason: row);
      }
      await tap(tester, find.text('Edit details'));
      await tester.enterText(find.byType(TextField).first, 'Ours');
      await tester.pump();
      await tap(tester, find.text('Save'));
      expect(music.playlistById(id)!.name, 'Ours');
      expect(sheets(), findsNothing);

      // Songs added finish the job; none added comes back.
      await tap(tester, find.bySemanticsLabel('More'));
      await tap(tester, find.text('Add songs').last);
      await tap(tester, find.text('Liked'));
      await tap(tester, find.bySemanticsLabel(RegExp('^Add Zulu')).first);
      await tap(tester, find.text('Done'));
      expect(sheets(), findsNothing);
    });

    Widget opener(void Function(BuildContext) open) => Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                  onPressed: () => open(context), child: const Text('open')),
            ),
          ),
        );

    testWidgets('a collection menu: add to a playlist', (tester) async {
      final music = _Music();
      await _playlist(music, []);
      await _showWithSheets(
          tester,
          music,
          opener((context) => showM3CollectionSheet(context,
              title: 'Record',
              subtitle: 'Album',
              loadTracks: () async => [_song('Alpha')])));
      await tap(tester, find.text('open'));
      await tap(tester, find.text('Add to a playlist'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
      await tap(tester, find.text('Add to a playlist'));
      await tap(tester, find.text('Mine'));
      await tap(tester, find.text('Add to Mine'));
      expect(sheets(), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('songs that arrive late do not close what is over the menu',
        (tester) async {
      final songs = Completer<List<Track>>();
      final music = _Music();
      await _showWithSheets(
          tester,
          music,
          opener((context) => showM3CollectionSheet(context,
              title: 'Record',
              subtitle: 'Album',
              artistName: 'One & Two',
              loadTracks: () => songs.future)));
      await tap(tester, find.text('open'));
      await tester.ensureVisible(find.text('Add to queue'));
      await tester.tap(find.text('Add to queue'));
      await tester.pump();
      await tap(tester, find.text('Go to artist'));
      songs.complete([_song('Alpha')]);
      await _settle(tester);
      expect(sheets(), findsNWidgets(2));
      expect(find.text('One'), findsOneWidget);
      expect(music.queue.map((t) => t.trackName), contains('Alpha'));
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a playlist menu: edit details', (tester) async {
      final music = _Music();
      final id = await _playlist(music, ['Alpha']);
      await _showWithSheets(
          tester,
          music,
          opener((context) =>
              showM3PlaylistMenu(context, music.playlistById(id)!)));
      await tap(tester, find.text('open'));
      await tap(tester, find.text('Edit details'));
      expect(sheets(), findsNWidgets(2));
      await back(tester);
      expect(sheets(), findsOneWidget);
      await tap(tester, find.text('Edit details'));
      await tester.enterText(find.byType(TextField).first, 'Ours');
      await tester.pump();
      await tap(tester, find.text('Save'));
      expect(music.playlistById(id)!.name, 'Ours');
      expect(sheets(), findsNothing);
    });
  });
}
