// What the Quick Access screens cost with a large library: rows built on the
// first frame and after a scroll, work redone by a rebuild that changed
// nothing, synchronous file calls, and the sizes pictures are decoded at.
//
// Scans are counted through the data itself (a song or playlist that counts its
// reads), so nothing in lib/ is instrumented. Run with
// --dart-define=PERF_REPORT=true to print the numbers without asserting them.

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_detail_art.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_liked_page.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_own_playlist_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_downloads_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_local_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_playlists_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/home/home_view_mode.dart';
import 'package:music_streaming_app/screens/home_screen.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/downloaded_songs_screen.dart';
import 'package:music_streaming_app/screens/liked_songs_screen.dart';
import 'package:music_streaming_app/screens/local_music_screen.dart';
import 'package:music_streaming_app/screens/queue_screen.dart';
import 'package:music_streaming_app/screens/search_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_detail_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_screen.dart';
import 'package:music_streaming_app/services/innertube/library_playlists_parser.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

const bool _reportOnly = bool.fromEnvironment('PERF_REPORT');

void report(String name, Object value, [Object? matcher]) {
  // ignore: avoid_print
  print('PERF $name = $value');
  if (!_reportOnly && matcher != null) {
    expect(value, matcher, reason: name);
  }
}

/// Reads of a song's names (a rebuild reads them for the rows on screen, a scan
/// for every song) and of its id.
int songReads = 0;
int idReads = 0;

class CountedTrack extends Track {
  CountedTrack(int i)
      : super(
          id: 'song$i',
          trackName: 'Song ${(i * 7919) % 10000} number $i',
          artistName: 'Artist ${i % 40}',
          albumName: 'Album ${i % 60}',
          previewUrl: '/music/folder${i % 20}/$i.mp3',
          duration: const Duration(minutes: 3),
        );

  @override
  String get albumName {
    songReads++;
    return super.albumName;
  }

  @override
  String get trackName {
    songReads++;
    return super.trackName;
  }

  @override
  String get artistName {
    songReads++;
    return super.artistName;
  }

  @override
  String get id {
    idReads++;
    return super.id;
  }
}

/// A playlist's songs, counting every one that is looked at.
class CountedSongs extends ListBase<Track> {
  CountedSongs(this._songs);

  final List<Track> _songs;
  static int reads = 0;

  @override
  int get length => _songs.length;
  @override
  set length(int value) => throw UnsupportedError('read only');
  @override
  Track operator [](int index) {
    reads++;
    return _songs[index];
  }

  @override
  void operator []=(int index, Track value) =>
      throw UnsupportedError('read only');
}

/// Reads of `pinned`: the sort's first question, per comparison.
int sortReads = 0;

class CountedPlaylist extends Playlist {
  CountedPlaylist(int i)
      : super(
          id: 'pl_$i',
          name: 'Playlist ${(i * 7919) % 1000}',
          imageUrl: '',
          updatedAtMs: (i * 37) % 500,
          tracks: CountedSongs([for (var s = 0; s < 20; s++) CountedTrack(s)]),
        );

  @override
  bool get pinned {
    sortReads++;
    return super.pinned;
  }
}

class Lib extends MusicProvider {
  List<Playlist> lists = [];
  List<YouTubeLibraryPlaylist> yt = [];
  List<Track> liked = [];
  List<Track> downloaded = [];
  List<Track> local = [];
  List<Track> running = [];
  List<Track> waiting = [];
  List<Track> collection = [];
  final Map<String, double> progress = {};
  final ValueNotifier<int> ticks = ValueNotifier(0);
  Set<String> onPhone = {};
  bool playing = false;
  bool scanned = true;
  int scans = 0;

  void announce() => notifyListeners();

