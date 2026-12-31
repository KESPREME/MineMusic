import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_empty.dart';
import 'package:music_streaming_app/m3/components/m3_search_field.dart';
import 'package:music_streaming_app/m3/pages/library/m3_downloads_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_import_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_library_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_local_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_playlists_page.dart';
import 'package:music_streaming_app/m3/pages/search/m3_search_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Track _song(String id, String name, {String artist = 'Ann'}) => Track(
      id: id,
      trackName: name,
      artistName: artist,
      albumName: 'Record',
      albumArtUrl: '',
      previewUrl: '/music/folder/$id.mp3',
      duration: const Duration(minutes: 3),
    );

class _Music extends MusicProvider {
  final log = <String>[];
  List<Track> downloaded = [];
  List<Track> running = [];
  List<Track> local = [];
  List<Track> results = [];
  bool denied = false;
  String words = '';
  SearchKind kind = SearchKind.songs;
  SearchPhase phase = SearchPhase.idle;

  @override
  Future<void> loadYouTubeLibraryPlaylists({bool force = false}) async {}
  @override
  Future<List<Track>> getDownloadedTracks() async => List.of(downloaded);
  @override
  bool isTrackDownloadedSync(String trackId) =>
      downloaded.any((t) => t.id == trackId);
  @override
  List<Track> get currentlyDownloadingTracks => running;
  @override
  List<Track> get downloadQueue => const [];
  @override
  void cancelDownload(String trackId) => log.add('cancel $trackId');
  @override
  Future<void> deleteDownloadedTrack(String trackId) async {
    log.add('delete $trackId');
    downloaded.removeWhere((t) => t.id == trackId);
  }

  @override
  List<Track> get localTracks => local;
  @override
  bool get localPermissionDenied => denied;
  @override
  bool get localLoadedOnce => true;
  @override
  bool get isLoadingLocal => false;
  @override
  Future<void> loadLocalMusicFiles({bool forceRescan = false}) async =>
      log.add('scan');
  @override
  Future<Uint8List?> localArtwork(String path, {int size = 200}) async => null;

  @override
  List<Track> get searchedTracks => results;
  List<Track> albums = [];
  @override
  List<Track> get albumSearchResults => albums;
  @override
  SearchPhase get searchPhase => phase;
  @override
  SearchKind get activeSearchKind => kind;
  @override
  String get activeSearchQuery => words;
  @override
  Future<void> commitSearch(String query, SearchKind kind,
      {bool forceRefresh = false}) async {
    log.add('search ${kind.name} $query');
    words = query;
    this.kind = kind;
    phase = results.isEmpty ? SearchPhase.empty : SearchPhase.results;
    notifyListeners();
  }

