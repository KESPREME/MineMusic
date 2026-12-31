import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/user_playlist_detail_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/artist_picker_sheet.dart';
import 'package:music_streaming_app/widgets/collection/collection_kit.dart';
import 'package:music_streaming_app/widgets/collection_options_sheet.dart';
import 'package:music_streaming_app/widgets/glass_circle_button.dart';
import 'package:music_streaming_app/widgets/glass_options_sheet.dart';
import 'package:music_streaming_app/widgets/playlist/add_songs_sheet.dart';
import 'package:music_streaming_app/widgets/playlist/add_to_playlist_sheet.dart';
import 'package:music_streaming_app/widgets/playlist/playlist_edit_sheet.dart';
import 'package:music_streaming_app/widgets/song_sheet_plan.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "More options": what a row does, it does once, to what is there now, and it
/// says what happened.
Track _t(String id, {String artist = 'Artist'}) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: artist,
      albumName: 'Record',
      albumArtUrl: '',
      previewUrl: '',
    );

class _P extends MusicProvider {
  final log = <String>[];
  final downloadedIds = <String>{};

  @override
  bool isTrackDownloadedSync(String trackId) => downloadedIds.contains(trackId);

  @override
  Future<void> downloadTracks(List<Track> tracks, {bool skipDownloaded = true}) async =>
      log.add('download ${tracks.map((t) => t.id).join(',')}');

  @override
  Future<void> playTrack(Track track,
          {String? playlistId,
          List<Track>? playlistTracks,
          bool setContext = true,
          bool clearQueue = true,
          bool prefetchMetadata = true,
          bool recordHistory = true, bool byListener = true}) async =>
      log.add('play ${(playlistTracks ?? [track]).map((t) => t.id).join(',')}');

  @override
  void addListToQueue(List<Track> tracks) => log.add('queue ${tracks.length}');

  @override
  void addToQueue(Track track) => log.add('queue ${track.id}');