  @override
  bool get isPlaying => playing;
  @override
  List<Playlist> get userPlaylists => List.unmodifiable(lists);
  @override
  Playlist? playlistById(String id) {
    for (final p in lists) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  Future<void> loadYouTubeLibraryPlaylists({bool force = false}) async {}
  @override
  List<YouTubeLibraryPlaylist> get youtubeLibraryPlaylists => yt;
  @override
  YouTubeLibraryStatus get youtubeLibraryStatus => yt.isEmpty
      ? YouTubeLibraryStatus.signedOut
      : YouTubeLibraryStatus.ready;
  @override
  List<Track> get likedSongs => List.unmodifiable(liked);
  @override
  bool isSongLiked(String trackId) => false;
  @override
  bool isTrackDownloadedSync(String trackId) => onPhone.contains(trackId);
  @override
  Future<List<Track>> getDownloadedTracks() async => downloaded;
  @override
  List<Track> get currentlyDownloadingTracks => List.unmodifiable(running);
  @override
  List<Track> get downloadQueue => List.unmodifiable(waiting);
  @override
  Map<String, double> get downloadProgress => Map.unmodifiable(progress);
  @override
  Listenable get downloadProgressChanges => ticks;
  @override
  List<Track> get localTracks => List.unmodifiable(local);
  @override
  bool get localLoadedOnce => scanned;
  @override
  bool get isLoadingLocal => false;
  @override
  bool get localPermissionDenied => false;
  @override
  Future<void> loadLocalMusicFiles({bool forceRescan = false}) async => scans++;
  @override
  Future<Uint8List?> localArtwork(String path, {int size = 200}) async => null;
  @override
  List<Track> get upcomingCollection => collection;
}

class HomeLib extends MockMusicProvider {
  HomeLib() : super(loggedIn: true);

  @override
  bool get isHomeLoading => false;
  @override
  bool get isHomeLoadExhausted => false;
  @override
  bool get isLoadingMoreHome => false;
  @override
  bool get canLoadMoreHome => false;
}

/// Element builds by widget type name since [install].
final Map<String, int> builds = {};

void countBuilds() {
  builds.clear();
  debugOnRebuildDirtyWidget = (element, _) {
    final name = element.widget.runtimeType.toString();
    builds[name] = (builds[name] ?? 0) + 1;
  };
}

int built(String name) => builds[name] ?? 0;

int _syncFileCalls = 0;

class _File implements File {
  _File(this.path);
  @override
  final String path;
  @override
  int lengthSync() {
    _syncFileCalls++;
    return 1000;
  }

  @override
  bool existsSync() {
    _syncFileCalls++;
    return true;
  }

  @override
  DateTime lastModifiedSync() {
    _syncFileCalls++;
    return DateTime(2026);
  }

  @override
  Future<int> length() async => 1000;
  @override
  Future<bool> exists() async => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

base class _Files extends IOOverrides {
  @override
  File createFile(String path) => _File(path);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Lib music;
  late HomeLib home;
  late ThemeProvider themes;

  setUpAll(() async {
    UserPlaylistDetailScreen.defaultUsePalette = false;
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null &&
          msg.contains('Initialization complete') &&
          !ready.isCompleted) {
        ready.complete();
      }
    };
    music = Lib();
    // Built here: its timers must not belong to a test's fake clock.
    home = HomeLib();
    themes = ThemeProvider();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    music
      ..lists = []
      ..yt = []
      ..liked = []
      ..downloaded = []
      ..local = []
      ..running = []
      ..waiting = []
      ..collection = []
      ..onPhone = {}
      ..playing = false
      ..scanned = true
      ..scans = 0;
    music.progress.clear();
    music.downloads.metadata.clear();
  });