  @override
  Future<void> fetchSearchSuggestions(String query) async {}
  @override
  void rememberSearchQuery(String raw) {}
  @override
  Future<void> playOfflineTrack(Track track,
          {bool setContext = true,
          bool clearQueue = true,
          List<Track>? contextList,
          bool recordHistory = true,
          bool byListener = true}) async =>
      log.add('offline ${track.id}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Music music;
  late ThemeProvider themes;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null &&
          message.contains('Initialization complete') &&
          !ready.isCompleted) {
        ready.complete();
      }
    };
    music = _Music();
    themes = ThemeProvider();
    await ready.future
        .timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    music.log.clear();
    music.downloaded = [];
    music.running = [];
    music.local = [];
    music.results = [];
    music.denied = false;
    music.words = '';
    music.kind = SearchKind.songs;
    music.phase = SearchPhase.idle;
    for (final p in List<Playlist>.of(music.userPlaylists)) {
      music.deletePlaylistWithUndo(p.id);
    }
  });

  Future<void> pump(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(360, 640),
    double textScale = 1,
    bool rtl = false,
    bool settled = true,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
      ],
      child: MaterialApp(
        theme: M3Theme.build(
            scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
            black: false),
        builder: (context, child) => Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: child!,
        ),
        home: page,
      ),
    ));
    if (settled) await settle(tester);
  }

  testWidgets('library: tabs, grid and list keep every playlist',
      (tester) async {
    await music.createPlaylistWith(name: 'Morning');
    await music.createPlaylistWith(name: 'Night');
    await pump(tester, const M3LibraryPage(), size: const Size(400, 900));
    expect(find.text('Liked songs'), findsOneWidget);
    expect(find.text('On this phone'), findsOneWidget);

    await tester.tap(find.text('Playlists').first);
    await settle(tester);
    expect(find.text('Morning'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('List view'));
    await tester.pump(const Duration(milliseconds: 50));
    // Turned back while still moving.
    await tester.tap(find.bySemanticsLabel('Grid view'));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('List view'));
    await settle(tester);
    expect(find.text('Morning'), findsOneWidget);
    expect(find.text('Night'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('library fits a small phone, large text, right to left',
      (tester) async {
    await music.createPlaylistWith(name: 'A very long playlist name here');
    await pump(tester, const M3LibraryPage(), textScale: 1.3, rtl: true);
    await tester.drag(
        find.byType(CustomScrollView).first, const Offset(0, -500));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlists: a song inside is found, and the menu deletes',
      (tester) async {
    await music.createPlaylistWith(
        name: 'Road', tracks: [_song('a', 'Borderline')]);
    await music.createPlaylistWith(name: 'Other');
    await pump(tester, const M3PlaylistsPage(), size: const Size(400, 900));
    await tester.enterText(find.byType(TextField), 'border');
    await settle(tester);
    expect(find.textContaining('Contains "Borderline"'), findsOneWidget);
    expect(find.text('Other'), findsNothing);

    await tester.tap(find.bySemanticsLabel('More for Road'));
    await settle(tester);
    await tester.scrollUntilVisible(find.text('Delete playlist'), 100,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('Delete playlist'));
    await settle(tester);
    expect(music.userPlaylists.map((p) => p.name), ['Other']);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(music.userPlaylists, hasLength(2));
  });

  testWidgets('downloads: cancel, select, remove after a yes',
      (tester) async {
    music.downloaded = [_song('a', 'First'), _song('b', 'Second')];
    music.running = [_song('c', 'Coming')];
    await pump(tester, const M3DownloadsPage(), size: const Size(400, 900));
    expect(find.text('Downloading'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Cancel download of Coming'));
    expect(music.log, contains('cancel c'));

    await tester.longPress(find.text('First'));
    await settle(tester);
    expect(find.text('1 selected'), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Remove'));
    await settle(tester);
    expect(find.text('Remove this download?'), findsOneWidget);
    await tester.tap(find.text('Remove').last);
    await settle(tester);
    expect(music.log, contains('delete a'));
    expect(find.text('First'), findsNothing);
  });

  testWidgets('downloads: empty says how to get some', (tester) async {
    await pump(tester, const M3DownloadsPage(), textScale: 1.3);
    expect(find.text('Nothing downloaded yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on this phone: a group opens in place and back closes it',
      (tester) async {
    music.local = [_song('a', 'First'), _song('b', 'Second', artist: 'Bo')];
    await pump(tester, const M3LocalPage(), size: const Size(400, 900));
    await tester.tap(find.text('Artists'));
    await settle(tester);
    await tester.tap(find.text('Bo'));
    await settle(tester);
    expect(find.text('Second'), findsOneWidget);
    expect(find.text('First'), findsNothing);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Ann'), findsOneWidget);
  });

  testWidgets('on this phone: access refused offers to allow it',
      (tester) async {
    music.denied = true;
    await pump(tester, const M3LocalPage(), textScale: 1.3);
    await tester.ensureVisible(find.text('Allow access'));
    await settle(tester);
    music.log.clear();
    await tester.tap(find.text('Allow access'));
    expect(music.log, contains('scan'));
    expect(find.text('Open settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('import: a wrong link is said', (tester) async {
    await pump(tester, const M3ImportPage(configured: false),
        size: const Size(400, 900));
    await tester.enterText(find.byType(TextField), 'not a link');
    await tester.pump();
    await tester.tap(find.text('Import'));
    await settle(tester);
    expect(find.textContaining('does not look like'), findsOneWidget);
  });

  testWidgets('search: typing searches, a chip changes the kind',
      (tester) async {
    music.results = [_song('a', 'Best'), _song('b', 'Next')];
    await pump(tester, const M3SearchPage(), size: const Size(400, 900));
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(
        find.descendant(
            of: find.byType(M3SearchField), matching: find.byType(TextField)),
        'song');
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(music.log, contains('search songs song'));
    expect(find.bySemanticsLabel(RegExp('Top result, Best')), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
    await tester.tap(find.text('Albums'));
    await settle(tester);
    expect(music.log, contains('search albums song'));
    expect(find.text('No albums found'), findsOneWidget);
  });

  testWidgets('search: until the recents are read, nothing says there are none',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'recent_searches': ['one', 'two'],
    });
    final seen = <bool>[];
    await pump(tester, const M3SearchPage(), settled: false);
    for (var i = 0; i < 20; i++) {
      seen.add(find.byType(M3Empty).evaluate().isNotEmpty);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(seen, everyElement(isFalse));
    expect(find.text('one'), findsOneWidget);
    await settle(tester);
  });

  testWidgets('search opened by a link: what it leads to goes on top of it',
      (tester) async {
    music.albums = [_song('MPREb_x', 'Found')];
    addTearDown(() => music.albums = []);
    await pump(
      tester,
      Navigator(
        key: mainNavigatorKey,
        onGenerateRoute: (_) =>
            MaterialPageRoute<void>(builder: (_) => const Text('shell')),
      ),
      size: const Size(400, 900),
    );
    final root =
        Navigator.of(tester.element(find.text('shell')), rootNavigator: true);
    unawaited(root.push(
        MaterialPageRoute<void>(builder: (_) => const M3SearchPage())));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'found');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('Albums'));
    await settle(tester);
    await tester.tap(find.text('Found').first);
    await settle(tester);
    expect(mainNavigatorKey.currentState!.canPop(), isFalse);
    expect(find.byType(M3SearchPage), findsNothing);
    root.popUntil((r) => r.isFirst);
    await settle(tester);
  });

  testWidgets('search: recents can be removed and cleared', (tester) async {
    SharedPreferences.setMockInitialValues({
      'recent_searches': ['one', 'two'],
    });
    await pump(tester, const M3SearchPage(), textScale: 1.3, rtl: true);
    expect(find.text('one'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Remove one'));
    await settle(tester);
    expect(find.text('one'), findsNothing);
    await tester.tap(find.text('Clear all'));
    await settle(tester);
    expect(find.text('two'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search: the library source finds local songs', (tester) async {
    music.local = [_song('a', 'Kept')];
    await pump(tester, const M3SearchPage(), size: const Size(400, 900));
    await tester.tap(find.text('Your library'));
    await tester.enterText(find.byType(TextField), 'kep');
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(find.text('Kept'), findsOneWidget);
  });
}

/// Long enough for springs and sheets; a waiting shape never settles.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
