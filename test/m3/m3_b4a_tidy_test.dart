// Batch 4a: tidier pages.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_buttons.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
import 'package:music_streaming_app/m3/player/m3_mini_host.dart';
import 'package:music_streaming_app/m3/components/m3_carousel.dart';
import 'package:music_streaming_app/m3/components/m3_track_row.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_album_page.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_artist_page.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_detail_art.dart';
import 'package:music_streaming_app/m3/pages/home/m3_discover_card.dart';
import 'package:music_streaming_app/m3/pages/home/m3_discover_page.dart';
import 'package:music_streaming_app/m3/pages/home/m3_explore_page.dart';
import 'package:music_streaming_app/m3/pages/home/m3_home_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_downloads_page.dart';
import 'package:music_streaming_app/m3/pages/library/m3_library_page.dart';
import 'package:music_streaming_app/m3/pages/m3_foot_fade.dart';
import 'package:music_streaming_app/m3/pages/search/m3_search_page.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_setting_rows.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_settings_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/detail/detail_canvas.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/explore/explore_controller.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import '../support/no_chance.dart';
import 'package:music_streaming_app/services/recommendation/taste_profile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_playback.dart' show FakeAudio, mockPlaybackChannels;
import 'host.dart';
import 'm3_host.dart' show frames;
import 'pages_fake.dart';

Track _t(String name, {String art = '', String artist = 'Ann', String? id,
        String source = 'youtube'}) =>
    Track(
      id: id ?? name,
      trackName: name,
      artistName: artist,
      albumName: 'Record',
      albumArtUrl: art,
      previewUrl: '',
      source: source,
      duration: const Duration(minutes: 4),
    );

class _Music extends PagesMusic {
  List<Track> downloaded = [];
  ArtistDetailData? artist;
  @override
  Future<List<Track>> getDownloadedTracks() async => downloaded;
  @override
  bool isTrackDownloadedSync(String trackId) =>
      downloaded.any((t) => t.id == trackId);
  @override
  List<Track> get currentlyDownloadingTracks => const [];
  @override
  List<Track> get downloadQueue => const [];
  @override
  Future<void> loadYouTubeLibraryPlaylists({bool force = false}) async {}
  @override
  Future<ArtistDetailData> fetchArtistPageData(String browseId) async =>
      artist!;
}

class _Playing extends MusicProvider {
  _Playing(this.audio) : super(audioService: audio);
  final FakeAudio audio;
  Track? now;
  Duration at = Duration.zero;
  Duration length = Duration.zero;
  final StreamController<Duration> ticks = StreamController.broadcast();

  @override
  Track? get currentTrack => now;
  @override
  bool get isPlaying => now != null;
  @override
  Duration get position => at;
  @override
  Duration get duration => length;
  @override
  Stream<Duration> get positionStream => ticks.stream;
  @override
  Future<void> playTrack(Track track,
      {String? playlistId,
      List<Track>? playlistTracks,
      bool setContext = true,
      bool clearQueue = true,
      bool prefetchMetadata = true,
      bool recordHistory = true,
      bool byListener = true}) async {
    now = track;
    notifyListeners();
  }
}

