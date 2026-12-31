import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/home/m3_discover_page.dart';
import 'package:music_streaming_app/m3/pages/home/m3_explore_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/explore/explore_controller.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import '../support/no_chance.dart';
import 'package:music_streaming_app/services/recommendation/taste_profile.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/fake_playback.dart' show FakeAudio, mockPlaybackChannels;
import 'host.dart';
import 'm3_host.dart' show frames;
import 'pages_fake.dart' show PagesMusic, loadMoods, pumpPage, song;

class _Music extends MusicProvider {
  _Music(this.audio) : super(audioService: audio);

  final FakeAudio audio;
  final List<String> log = [];
  final Set<String> liked = {};
  Track? now;
  bool sounding = false;
  PaletteGenerator? cover;

  /// Who is signed in.
  String who = 'me';
  final accountChanges = ValueNotifier(0);

  void sign(String other) {
    who = other;
    accountChanges.value++;
  }

  @override
  Track? get currentTrack => now;
  @override
  bool get isPlaying => sounding;
  @override
  PaletteGenerator? get paletteGenerator => cover;
  @override
  bool isSongLiked(String trackId) => liked.contains(trackId);

  void set(void Function() change) {
    change();
    notifyListeners();
  }

  @override
  void toggleLike(Track track) => set(() {
        if (!liked.remove(track.id)) liked.add(track.id);
      });

  @override
  Future<void> playTrack(Track track,
      {String? playlistId,
      List<Track>? playlistTracks,
      bool setContext = true,
      bool clearQueue = true,
      bool prefetchMetadata = true,
      bool recordHistory = true,
      bool byListener = true}) async {
    log.add('play ${track.trackName}');
    set(() {
      now = track;
      sounding = true;
    });
  }

  @override
  Future<void> pauseTrack() async {
    log.add('pause');
    set(() => sounding = false);
  }

  @override
  Future<void> resumeTrack() async {
    log.add('resume');
    set(() => sounding = true);
  }
}

ExploreController _feed(_Music music, List<List<Track>> batches) {
  var call = 0;
  return ExploreController(
    engine: pageTestEngine(),
    fetchSources: (anchor) async => ExploreSources(
        regionalChart: batches[(call++).clamp(0, batches.length - 1)]),
    play: (track, upcoming) =>
        music.playTrack(track, playlistTracks: [track, ...upcoming]),
    profileProvider: () => TasteProfile.build(events: const []),
    recordSwipeOutcome: (artist, {required wasAccepted}) {},
    isCurrentTrack: (id) => music.now?.id == id,
    isPlayingTrack: (id) => music.now?.id == id && music.sounding,
    nowPlaying: () => music.sounding ? music.now : null,
    identity: () => music.who,
    identityChanges: music.accountChanges,
    onAutoplayChanged: (_) {},
  );
}

