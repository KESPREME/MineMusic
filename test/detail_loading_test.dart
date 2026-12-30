// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/album.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/detail/detail_canvas.dart';
import 'package:music_streaming_app/presentation/detail/detail_page_loader.dart';
import 'package:music_streaming_app/presentation/detail/detail_palette.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/album_detail_screen.dart';
import 'package:music_streaming_app/screens/artist_detail_screen.dart';
import 'package:music_streaming_app/utils/artwork_palette_resolver.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/bitchord_detail.dart';
import 'package:music_streaming_app/widgets/covered_gate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// One load per page, applied once, after the page has arrived; the newest ask
/// wins; one video decoder, playing only while it can be seen.

class _P extends MusicProvider {
  final albums = <String, Completer<AlbumDetailData>>{};
  final byName = <String, Completer<Album?>>{};
  final artists = <Completer<ArtistDetailData>>[];
  int albumAsks = 0;
  bool offline = false;

  @override
  bool get isOfflineMode => offline;

  void setOffline(bool value) {
    offline = value;
    notifyListeners();
  }

  @override
  Future<AlbumDetailData> fetchAlbumPageData(String browseId) {
    albumAsks++;
    return (albums[browseId] = Completer<AlbumDetailData>()).future;
  }

  @override
  Future<List<Track>> fetchAlbumTracks(String albumBrowseId) async => [];

  @override
  Future<Album?> loadAlbumByName(String albumName, String artistName) =>
      (byName[albumName] = Completer<Album?>()).future;

  @override
  Future<ArtistDetailData> fetchArtistPageData(String browseId) {
    final c = Completer<ArtistDetailData>();
    artists.add(c);
    return c.future;
  }

  @override
  Future<Map<String, dynamic>> fetchArtistDetails(String browseId) async => {};
}

class _Videos extends VideoPlayerPlatform {
  int _next = 0;
  final Set<int> alive = {};
  final Set<int> playing = {};
  int created = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _next++;
    created++;
    alive.add(id);
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    // Its own cancel future: the ready-made one completes outside the test's
    // clock, and the controller's dispose would wait on it for ever.
    late final StreamController<VideoEvent> events;
    events = StreamController<VideoEvent>(
      onListen: () => events.add(VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 5),
        size: const Size(10, 10),
      )),
      onCancel: () => Future<void>.value(),
    );
    return events.stream;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.expand(key: ValueKey('video_texture'));

  @override
  Future<void> dispose(int playerId) async {
    alive.remove(playerId);
    playing.remove(playerId);
  }

  @override
  Future<void> play(int playerId) async => playing.add(playerId);

  @override
  Future<void> pause(int playerId) async => playing.remove(playerId);

  @override
  Future<Duration> getPosition(int playerId) async => const Duration(milliseconds: 200);

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(int playerId, bool prevents) async {}
}

Track _t(String id, {String? name}) => Track(
      id: id,
      trackName: name ?? 'Song $id',
      artistName: 'Artist',
      albumName: 'Record',
      previewUrl: '',
      albumArtUrl: '',
      duration: const Duration(minutes: 3),
    );

AlbumDetailData _albumData(List<Track> tracks, {String title = 'Record'}) =>
    AlbumDetailData(title: title, artistName: 'Artist', coverUrl: '', tracks: tracks);

Album _named(String name, List<Track> tracks) =>
    Album(id: 'album_$name', name: name, artistName: 'Artist', imageUrl: '', tracks: tracks);

AlbumDetailScreen _browseAlbum([String id = 'MPREb_x']) =>
    AlbumDetailScreen(albumId: id, albumName: 'Record', artistName: 'Artist');