Future<void> _page(
  WidgetTester tester,
  _Music music,
  Widget page, {
  Size size = const Size(412, 915),
  double top = 0,
  double bottom = 0,
  double textScale = 1,
  bool rtl = false,
}) async {
  await pumpHost(tester, const SizedBox(),
      size: size, top: top, bottom: bottom, textScale: textScale, rtl: rtl);
  await pumpPage(tester, music, page);
  await frames(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Heights only mean something in the real face.
    final font = FontLoader('Google Sans Flex')
      ..addFont(rootBundle.load('assets/m3_fonts/GoogleSansFlex.ttf'));
    await font.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    mockPlaybackChannels();
    DetailCanvas.debugResolve = (_, __) async => null;
  });

  group('album', () {
    Widget album(List<Track> tracks, {String artist = 'M83'}) => M3AlbumPage(
          albumId: 'MPREb_x',
          albumName: "Hurry Up, We're Dreaming",
          artistName: artist,
          cachedTracks: tracks,
        );

    for (final rtl in [false, true]) {
      testWidgets('two songs are on the first screen, rtl $rtl',
          (tester) async {
        // 36 of status bar; bar, mini player and three buttons at the foot.
        await _page(tester, _Music(),
            album([for (var i = 0; i < 6; i++) _t('Song $i')]),
            top: 36, bottom: 200, rtl: rtl);
        final cover = tester.getSize(find.byType(M3CoverImage).first);
        expect(cover.height, lessThanOrEqualTo(915 * .36));
        expect(cover.height, greaterThanOrEqualTo(915 * .24));
        final second = tester.getRect(find.byType(M3TrackRow).at(1));
        expect(second.bottom, lessThanOrEqualTo(915 - 200));
        // The back button does not lie on the cover.
        final back = tester.getRect(find.bySemanticsLabel('Back'));
        expect(back.overlaps(tester.getRect(find.byType(M3CoverImage).first)),
            isFalse);
      });
    }

    testWidgets('one song on the phone: no control that does nothing',
        (tester) async {
      await _page(tester, _Music(),
          album([_t('Only', source: 'local')], artist: 'Unknown Artist'));
      expect(find.text('Play'), findsOneWidget);
      expect(find.bySemanticsLabel('Shuffle'), findsNothing);
      expect(find.bySemanticsLabel('Download'), findsNothing);
      expect(find.bySemanticsLabel('Sort'), findsNothing);
      expect(find.bySemanticsLabel('Search'), findsNothing);
      // No link to an artist there is none of.
      expect(find.bySemanticsLabel('Unknown Artist'), findsNothing);
    });
  });

  group('home', () {
    testWidgets('the sign in row is small, can be put away and stays away',
        (tester) async {
      for (final rtl in [false, true]) {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await _page(tester, _Music(), const M3HomePage(loadMoods: loadMoods),
            size: const Size(360, 640), textScale: 1.3, rtl: rtl);
        final row = find.byKey(const ValueKey('sign_in_row'));
        expect(tester.getSize(row).height, lessThanOrEqualTo(96));
        final dismiss = find.bySemanticsLabel('Dismiss sign in');
        expect(tester.getSize(dismiss).shortestSide, greaterThanOrEqualTo(48));
        await tester.tap(dismiss);
        await frames(tester);
        expect(row, findsNothing);

        // A new page, as after the app is opened again.
        await tester.pumpWidget(const SizedBox());
        await _page(tester, _Music(), const M3HomePage(loadMoods: loadMoods),
            size: const Size(360, 640), textScale: 1.3, rtl: rtl);
        expect(row, findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('explore', () {
    Future<void> explore(WidgetTester tester) async {
      final music = _Music()
        ..releases = [
          for (var i = 0; i < 6; i++) _t('Release $i', id: 'MPREb_$i')
        ];
      await _page(
          tester,
          music,
          M3ExplorePage(
              discover: (_) => const SizedBox(), loadMoods: loadMoods));
    }

    testWidgets('the way into Discover is a banner, not a hero',
        (tester) async {
      await explore(tester);
      final banner = find.bySemanticsLabel(
          'Discover. Swipe through songs for you');
      expect(tester.getSize(banner).height, lessThanOrEqualTo(80));
      expect(tester.getSize(banner).height, greaterThanOrEqualTo(48));
    });

    testWidgets('releases are cards of one width, each with its name',
        (tester) async {
      await explore(tester);
      expect(
          tester.widget<M3Carousel>(find.byType(M3Carousel)).layout,
          M3CarouselLayout.uncontained);
      expect(find.text('Release 0'), findsOneWidget);
      expect(find.text('Release 1'), findsOneWidget);
    });
  });

  testWidgets('album and Explore hold on a small phone, large text, rtl',
      (tester) async {
    const long = 'A name long enough to need more than one line here';
    for (final page in [
      M3AlbumPage(
          albumId: 'MPREb_x',
          albumName: long,
          artistName: long,
          cachedTracks: [_t(long), _t('Two')]),
      M3ExplorePage(discover: (_) => const SizedBox(), loadMoods: loadMoods),
    ]) {
      final music = _Music()
        ..releases = [
          for (var i = 0; i < 6; i++) _t(long, id: 'MPREb_$i', artist: long)
        ];
      await _page(tester, music, page,
          size: const Size(360, 640),
          top: 36,
          bottom: 48,
          textScale: 1.3,
          rtl: true);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('discover', () {
    Future<_Playing> open(WidgetTester tester, List<Track> songs,
        {bool tight = false, List<Track> later = const []}) async {
      final music = _Playing(FakeAudio());
      var call = 0;
      final feed = ExploreController(
        engine: pageTestEngine(),
        fetchSources: (_) async =>
            ExploreSources(regionalChart: call++ == 0 ? songs : later),
        play: (track, upcoming) => music.playTrack(track),
        profileProvider: () => TasteProfile.build(events: const []),
        recordSwipeOutcome: (artist, {required wasAccepted}) {},
        isCurrentTrack: (_) => false,
        onAutoplayChanged: (_) {},
      );
      await feed.start();
      final theme = ThemeProvider();
      unawaited(theme.switchTheme(AppThemeMode.materialYou));
      tester.view
        ..physicalSize = const Size(360, 640)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (tight) {
        tester.view
          ..padding = const FakeViewPadding(top: 36, bottom: 48)
          ..viewPadding = const FakeViewPadding(top: 36, bottom: 48);
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: music),
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
        ],
        child: MaterialApp(
          theme: M3Theme.build(
              scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
              black: false),
          builder: (context, child) => Directionality(
            textDirection: tight ? TextDirection.rtl : TextDirection.ltr,
            child: child!,
          ),
          home: M3DiscoverPage(controller: feed),
        ),
      ));
      return music;
    }

    testWidgets('a card waits for its cover, but not for ever',
        (tester) async {
      late String path;
      await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        Canvas(rec).drawColor(const Color(0xFF336699), BlendMode.src);
        final image = await rec.endRecording().toImage(8, 8);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('${Directory.systemTemp.path}/b4a_discover.png')
          ..writeAsBytesSync(png!.buffer.asUint8List());
        path = file.path;
      });
      await open(tester, [_t('Waited for', art: path, id: vid(1))]);
      await tester.pump(const Duration(milliseconds: 100));
      // The file has not been read: no card with a blank cover yet.
      expect(find.byType(M3DiscoverCard), findsNothing);
      await frames(tester, 400);
      expect(find.byType(M3DiscoverCard), findsOneWidget);
    });

    testWidgets('a slow cover of the songs before does not hold up new ones',
        (tester) async {
      // Read by nobody in a test: it only ends by giving up after 2 s.
      final slow = File('${Directory.systemTemp.path}/b4_slow.png')
        ..writeAsBytesSync(const [1, 2, 3]);
      addTearDown(slow.deleteSync);
      await open(tester, [
        _t('Slow', art: slow.path, id: vid(6)),
      ], later: [
        _t('Fresh', artist: 'New', id: vid(7)),
      ]);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(M3DiscoverCard), findsNothing);
      await tester.tap(find.bySemanticsLabel(RegExp('^(Refresh|New songs)')));
      await frames(tester, 400);
      expect(find.text('Fresh'), findsOneWidget);
    });

    testWidgets('how far the song has played shows on its card',
        (tester) async {
      final music = await open(
          tester, [_t('Heard', id: vid(2)), _t('Next', artist: 'B', id: vid(3))]);
      await frames(tester);
      final bar = find.bySemanticsLabel('Played');
      expect(bar, findsNothing); // The card is one node for a reader.
      final line = find.byKey(ValueKey('discover_heard_${vid(2)}'));
      expect(line, findsOneWidget);
      music.length = const Duration(seconds: 200);
      music.ticks.add(const Duration(seconds: 50));
      await frames(tester, 3);
      final painted = tester.renderObject(line);
      expect(painted, paints
        ..rrect()
        ..rrect(rrect: RRect.fromLTRBR(
            0, 0, tester.getSize(line).width / 4, 4, const Radius.circular(2))));
    });

    testWidgets('the card holds on a small phone, large text, rtl',
        (tester) async {
      const long = 'A name long enough to need more than one line here';
      await open(tester, [_t(long, artist: long, id: vid(5))], tight: true);
      await frames(tester);
      expect(find.byType(M3DiscoverCard), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a song with no name still has one', (tester) async {
      // The feed drops an empty name; a blank one gets through.
      await open(tester, [_t('  ', artist: 'The Band', id: vid(4))]);
      await frames(tester);
      final card = find.byType(M3DiscoverCard);
      expect(
          find.descendant(of: card, matching: find.text('Unknown song')),
          findsOneWidget);
    });
  });

  testWidgets('downloads: a song with no cover shows its initials',
      (tester) async {
    final music = _Music()..downloaded = [_t('Golden'), _t('(Intro) zeta')];
    await _page(tester, music, const M3DownloadsPage());
    Finder inRow(String title, String letter) => find.descendant(
        of: find.byWidgetPredicate(
            (w) => w is M3TrackRow && w.title == title),
        matching: find.text(letter));
    expect(inRow('Golden', 'G'), findsOneWidget);
    expect(inRow('(Intro) zeta', 'IZ'), findsOneWidget);
  });

  group('library', () {
    for (final (size, scale, rtl) in [
      (const Size(412, 915), 1.0, false),
      (const Size(360, 640), 1.3, true),
    ]) {
      testWidgets('nothing floats over a row or Show all, $size', (tester) async {
        final music = _Music()
          ..setTestRecentlyPlayed([for (var i = 0; i < 4; i++) _t('Song $i')]);
        await _page(tester, music, const M3LibraryPage(),
            size: size, textScale: scale, rtl: rtl, bottom: 176);
        final add = find.bySemanticsLabel('Add to library');
        expect(add, findsOneWidget);
        final button = tester.getRect(add);
        expect(button.shortestSide, greaterThanOrEqualTo(48));
        // It is in the bar, above everything that scrolls.
        final chips = tester.getRect(find.text('Playlists').first);
        expect(button.bottom, lessThanOrEqualTo(chips.top));
        await tester.tap(add);
        await frames(tester);
        expect(find.text('New playlist'), findsWidgets);
        expect(find.text('Import from Spotify'), findsOneWidget);
      });
    }
  });

  testWidgets('search: the hint fits on a narrow phone at large text',
      (tester) async {
    for (final rtl in [false, true]) {
      await _page(tester, _Music(), const M3SearchPage(),
          size: const Size(360, 640), textScale: 1.3, rtl: rtl);
      final hint = tester
          .renderObjectList<RenderParagraph>(find.descendant(
              of: find.byType(TextField), matching: find.byType(RichText)))
          .firstWhere((p) => p.text.toPlainText().contains('rtists'));
      final full = TextPainter(
        text: hint.text,
        textDirection: TextDirection.ltr,
        textScaler: hint.textScaler,
        maxLines: 1,
      )..layout();
      expect(full.width, lessThanOrEqualTo(hint.size.width + .5));
      full.dispose();
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('settings', () {
    Future<void> settings(WidgetTester tester,
        {double textScale = 1, bool rtl = false}) async {
      final theme = ThemeProvider();
      await theme.initialize();
      await pumpHost(tester, const SizedBox(),
          size: const Size(360, 640),
          bottom: 48,
          textScale: textScale,
          rtl: rtl);
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: _Music()),
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          ChangeNotifierProvider<AuthService>.value(value: AuthService()),
          ChangeNotifierProvider<AccentController>(
              create: (_) => AccentController()),
        ],
        child: MaterialApp(
            theme: app.theme,
            builder: app.builder,
            home: const M3SettingsPage()),
      ));
      await frames(tester);
    }

    testWidgets('sign in is a row as tall as the others', (tester) async {
      await settings(tester);
      Finder row(String id) => find.byWidgetPredicate(
          (w) => w is M3SettingAnchor && w.id == id);
      final account = row('account');
      final eq = row('quick.eq');
      expect(tester.getSize(account).height, lessThanOrEqualTo(80));
      expect(tester.getSize(account).height,
          lessThanOrEqualTo(tester.getSize(eq).height + 8));
    });

    testWidgets('rows are gone before they reach the mini player',
        (tester) async {
      tester.view
        ..physicalSize = const Size(360, 640)
        ..devicePixelRatio = 1
        ..padding = const FakeViewPadding(bottom: 48)
        ..viewPadding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.reset);
      M3MiniAtFoot.present.value = true;
      addTearDown(() => M3MiniAtFoot.present.value = false);
      final theme = ThemeProvider();
      await theme.initialize();
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: _Music()),
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          ChangeNotifierProvider<AuthService>.value(value: AuthService()),
          ChangeNotifierProvider<AccentController>(
              create: (_) => AccentController()),
        ],
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          theme: M3Theme.build(
              scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
              black: false),
          home: const SizedBox(),
        ),
      ));
      unawaited(rootNavigatorKey.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const M3SettingsPage())));
      await frames(tester);
      final mini =
          M3MiniPlayer.heightFor(tester.element(find.byType(M3SettingsPage)));
      final shade = tester.getSize(find.descendant(
          of: find.byType(M3FootShade), matching: find.byType(DecoratedBox)));
      // From under the mini player's top to the foot of the screen, and a ramp.
      expect(shade.height, greaterThanOrEqualTo(48 + mini));
    });
  });

  testWidgets('artist: the bar has a Play button once the page\'s is gone',
      (tester) async {
    final music = _Music()
      ..artist = ArtistDetailData(
          name: 'A',
          heroImageUrl: '',
          topSongs: [for (var i = 0; i < 20; i++) _t('Song $i')],
          shelves: const []);
    await _page(tester, music,
        const M3ArtistPage(artistId: 'UCx', artistName: 'A'),
        size: const Size(412, 480), top: 36);
    final handle = tester.ensureSemantics();
    final play = find.bySemanticsLabel('Play');
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    final from = tester.getRect(play);
    // Where the page's button ends under the bar's foot.
    final gone = from.bottom - 36 - 64;
    var seen = 0;
    for (final at in [gone - 30, gone + 10]) {
      expect(scroll.maxScrollExtent, greaterThan(at));
      scroll.jumpTo(at);
      await tester.pumpAndSettle();
      final inBar = find.byWidgetPredicate((w) =>
          w is M3IconButton && w.semanticLabel == 'Play');
      final shown = tester
          .widget<Opacity>(
              find.ancestor(of: inBar, matching: find.byType(Opacity)).first)
          .opacity;
      expect(shown, seen++ == 0 ? 0 : 1, reason: 'scrolled by $at');
    }
    handle.dispose();
  });

  testWidgets('artist: the clock stands on a scrim that leaves the face clear',
      (tester) async {
    final music = _Music()
      ..artist = ArtistDetailData(
          name: 'A', heroImageUrl: '', topSongs: [_t('One')], shelves: const []);
    await _page(tester, music,
        const M3ArtistPage(artistId: 'UCx', artistName: 'A'),
        top: 36);
    final scrim = find.byKey(const ValueKey('detail_scrim'));
    expect(tester.getRect(scrim).bottom, lessThanOrEqualTo(36 + 32));
    final gradient = (tester.widget<DecoratedBox>(scrim).decoration
            as BoxDecoration)
        .gradient! as LinearGradient;
    // Enough of it behind the clock for 4.5 to 1 on any photo.
    const clock = 18 / (36 + 32);
    expect(gradient.stops, [0, .5, 1]);
    expect(
        gradient.colors[0].a +
            (gradient.colors[1].a - gradient.colors[0].a) * clock / .5,
        greaterThanOrEqualTo(.48));
  });
}