  @override
  void setSleepTimer(int minutes) => log.add('sleep $minutes');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _P p;
  late ThemeProvider themes;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null && msg.contains('Initialization complete') && !ready.isCompleted) ready.complete();
    };
    p = _P();
    themes = ThemeProvider();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    ModalRouteTracker.debugReset();
    p.log.clear();
    p.downloadedIds.clear();
    p.setHideMiniPlayer(false);
    for (final pl in List<Playlist>.of(p.userPlaylists)) {
      p.deletePlaylistWithUndo(pl.id);
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  /// A page with one below it, so a second pop has something to take.
  Future<void> page(WidgetTester tester, WidgetBuilder builder) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(tester.view.reset);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: p),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
      ],
      child: MaterialApp(
        navigatorKey: nav,
        theme: GlassTheme.build(AccentColors.peach),
        home: const Scaffold(body: Text('below')),
      ),
    ));
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: builder)));
    await settle(tester);
  }

  Future<void> opener(WidgetTester tester, void Function(BuildContext) open) async {
    await page(
      tester,
      (_) => Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(onPressed: () => open(context), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  /// Two taps before a frame is drawn: two fingers, or a slow frame.
  Future<void> twice(WidgetTester tester, Finder row) async {
    await tester.ensureVisible(row);
    await settle(tester);
    await tester.tap(row);
    await tester.tap(row, warnIfMissed: false);
    await settle(tester);
    expect(tester.takeException(), isNull);
  }

  // Flutter's Navigator absorbs taps from the moment a route is popped; these
  // hold that the sheets rely on it correctly.
  group('a second tap does nothing:', () {
    testWidgets('a collection row', (tester) async {
      var ran = 0;
      await opener(
        tester,
        (c) => showCollectionSheet<void>(c, (_) => [SheetRow(icon: Icons.add, label: 'Do', onTap: () => ran++)]),
      );
      await twice(tester, find.text('Do'));
      expect(find.text('open'), findsOneWidget, reason: 'the page under the sheet was closed too');
      expect(ran, 1);
    });

    testWidgets('an album or playlist sheet', (tester) async {
      await opener(
        tester,
        (c) => showCollectionOptionsSheet(c,
            title: 'Album', subtitle: '', artworkUrl: '', collectionId: '', loadTracks: () async => [_t('a')]),
      );
      await twice(tester, find.text('Add to queue'));
      expect(find.text('open'), findsOneWidget);
      expect(p.log, ['queue 1']);
    });

    testWidgets('a row a playlist adds to that sheet', (tester) async {
      var ran = 0;
      await opener(
        tester,
        (c) => showCollectionOptionsSheet(c,
            title: 'Album',
            subtitle: '',
            artworkUrl: '',
            collectionId: '',
            loadTracks: () async => [_t('a')],
            extraRows: [CollectionSheetRow(icon: Icons.add, label: 'Extra', onTap: (_) async => ran++)]),
      );
      await twice(tester, find.text('Extra'));
      expect(find.text('open'), findsOneWidget);
      expect(ran, 1);
    });

    testWidgets('a song sheet row', (tester) async {
      await opener(tester, (c) => GlassOptionsSheet.show(c, track: _t('a'), origin: SongSheetOrigin.generic));
      await twice(tester, find.text('Sleep Timer'));
      expect(find.text('open'), findsOneWidget);
      expect(find.text('15 Minutes'), findsOneWidget);

      await twice(tester, find.text('15 Minutes'));
      expect(find.text('open'), findsOneWidget);
      expect(p.log, ['sleep 15']);
    });

    testWidgets('a playlist page sheet row', (tester) async {
      await opener(tester, (c) => GlassPlaylistOptionsSheet.show(c, playlistName: 'Mix', tracks: [_t('a')]));
      await twice(tester, find.text('Add All to Queue'));
      expect(find.text('open'), findsOneWidget);
      expect(p.log, ['queue a']);
    });

    testWidgets('the artist picker', (tester) async {
      await opener(tester, (c) => ArtistPickerSheet.showIfNeeded(c, p, 'One & Two'));
      await tester.tap(find.text('One'));
      await tester.tap(find.text('Two'), warnIfMissed: false);
      // The artist page it opens is not what is under test.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      tester.takeException();
      expect(find.text('below'), findsNothing);
      expect(find.text('open', skipOffstage: false), findsOneWidget, reason: 'the page it came from was closed');
    });
  });

  group('the playlist page sheet:', () {
    Future<void> open(WidgetTester tester, List<Track> tracks) =>
        opener(tester, (c) => GlassPlaylistOptionsSheet.show(c, playlistName: 'Mix', tracks: tracks));

    testWidgets('says so when everything is already downloaded', (tester) async {
      p.downloadedIds.add('a');
      await open(tester, [_t('a')]);
      await tester.tap(find.text('Download Playlist'));
      await settle(tester);
      expect(find.text('Already downloaded'), findsOneWidget);
      expect(p.log, isEmpty);
    });

    testWidgets('counts only the songs it will download', (tester) async {
      p.downloadedIds.add('a');
      await open(tester, [_t('a'), _t('b')]);
      await tester.tap(find.text('Download Playlist'));
      await settle(tester);
      expect(find.text('Downloading 1 song'), findsOneWidget);
      expect(p.log, ['download b']);
    });

    testWidgets('has nothing to download or queue while the page has no songs', (tester) async {
      await open(tester, const []);
      await tester.tap(find.text('Add All to Queue'));
      await settle(tester);
      expect(find.text('No songs here yet'), findsOneWidget);
      expect(find.textContaining('Added 0'), findsNothing);
    });

    testWidgets('leaves a hidden mini player hidden', (tester) async {
      p.setHideMiniPlayer(true);
      await open(tester, [_t('a')]);
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(p.hideMiniPlayer, isTrue);
    });

    testWidgets('brings a shown mini player back', (tester) async {
      await open(tester, [_t('a')]);
      expect(p.hideMiniPlayer, isTrue);
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(p.hideMiniPlayer, isFalse);
    });
  });

  testWidgets('an album sheet counts only the songs it will download', (tester) async {
    p.downloadedIds.add('a');
    await opener(
      tester,
      (c) => showCollectionOptionsSheet(c,
          title: 'Album', subtitle: '', artworkUrl: '', collectionId: '', loadTracks: () async => [_t('a')]),
    );
    await tester.tap(find.text('Download'));
    await settle(tester);
    expect(find.text('Already downloaded'), findsOneWidget);
    expect(p.log, isEmpty);
  });

  testWidgets('Go to artist works after the row that opened the sheet is gone', (tester) async {
    final shown = ValueNotifier(true);
    addTearDown(shown.dispose);
    await page(
      tester,
      (_) => Scaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: shown,
          builder: (_, on, __) => on
              ? Builder(
                  builder: (row) => TextButton(
                    onPressed: () => GlassOptionsSheet.show(row,
                        track: _t('a', artist: 'One & Two'), origin: SongSheetOrigin.generic),
                    child: const Text('row'),
                  ),
                )
              : const SizedBox(),
        ),
      ),
    );
    await tester.tap(find.text('row'));
    await settle(tester);
    shown.value = false; // the list moved on under the sheet
    await settle(tester);
    await tester.ensureVisible(find.text('Go to artist'));
    await settle(tester);
    await tester.tap(find.text('Go to artist'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Two'), findsOneWidget, reason: 'the picker did not open');
  });

  // `excludeSemantics` drops the child's tap, so the node has to carry its own.
  group('a screen reader can press', () {
    void canPress(WidgetTester tester, Pattern label) {
      final data = tester.getSemantics(find.bySemanticsLabel(label)).getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: '$label cannot be activated');
    }

    testWidgets('the album and playlist sheet', (tester) async {
      final handle = tester.ensureSemantics();
      await opener(
        tester,
        (c) => showCollectionOptionsSheet(c,
            title: 'Album', subtitle: '', artworkUrl: '', collectionId: '', loadTracks: () async => [_t('a')]),
      );
      for (final label in ['Play', 'Shuffle', 'Play next', 'Add to queue', 'Download']) {
        canPress(tester, label);
      }
      handle.dispose();
    });

    testWidgets('the song sheet', (tester) async {
      final handle = tester.ensureSemantics();
      await opener(tester, (c) => GlassOptionsSheet.show(c, track: _t('a'), origin: SongSheetOrigin.generic));
      for (final label in ['Play next', 'Add to queue', 'Share', 'Like']) {
        canPress(tester, label);
      }
      handle.dispose();
    });

    testWidgets('add to playlist', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.runAsync(() => p.createPlaylistWith(name: 'Mix'));
      await opener(tester, (c) => showAddToPlaylistSheet(c, [_t('a')]));
      canPress(tester, 'New playlist');
      canPress(tester, RegExp('^Mix, '));
      handle.dispose();
    });

    testWidgets('add songs and the cover in the editor', (tester) async {
      final handle = tester.ensureSemantics();
      late Playlist pl;
      await tester.runAsync(() async => pl = (await p.createPlaylistWith(name: 'Mix', tracks: [_t('a')]))!);
      await opener(tester, (c) => showPlaylistEditSheet(c, existing: pl));
      canPress(tester, 'Change image');
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      p.toggleLike(_t('z'));
      await opener(tester, (c) => showAddSongsSheet(c, pl.id));
      await tester.tap(find.text('Liked'));
      await settle(tester);
      canPress(tester, RegExp('^Add Song z'));
      handle.dispose();
    });
  });

  group('a menu acts on the playlist as it is now:', () {
    // The page's own button, not a song row's.
    final pageMenu = find.byWidgetPredicate((w) => w is GlassCircleButton && w.semanticLabel == 'More options');

    Future<Playlist> make() async =>
        (await p.createPlaylistWith(name: 'Mix', tracks: [_t('a'), _t('b')]))!;

    testWidgets('the list: a song removed while the menu was open is not played', (tester) async {
      late Playlist pl;
      await tester.runAsync(() async => pl = await make());
      await page(tester, (_) => const UserPlaylistScreen());
      await tester.longPress(find.text('Mix'));
      await settle(tester);
      p.removeTracksFromPlaylist(pl.id, ['a']);
      await tester.tap(find.text('Play'));
      await settle(tester);
      expect(p.log, ['play b']);
    });

    testWidgets('the list: a deleted playlist is not played, and it says why', (tester) async {
      late Playlist pl;
      await tester.runAsync(() async => pl = await make());
      await page(tester, (_) => const UserPlaylistScreen());
      await tester.longPress(find.text('Mix'));
      await settle(tester);
      p.deletePlaylistWithUndo(pl.id);
      await tester.tap(find.text('Play'));
      await settle(tester);
      expect(p.log, isEmpty);
      expect(find.text('That playlist was deleted'), findsOneWidget);
    });

    testWidgets('its page: all of it is queued, with what came back meanwhile', (tester) async {
      late Playlist pl;
      await tester.runAsync(() async => pl = await make());
      final removed = p.removeTracksFromPlaylist(pl.id, ['a']);
      await page(tester, (_) => UserPlaylistDetailScreen(playlistId: pl.id));
      await tester.tap(pageMenu);
      await settle(tester);
      p.restorePlaylistTracks(pl.id, removed); // Undo
      await tester.ensureVisible(find.text('Add all to queue'));
      await tester.tap(find.text('Add all to queue'));
      await settle(tester);
      expect(p.log, ['queue a', 'queue b']);
    });

    testWidgets('its page: deleted while the menu is open, the page still leaves', (tester) async {
      late Playlist pl;
      await tester.runAsync(() async => pl = await make());
      await page(tester, (_) => UserPlaylistDetailScreen(playlistId: pl.id));
      await tester.tap(pageMenu);
      await settle(tester);
      p.deletePlaylistWithUndo(pl.id);
      await settle(tester);
      await tester.tapAt(const Offset(20, 20)); // the barrier
      await settle(tester);
      expect(find.text('below'), findsOneWidget, reason: 'stranded on an empty page');
    });
  });
}