final List<Track> _eight = [for (var i = 1; i <= 8; i++) song(i)];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
  });

  /// The feed pushed over a plain page, as from the Discover card.
  Future<ExploreController> open(
    WidgetTester tester,
    _Music music, {
    List<List<Track>>? batches,
    Size size = const Size(360, 640),
    double textScale = 1,
    bool rtl = false,
    bool reduced = false,
    Brightness brightness = Brightness.dark,
    bool black = false,
  }) async {
    final feed = _feed(music, batches ?? [_eight]);
    await feed.start();
    final theme = ThemeProvider();
    // Set at once; reading the wallpaper answers only as frames go by.
    unawaited(theme.switchTheme(AppThemeMode.materialYou));
    await pumpHost(tester, const SizedBox(),
        size: size,
        bottom: 24,
        textScale: textScale,
        rtl: rtl,
        reduced: reduced);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: theme),
      ],
      child: MaterialApp(
        theme: M3Theme.build(
            scheme: schemeFromSeed(M3Color.fallbackSeed, brightness),
            black: black),
        // The bar stands over the navigator, as the shell's does.
        builder: (context, child) => app.builder!(
          context,
          Stack(children: [
            child!,
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: M3ClearForDiscover(
                  child: SizedBox(key: ValueKey('bar'), height: 80)),
            ),
          ]),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => M3DiscoverPage(controller: feed))),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await frames(tester);
    return feed;
  }

  int at(ExploreController feed) => feed.session!.currentIndex;
  double page(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView)).controller!.page!;
  double barTop(WidgetTester tester) =>
      tester.getTopLeft(find.byKey(const ValueKey('bar'))).dy;
  String title(ExploreController feed, int i) =>
      feed.session!.items[i].track.trackName;

  testWidgets('plays where it lands, and a swipe plays the next',
      (tester) async {
    final music = _Music(FakeAudio());
    final feed = await open(tester, music);
    expect(music.log, ['play ${title(feed, 0)}']);
    expect(find.text(title(feed, 0)), findsOneWidget);

    await tester.fling(find.byType(PageView), const Offset(0, -300), 1200);
    await frames(tester);
    expect(at(feed), 1);
    expect(page(tester), 1);
    expect(music.log.last, 'play ${title(feed, 1)}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('let go at rest, a third of a page turns it and a tenth does not',
      (tester) async {
    final music = _Music(FakeAudio());
    final feed = await open(tester, music);
    final height = tester.getSize(find.byType(PageView)).height;
    Future<void> drag(double pages) async {
      final finger = await tester.startGesture(
          tester.getCenter(find.byType(PageView)) + Offset(0, height / 4));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(Offset(0, -pages * height / 10));
        await tester.pump(const Duration(milliseconds: 30));
      }
      await tester.pump(const Duration(milliseconds: 500));
      await finger.up(timeStamp: const Duration(seconds: 5));
      await frames(tester);
    }

    await drag(0.1);
    expect(at(feed), 0);
    expect(page(tester), 0);
    await drag(0.33);
    expect(at(feed), 1);
    expect(page(tester), 1);
    await drag(-0.33);
    expect(at(feed), 0);
    expect(page(tester), 0);
  });

  testWidgets('moves on when the song ends, is skipped or the player does',
      (tester) async {
    final music = _Music(FakeAudio());
    final feed = await open(tester, music);

    music.audio.reportCompleted();
    await frames(tester);
    expect(at(feed), 1);
    expect(page(tester), 1);

    music.audio.pressNext();
    await frames(tester);
    expect(at(feed), 2);

    music.set(() => music.now = feed.session!.items[3].track);
    await frames(tester);
    expect(at(feed), 3);
    expect(page(tester), 3);
  });

  testWidgets('over a playing song: that card first, its queue left alone',
      (tester) async {
    final music = _Music(FakeAudio())
      ..now = song(20)
      ..sounding = true;
    final feed = await open(tester, music);
    expect(at(feed), 0);
    expect(title(feed, 0), song(20).trackName);
    expect(find.text('Playing now'), findsOneWidget);
    expect(music.log, isEmpty);

    music.audio.reportCompleted();
    await frames(tester);
    music.audio.pressNext();
    await frames(tester);
    expect(at(feed), 0);
    expect(music.log, isEmpty);

    await tester.fling(find.byType(PageView), const Offset(0, -300), 1200);
    await frames(tester);
    expect(music.log, ['play ${title(feed, 1)}']);
    music.audio.pressNext();
    await frames(tester);
    expect(at(feed), 2);
  });

  testWidgets('another account: anew, once nothing is over the feed',
      (tester) async {
    final music = _Music(FakeAudio());
    final feed = await open(tester, music);
    final first = feed.session!.sessionId;
    music.sign('you');
    await frames(tester);
    final second = feed.session!.sessionId;
    expect(second, isNot(first));

    final navigator = Navigator.of(tester.element(find.byType(PageView)));
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await frames(tester);
    music.sign('them');
    await frames(tester);
    expect(feed.session!.sessionId, second);
    navigator.pop();
    await frames(tester);
    expect(feed.session!.sessionId, isNot(second));
    expect(feed.session!.identity, 'them');
    expect(tester.takeException(), isNull);
  });

  testWidgets('under another page it leaves the player alone', (tester) async {
    final music = _Music(FakeAudio());
    final feed = await open(tester, music);
    final navigator = Navigator.of(tester.element(find.byType(PageView)));
    expect(barTop(tester), 640);
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await frames(tester);
    expect(barTop(tester), 560);
    music.audio.pressNext();
    await frames(tester);
    expect(at(feed), 0);

    navigator.pop();
    await frames(tester);
    expect(at(feed), 0);
    expect(music.hideMiniPlayer, isTrue);
    expect(barTop(tester), 640);
  });

  testWidgets('like, pause, play and Not interested', (tester) async {
    final semantics = tester.ensureSemantics();
    final music = _Music(FakeAudio());
    final feed = await open(tester, music);
    final first = feed.session!.items[0].track;

    await tester.tap(find.bySemanticsLabel('Like'));
    await frames(tester, 40);
    expect(music.liked, {first.id});
    expect(find.bySemanticsLabel('Remove from liked songs'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Pause'));
    await frames(tester, 40);
    expect(music.log.last, 'pause');
    await tester.tap(find.bySemanticsLabel('Play'));
    await frames(tester, 40);
    expect(music.log.last, 'resume');

    // One label a card, with the ways on and back.
    expect(find.bySemanticsLabel('${first.trackName}, ${first.artistName}'),
        findsOneWidget);

    await tester.tap(find.bySemanticsLabel('More options'));
    await frames(tester);
    // It is under the fold of the sheet.
    await tester.tap(find.bySemanticsLabel('Expand sheet'));
    await frames(tester);
    await tester.ensureVisible(find.text('Not interested'));
    await frames(tester);
    await tester.tap(find.text('Not interested'));
    await frames(tester);
    expect(at(feed), 1);
    expect(page(tester), 1);
    expect(music.log.last, 'play ${title(feed, 1)}');
    semantics.dispose();
  });

  testWidgets('nothing to show: says so and tries again', (tester) async {
    final music = _Music(FakeAudio());
    final feed = await open(tester, music, batches: [const [], _eight]);
    expect(find.text('Nothing new right now'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await frames(tester);
    expect(feed.session!.items, isNotEmpty);
    expect(find.text(title(feed, 0)), findsOneWidget);
    expect(music.log, ['play ${title(feed, 0)}']);
  });

  testWidgets('keeps the mini player and the bar away until left',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final music = _Music(FakeAudio());
    final feed = await open(tester, music);
    expect(music.hideMiniPlayer, isTrue);

    // What closing the player does.
    music.setHideMiniPlayer(false);
    await frames(tester, 10);
    expect(music.hideMiniPlayer, isTrue);

    await tester.tap(find.bySemanticsLabel('Back'));
    await frames(tester);
    expect(find.byType(M3DiscoverPage), findsNothing);
    expect(music.hideMiniPlayer, isFalse);
    expect(barTop(tester), 560);
    expect(feed.autoplayEnabled, isFalse);
    semantics.dispose();
  });

  for (final (size, scale, rtl) in const [
    (Size(360, 640), 2.0, false),
    (Size(640, 360), 2.0, false),
    (Size(360, 640), 1.0, true),
    (Size(640, 360), 1.0, true),
    (Size(320, 480), 2.0, true),
  ]) {
    testWidgets('fits $size at text $scale${rtl ? ', right to left' : ''}',
        (tester) async {
      final music = _Music(FakeAudio());
      final long = [
        for (var i = 1; i <= 8; i++)
          song(i).copyWith(
              trackName: 'A very long song title that goes on and on $i',
              artistName: 'An artist with a long name as well $i'),
      ];
      await open(tester, music,
          batches: [long], size: size, textScale: scale, rtl: rtl);
      expect(tester.takeException(), isNull);
      expect(find.byType(PageView), findsOneWidget);
    });
  }

  testWidgets('with animations off it jumps', (tester) async {
    final music = _Music(FakeAudio());
    final feed = await open(tester, music, reduced: true);
    music.audio.pressNext();
    await tester.pump();
    await tester.pump();
    expect(at(feed), 1);
    expect(page(tester), 1);
    expect(tester.takeException(), isNull);
  });

  for (final (brightness, black) in const [
    (Brightness.light, false),
    (Brightness.dark, false),
    (Brightness.dark, true),
  ]) {
    testWidgets('takes the colours of the cover, $brightness black=$black',
        (tester) async {
      final music = _Music(FakeAudio())
        ..cover = PaletteGenerator.fromColors(
            [PaletteColor(const Color(0xFF2E7D32), 100)]);
      await open(tester, music, brightness: brightness, black: black);

      final context = tester.element(find.byType(PageView));
      final scheme = Theme.of(context).colorScheme;
      final app =
          schemeFromSeed(M3Color.fallbackSeed, brightness).primaryContainer;
      expect(scheme.brightness, brightness);
      expect(scheme.primaryContainer, isNot(app));
      if (black) expect(scheme.surface.computeLuminance(), 0);
    });
  }

  testWidgets('the Discover card opens the feed it is given', (tester) async {
    await pumpPage(
        tester,
        PagesMusic()..releases = [song(1)],
        M3ExplorePage(
            loadMoods: loadMoods,
            discover: (_) => const Scaffold(body: Text('the feed'))));
    await frames(tester);
    await tester.tap(find.text('Discover'));
    await frames(tester);
    expect(find.text('the feed'), findsOneWidget);
  });
}