void main() {
  late _P p;
  late _Videos videos;
  late List<String> canvasAsks;
  final covered = ValueNotifier<bool>(false);
  final navigator = GlobalKey<NavigatorState>();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null && msg.contains('Initialization complete') && !ready.isCompleted) ready.complete();
    };
    p = _P();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
  });

  setUp(() {
    p
      ..albums.clear()
      ..byName.clear()
      ..artists.clear()
      ..albumAsks = 0
      ..offline = false;
    covered.value = false;
    videos = _Videos();
    VideoPlayerPlatform.instance = videos;
    canvasAsks = [];
    DetailCanvas.debugResolve = (album, artist) async {
      canvasAsks.add(album);
      return null;
    };
  });

  tearDown(() {
    DetailCanvas.debugResolve = null;
    DetailPalette.debugResolve = null;
  });

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1200, 2700);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: p,
      child: MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => CoveredScope(covered: covered, child: child!),
        home: home,
      ),
    ));
  }

  void push(Widget page) => navigator.currentState!.push(MaterialPageRoute(builder: (_) => page));

  /// Frames for a route to arrive. Not pumpAndSettle: a skeleton never settles.
  Future<void> arrive(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('one load, applied once', () {
    testWidgets('an answer in the middle of the slide waits for the page to arrive', (tester) async {
      await pumpApp(tester, const SizedBox());
      push(_browseAlbum());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      p.albums['MPREb_x']!.complete(_albumData([_t('a', name: 'Alpha')]));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Alpha'), findsNothing, reason: 'still sliding in');
      expect(find.byType(BitchordTracklistSkeleton), findsOneWidget);
      await arrive(tester);
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.byType(BitchordTracklistSkeleton), findsNothing);
    });

    testWidgets('an answer that is there at once does not wait, and shows no skeleton', (tester) async {
      await pumpApp(tester, const SizedBox());
      final cached = _P2(p, _albumData([_t('a', name: 'Alpha')]));
      push(ChangeNotifierProvider<MusicProvider>.value(value: cached, child: _browseAlbum()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Alpha', skipOffstage: false), findsOneWidget);
      expect(find.byType(BitchordTracklistSkeleton, skipOffstage: false), findsNothing);
      await arrive(tester);
    });

    testWidgets('songs handed over are there on the first frame', (tester) async {
      await pumpApp(tester, AlbumDetailScreen(albumId: 'x', albumName: 'Record', cachedTracks: [_t('a', name: 'Alpha')]));
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.byType(BitchordTracklistSkeleton), findsNothing);
      await arrive(tester);
      expect(p.albumAsks, 0);
    });

    testWidgets('two albums opened by name each show their own songs', (tester) async {
      await pumpApp(tester, const SizedBox());
      push(const AlbumDetailScreen(albumId: '', albumName: 'First'));
      await arrive(tester);
      push(const AlbumDetailScreen(albumId: '', albumName: 'Second'));
      await arrive(tester);
      // The answers come back in the other order.
      p.byName['Second']!.complete(_named('Second', [_t('2', name: 'From the second')]));
      await arrive(tester);
      p.byName['First']!.complete(_named('First', [_t('1', name: 'From the first')]));
      await arrive(tester);
      expect(find.text('From the second'), findsOneWidget);
      expect(find.text('From the first'), findsNothing, reason: 'the page underneath');
      navigator.currentState!.pop();
      await arrive(tester);
      expect(find.text('From the first'), findsOneWidget);
      expect(find.text('From the second'), findsNothing);
    });

    testWidgets('an answer for a page already closed is dropped', (tester) async {
      await pumpApp(tester, const SizedBox());
      push(_browseAlbum());
      await arrive(tester);
      final gone = p.albums['MPREb_x']!;
      navigator.currentState!.pop();
      await arrive(tester);
      gone.complete(_albumData([_t('a')]));
      await arrive(tester);
      expect(tester.takeException(), isNull);
      expect(canvasAsks, isEmpty);
    });

    testWidgets('only the newest load is applied', (tester) async {
      final entrance = RouteEntrance();
      final asks = <Completer<String>>[];
      final applied = <String>[];
      final loader = DetailPageLoader<String>(
        entrance: entrance,
        request: () => (asks..add(Completer<String>())).last.future,
        apply: applied.add,
        fail: (_) => applied.add('failed'),
      );
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
        entrance.attach(context);
        return const SizedBox();
      })));
      await tester.pump(const Duration(milliseconds: 10));
      loader.load();
      loader.load();
      await tester.pump(const Duration(milliseconds: 10));
      asks[1].complete('new');
      await tester.pump(const Duration(milliseconds: 10));
      asks[0].completeError('old and broken');
      await tester.pump(const Duration(milliseconds: 10));
      expect(applied, ['new']);
      loader.load();
      loader.dispose();
      asks[2].complete('after dispose');
      await tester.pump(const Duration(milliseconds: 10));
      expect(applied, ['new']);
      entrance.dispose();
    });

    testWidgets('the colours of an older picture never land over a newer one', (tester) async {
      final asks = <String, Completer<ArtworkPalette>>{};
      DetailPalette.debugResolve = (url) => (asks[url] = Completer<ArtworkPalette>()).future;
      final entrance = RouteEntrance();
      final palette = DetailPalette(entrance);
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
        entrance.attach(context);
        return const SizedBox();
      })));
      await tester.pump();
      palette.show('small');
      palette.show('large');
      final large = ArtworkPaletteResolver.fromColors(Colors.green);
      asks['large']!.complete(large);
      await tester.pump();
      asks['small']!.complete(ArtworkPaletteResolver.fromColors(Colors.red));
      await tester.pump();
      expect(palette.value, large);

      // A picture that cannot be read leaves the colours as they are.
      palette.show('broken');
      asks['broken']!.complete(ArtworkPalette.defaultDark);
      await tester.pump();
      expect(palette.value, large);
      palette.dispose();
      entrance.dispose();
    });
  });

  group('when there is nothing to show', () {
    testWidgets('an empty album says so, and Try again asks again', (tester) async {
      await pumpApp(tester, _browseAlbum());
      p.albums['MPREb_x']!.complete(_albumData(const []));
      await arrive(tester);
      expect(find.text('No songs here'), findsOneWidget);
      expect(find.textContaining('0 songs'), findsNothing);
      await tester.tap(find.text('Try again'));
      await tester.pump();
      expect(find.byType(BitchordTracklistSkeleton), findsOneWidget);
      p.albums['MPREb_x']!.complete(_albumData([_t('a', name: 'Alpha')]));
      await arrive(tester);
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('a request that never answers gives up', (tester) async {
      await pumpApp(tester, _browseAlbum());
      await tester.pump(const Duration(seconds: 13));
      await arrive(tester);
      expect(find.text("Couldn't load this album"), findsOneWidget);
    });

    testWidgets('offline says so, and the page loads by itself when the connection returns', (tester) async {
      p.offline = true;
      await pumpApp(tester, _browseAlbum());
      p.albums['MPREb_x']!.completeError(Exception('no network'));
      await arrive(tester);
      expect(find.text("You're offline."), findsOneWidget);
      expect(p.albumAsks, 1);
      p.setOffline(false);
      await tester.pump();
      expect(p.albumAsks, 2);
      p.albums['MPREb_x']!.complete(_albumData([_t('a', name: 'Alpha')]));
      await arrive(tester);
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('the artist page does the same', (tester) async {
      p.offline = true;
      await pumpApp(tester, const ArtistDetailScreen(artistId: 'UCx', artistName: 'Artist'));
      p.artists.single.completeError(Exception('no network'));
      await arrive(tester);
      expect(find.text("You're offline."), findsOneWidget);
      p.setOffline(false);
      await tester.pump();
      expect(p.artists, hasLength(2));
      p.artists.last.complete(const ArtistDetailData(name: 'Artist', heroImageUrl: ''));
      await arrive(tester);
      // Answered, with nothing on it: still an error, not a blank page.
      expect(find.text('Nothing here yet'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });
  });

  group('the moving cover', () {
    setUp(() {
      DetailCanvas.debugResolve = (album, artist) async {
        canvasAsks.add(album);
        return 'https://example.com/canvas.mp4';
      };
    });

    Future<void> open(WidgetTester tester) async {
      await pumpApp(tester, const SizedBox());
      push(_browseAlbum());
      await arrive(tester);
      p.albums['MPREb_x']!.complete(_albumData([for (var i = 0; i < 30; i++) _t('$i')]));
      // The decoder, then its first position report.
      await arrive(tester);
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('is asked for once, after the page has arrived, and fades in over the cover', (tester) async {
      await pumpApp(tester, const SizedBox());
      push(AlbumDetailScreen(albumId: 'x', albumName: 'Record', cachedTracks: [_t('a')]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(canvasAsks, isEmpty, reason: 'the page is still sliding');
      await arrive(tester);
      await arrive(tester);
      expect(canvasAsks, ['Record']);
      expect(videos.created, 1);
      expect(find.byKey(const ValueKey('video_texture')), findsOneWidget);
      await close(tester);
      expect(videos.alive, isEmpty);
    });

    testWidgets('a browsed album starts one decoder, not two', (tester) async {
      await open(tester);
      expect(canvasAsks, ['Record']);
      expect(videos.created, 1);
      expect(videos.playing, hasLength(1));
      await close(tester);
    });

    testWidgets('pauses under the player, under another page, off screen and in the background', (tester) async {
      await open(tester);
      Future<void> expectPlaying(bool playing, String reason) async {
        await tester.pump(const Duration(milliseconds: 100));
        expect(videos.playing, playing ? hasLength(1) : isEmpty, reason: reason);
      }

      covered.value = true;
      await expectPlaying(false, 'the player covers it');
      covered.value = false;
      await expectPlaying(true, 'uncovered');

      push(const SizedBox());
      await tester.pump();
      await expectPlaying(false, 'another page on its way in');
      await arrive(tester);
      await expectPlaying(false, 'another page on top');
      navigator.currentState!.pop();
      await arrive(tester);
      await expectPlaying(true, 'back');

      final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
      scroll.jumpTo(600);
      await expectPlaying(false, 'the header is scrolled off');
      scroll.jumpTo(0);
      await expectPlaying(true, 'scrolled back');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await expectPlaying(false, 'in the background');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await expectPlaying(true, 'resumed');
      await close(tester);
      // The provider's own answer to "resumed" leaves a timer running.
      p.didChangeAppLifecycleState(AppLifecycleState.paused);
    });

    testWidgets('never starts after the page is closed', (tester) async {
      final link = Completer<String?>();
      DetailCanvas.debugResolve = (album, artist) => link.future;
      await pumpApp(tester, const SizedBox());
      push(AlbumDetailScreen(albumId: 'x', albumName: 'Record', cachedTracks: [_t('a')]));
      await arrive(tester);
      navigator.currentState!.pop();
      await arrive(tester);
      link.complete('https://example.com/canvas.mp4');
      await arrive(tester);
      expect(videos.created, 0);
      expect(tester.takeException(), isNull);
    });
  });
}

/// Answers the album page at once, as a memory cache does.
class _P2 extends _Delegate {
  _P2(super.real, this.data);

  final AlbumDetailData data;

  @override
  Future<AlbumDetailData> fetchAlbumPageData(String browseId) async => data;
}

/// Stands in for a provider without starting a second one.
class _Delegate extends ChangeNotifier implements MusicProvider {
  _Delegate(this.real);

  final MusicProvider real;

  @override
  bool get isOfflineMode => false;

  @override
  Track? get currentTrack => null;

  @override
  bool get isPlaying => false;

  @override
  List<Track> get currentlyDownloadingTracks => const [];

  @override
  List<Track> get downloadQueue => const [];

  @override
  bool isTrackDownloadedSync(String trackId) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