  Future<void> pump(WidgetTester tester, Widget home, {bool m3 = false}) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    countBuilds();
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
      ],
      child: MaterialApp(
        theme: m3
            ? M3Theme.build(
                scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
                black: false)
            : GlassTheme.build(AccentColors.peach),
        home: home,
      ),
    ));
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// Jumps the page's own scroll view and returns the rows that had to be built.
  Future<void> scroll(WidgetTester tester, double to) async {
    final state = tester.state<ScrollableState>(find
        .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byType(Scrollable))
        .first);
    state.position.jumpTo(to);
    await tester.pump();
    await settle(tester);
  }

  /// A rebuild of [screen] with nothing changed.
  Future<void> again(WidgetTester tester, Type screen) async {
    songReads = 0;
    idReads = 0;
    sortReads = 0;
    CountedSongs.reads = 0;
    tester.element(find.byType(screen)).markNeedsBuild();
    await tester.pump();
  }

  YouTubeLibraryPlaylist yt(int i) => YouTubeLibraryPlaylist(
      browseId: 'VL$i',
      title: 'Cloud $i',
      subtitle: '',
      thumbnailUrl: 'https://example.com/yt$i.jpg');

  testWidgets('glass Your playlists, 500 + 200 from YouTube', (tester) async {
    music.lists = [for (var i = 0; i < 500; i++) CountedPlaylist(i)];
    music.yt = [for (var i = 0; i < 200; i++) yt(i)];
    await pump(tester, const UserPlaylistScreen());
    report('playlists.glass.firstFrame.rows', built('_PlaylistRow'),
        lessThan(20));
    report('playlists.glass.firstFrame.youtubeCovers', built('_YouTubeCover'),
        0);
    await settle(tester);

    await again(tester, UserPlaylistScreen);
    report('playlists.glass.rebuild.sortReads', sortReads, lessThan(20));
    report('playlists.glass.rebuild.songReads', CountedSongs.reads,
        lessThan(20));

    countBuilds();
    await scroll(tester, 3000);
    report('playlists.glass.scroll.rows', built('_PlaylistRow'), lessThan(60));

    // Down to the YouTube section.
    countBuilds();
    final position = tester
        .state<ScrollableState>(find
            .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable))
            .first)
        .position;
    for (var i = 0; i < 40 && built('_YouTubeCover') == 0; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    await settle(tester);
    // Jumping to the end builds what it passes: printed, not bounded.
    report('playlists.glass.toEnd.youtubeCovers', built('_YouTubeCover'));
    final images = tester.widgetList<CachedNetworkImage>(find.byWidgetPredicate(
        (w) => w is CachedNetworkImage && w.imageUrl.contains('/yt')));
    final decode = {
      for (final i in images) '${i.memCacheWidth}x${i.memCacheHeight}'
    };
    report('playlists.glass.youtubeDecode', decode.join(','), 'nullx160');
  });

  testWidgets('Material You Your playlists, 500', (tester) async {
    music.lists = [for (var i = 0; i < 500; i++) CountedPlaylist(i)];
    CountedSongs.reads = 0;
    await pump(tester, const M3PlaylistsPage(), m3: true);
    report('playlists.m3.firstFrame.songReads', CountedSongs.reads,
        lessThan(600));
    await settle(tester);
    await again(tester, M3PlaylistsPage);
    report('playlists.m3.rebuild.sortReads', sortReads, lessThan(20));
    report('playlists.m3.rebuild.songReads', CountedSongs.reads, lessThan(20));
    countBuilds();
    await scroll(tester, 2000);
    report('playlists.m3.scroll.rows', built('M3TrackRow'), lessThan(60));
  });

  for (final m3 in [false, true]) {
    final look = m3 ? 'm3' : 'glass';
    final row = m3 ? 'M3TrackRow' : 'CollectionTrackRow';
    final Type page = m3 ? M3LikedSongsPage : LikedSongsScreen;

    testWidgets('$look Liked songs, 2000', (tester) async {
      music.liked = [for (var i = 0; i < 2000; i++) CountedTrack(i)];
      await pump(
          tester, m3 ? const M3LikedSongsPage() : const LikedSongsScreen(),
          m3: m3);
      report('liked.$look.firstFrame.rows', built(row), lessThan(20));
      await settle(tester);
      await again(tester, page);
      report('liked.$look.rebuild.songReads', songReads, lessThan(100));
      countBuilds();
      await scroll(tester, 5000);
      // A jump builds the rows it passes; it must not build the whole list.
      report('liked.$look.scroll.rows', built(row), lessThan(100));
    });

    testWidgets('$look Local files, 2000 songs, albums view', (tester) async {
      music.local = [for (var i = 0; i < 2000; i++) CountedTrack(i)];
      await pump(tester, m3 ? const M3LocalPage() : const LocalMusicScreen(),
          m3: m3);
      await settle(tester);
      report('local.$look.firstFrame.rows', built(row), lessThan(20));
      await tester.tap(find.text('Albums'));
      await settle(tester);
      await again(tester, m3 ? M3LocalPage : LocalMusicScreen);
      report('local.$look.rebuild.songReads', songReads, lessThan(100));
    });

    testWidgets('$look Local files scan waits for the page to arrive',
        (tester) async {
      music.scanned = false;
      final nav = GlobalKey<NavigatorState>();
      await pump(tester, Navigator(key: nav, onGenerateRoute: (_) {
        return MaterialPageRoute<void>(builder: (_) => const Scaffold());
      }), m3: m3);
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(
          builder: (_) =>
              m3 ? const M3LocalPage() : const LocalMusicScreen())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      report('local.$look.scansMidTransition', music.scans, 0);
      await settle(tester);
      report('local.$look.scansAfterArrival', music.scans, 1);
    });
  }

  Map<String, dynamic> meta(int i) => {'filePath': '/dl/$i.mp3'};

  testWidgets('Material You Downloads, 300 and 40 waiting', (tester) async {
    music.downloaded = [for (var i = 0; i < 300; i++) CountedTrack(i)];
    for (var i = 0; i < 300; i++) {
      music.downloads.metadata['song$i'] = meta(i);
    }
    music.running = [for (var i = 400; i < 403; i++) CountedTrack(i)];
    music.waiting = [for (var i = 500; i < 540; i++) CountedTrack(i)];
    await IOOverrides.runWithIOOverrides(() async {
      _syncFileCalls = 0;
      await pump(tester, const M3DownloadsPage(), m3: true);
      await settle(tester);
      report('downloads.m3.syncFileCalls', _syncFileCalls, 0);
      report('downloads.m3.firstLoad.waitingRows', built('_Running'),
          lessThan(30));
      await again(tester, M3DownloadsPage);
      report('downloads.m3.rebuild.songReads', songReads, lessThan(100));
      countBuilds();
      music.progress['song400'] = .5;
      music.ticks.value++;
      await tester.pump();
      report('downloads.m3.progressTick.rows', built('_Running'), 1);
    }, _Files());
  });

  testWidgets('glass Downloaded, 300, sorted by title', (tester) async {
    music.downloaded = [for (var i = 0; i < 300; i++) CountedTrack(i)];
    await pump(tester, const DownloadedSongsScreen());
    await settle(tester);
    report('downloads.glass.firstFrame.rows', built('CollectionTrackRow'),
        lessThan(20));
    await tester.tap(find.text('Recently downloaded'));
    await settle(tester);
    await tester.tap(find.text('Title'));
    await settle(tester);
    await again(tester, DownloadedSongsScreen);
    report('downloads.glass.rebuild.songReads', songReads, lessThan(100));
  });

  testWidgets('glass playlist page, 2000 songs', (tester) async {
    music.lists = [
      Playlist(
          id: 'pl_big',
          name: 'Big',
          imageUrl: '',
          tracks: CountedSongs([for (var i = 0; i < 2000; i++) CountedTrack(i)])),
    ];
    await pump(
        tester, const UserPlaylistDetailScreen(playlistId: 'pl_big'));
    report('detail.glass.firstFrame.rows', built('CollectionTrackRow'),
        lessThan(20));
    await settle(tester);
    // The first rebuild indexes the rows for the list, once.
    await again(tester, UserPlaylistDetailScreen);
    await again(tester, UserPlaylistDetailScreen);
    report('detail.glass.rebuild.songReads', CountedSongs.reads, lessThan(40));
  });

  testWidgets('Material You playlist page, 2000 songs', (tester) async {
    music.lists = [
      Playlist(
          id: 'pl_big',
          name: 'Big',
          imageUrl: '',
          tracks: CountedSongs([for (var i = 0; i < 2000; i++) CountedTrack(i)])),
    ];
    await pump(tester, const M3OwnPlaylistPage(playlistId: 'pl_big'), m3: true);
    await settle(tester);
    await again(tester, M3OwnPlaylistPage);
    await again(tester, M3OwnPlaylistPage);
    report('detail.m3.rebuild.songReads', CountedSongs.reads, lessThan(100));
  });

  testWidgets('glass queue, 1000 songs coming from a collection',
      (tester) async {
    music.collection = [for (var i = 0; i < 1000; i++) CountedTrack(i)];
    await pump(tester, const QueueScreen());
    await settle(tester);
    await scroll(tester, 40000);
    await again(tester, QueueScreen);
    report('queue.glass.rebuildAtRow600.idReads', idReads, lessThan(3000));
  });

  testWidgets('glass Home, 14 shelves', (tester) async {
    home.setTestHomeFeed(HomeFeed(
        fetchedAt: DateTime(2026),
        source: 'ytm_home',
        sections: [
          for (var s = 0; s < 14; s++)
            HomeSection(
              id: 'shelf$s',
              title: 'Shelf $s',
              presentation: HomePresentation.artworkRail,
              items: [
                for (var i = 0; i < 8; i++)
                  HomeItem(
                    id: 'vid${s}x${i}00000'.substring(0, 11),
                    videoId: 'vid${s}x${i}00000'.substring(0, 11),
                    title: 'Feed $s $i',
                    subtitle: 'Artist',
                    artworkUrl: '',
                    contentType: HomeContentType.song,
                  ),
              ],
            ),
        ],
      ));
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    countBuilds();
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: home),
        ChangeNotifierProvider<AuthService>.value(value: AuthService()),
        ChangeNotifierProvider<HomeViewModeStore>.value(
            value: HomeViewModeStore()),
      ],
      child: MaterialApp(
          theme: GlassTheme.build(AccentColors.peach),
          home: const HomeScreen()),
    ));
    report('home.glass.firstFrame.feedShelves', built('_FeedSection'),
        lessThan(7));
    await settle(tester);
    // Every shelf is still there further down.
    await tester.scrollUntilVisible(find.text('Shelf 13'), 400,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Shelf 13'), findsOneWidget);
  });

  testWidgets('glass Search, Library scope, 2000 local songs', (tester) async {
    music.local = [for (var i = 0; i < 2000; i++) CountedTrack(i)];
    final words = TextEditingController();
    await pump(
        tester, SearchScreen(embedded: true, externalController: words));
    await settle(tester);
    await tester.tap(find.text('Library'));
    await settle(tester);
    words.text = 'number 1';
    await settle(tester);
    songReads = 0;
    music.announce();
    await tester.pump();
    report('search.glass.unrelatedNotify.songReads', songReads, lessThan(100));
    await settle(tester);
  });

  testWidgets('Material You mosaic in a header', (tester) async {
    final urls = [
      for (var i = 0; i < 4; i++) 'https://example.com/m$i.jpg',
    ];
    tester.view
      ..physicalSize = const Size(1080, 2400)
      ..devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox.square(
            dimension: 1080 / 2.625, child: M3Mosaic(urls, large: true)),
      ),
    ));
    final widths = {
      for (final image in tester.widgetList<Image>(find.byType(Image)))
        if (image.image case final ResizeImage r) r.width,
    };
    report('mosaic.m3.decodeWidths', (widths.toList()..sort()).join(','),
        '400,540');
  });
}
