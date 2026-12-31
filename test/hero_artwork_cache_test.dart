import 'dart:convert';
import 'dart:io' as io;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The file type FileInfo wants lives in package:file, which flutter_cache_manager
// brings in; a test fixture is the only place this repo needs to name it.
// ignore: depend_on_referenced_packages
import 'package:file/local.dart';

import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/utils/app_image_cache.dart';
import 'package:music_streaming_app/widgets/fallback_network_image.dart';
import 'package:music_streaming_app/widgets/global_music_overlay.dart';

/// THE HERO ARTWORK IS DECODED ONCE.
///
/// 1. The overlay warms the player's artwork while the player is closed
///    (`_precacheHeroArtwork`). That only helps if the warm entry is the one the
///    player reads: an [ImageCache] key is the provider's own key, and a
///    `CachedNetworkImageProvider(maxWidth:, maxHeight:)` keys (and loads)
///    nothing like the `ResizeImage(CachedNetworkImageProvider(url), width:)`
///    that `CachedNetworkImage(memCacheWidth:)` hands to its `Image`. Before the
///    fix every track change decoded the hero twice, the second time
///    mid-animation.
/// 2. During the lyrics morph the hero used to ask for a smaller decode once the
///    flight passed halfway. A different size is a different key: a second
///    decode on an animated frame, and the placeholder shown until it landed.
///
/// Every assertion drives the real overlay / the real player. The network is a
/// counting cache manager: one `load` is one decode the engine pays for.

const _art = 'https://lh3.googleusercontent.com/hero-art=w60-h60';
const _outgoingArt = 'https://lh3.googleusercontent.com/outgoing-art=w60-h60';

// A 1x1 PNG: the smallest thing the engine will decode.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

abstract class _ManagerBase extends Fake implements BaseCacheManager {}

/// Counts every request the image providers make and answers each with the same
/// real PNG, so a load really decodes.
class _CountingManager extends _ManagerBase with ImageCacheManager {
  _CountingManager(this._path);

  final String _path;

  /// `url|maxWidth|maxHeight` per request, in order.
  final List<String> loads = [];

  Stream<FileResponse> _answer(String url) => Stream.value(FileInfo(
        const LocalFileSystem().file(_path),
        FileSource.Online,
        DateTime.now().add(const Duration(days: 1)),
        url,
      ));

  @override
  Stream<FileResponse> getFileStream(String url,
      {String? key, Map<String, String>? headers, bool withProgress = false}) {
    loads.add('$url|-|-');
    return _answer(url);
  }

  @override
  Stream<FileResponse> getImageFile(String url,
      {String? key,
      Map<String, String>? headers,
      bool withProgress = false,
      int? maxHeight,
      int? maxWidth}) {
    loads.add('$url|${maxWidth ?? '-'}|${maxHeight ?? '-'}');
    return _answer(url);
  }
}

class _Provider extends MusicProvider {
  _Provider(this._track);

  final Track _track;

  final ValueNotifier<TransitionUiState> mix =
      ValueNotifier<TransitionUiState>(TransitionUiState.idle);

  /// The song a mix is leaving: its art is laid over the hero, fading away, after the handoff.
  Track? outgoing;

  @override
  Track? get currentTrack => _track;

  @override
  ValueListenable<TransitionUiState> get transitionState => mix;

  @override
  Track? windowedTrack(String id) => id == outgoing?.id ? outgoing : null;

  @override
  bool get isPlaying => true;

  @override
  Duration get duration => const Duration(minutes: 4);

  @override
  Duration get position => const Duration(seconds: 10);

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  bool get isLoadingLyrics => false;

  @override
  bool get isMiniPlayerVisible => false;
}

Track _track({String art = _art, String id = 'track1234567'}) => Track(
      id: id,
      trackName: 'Borderline',
      artistName: 'Tame Impala',
      albumName: 'Currents',
      previewUrl: '',
      albumArtUrl: art,
    );

final _heroBox = find.byKey(const ValueKey('now_playing_album_art'));

/// The images the hero box holds right now (its own artwork and, during a mix,
/// the outgoing one fading away over it once the session has moved on).
Finder get _heroImages =>
    find.descendant(of: _heroBox, matching: find.byType(Image));

/// What the hero asks the engine to decode: the width of each `ResizeImage`.
List<int?> _decodeWidths(WidgetTester tester) => [
      for (final e in _heroImages.evaluate())
        if ((e.widget as Image).image case final ResizeImage r) r.width else null,
    ];

/// A provider whose own start-up runs on the real clock. With no network here it
/// fails its home fetch and keeps a retry loop with 2 s pauses going; as fake-clock
/// timers those would be left pending when a test that spends real time ends.
Future<_Provider> _provider(WidgetTester tester, Track track) async =>
    (await tester.runAsync(() async => _Provider(track)))!;

/// Ends a test the way a screen would: the tree goes, then the provider.
Future<void> _finish(WidgetTester tester, _Provider provider) async {
  await tester.pumpWidget(const SizedBox.shrink());
  provider.dispose();
}

/// The app's grey music-note box, shown until the picture's first frame.
int _placeholders(WidgetTester tester) => find
    .descendant(of: _heroBox, matching: find.byIcon(Icons.music_note))
    .evaluate()
    .length;

/// Lets real IO and the engine's decoder run (neither advances under the test
/// binding's fake clock) until the hero's placeholder has been replaced and has
/// finished fading out.
Future<void> _loadHero(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 100));
    if (_placeholders(tester) == 0 && _heroImages.evaluate().isNotEmpty) return;
  }
  fail('the hero never replaced its placeholder');
}

void main() {
  late io.Directory dir;
  late _CountingManager manager;

  setUpAll(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // These tests spend real time (a provider starts up on the real clock), which
    // lets MusicProvider's own start-up reach the platform. Its one-shot `check` is
    // left unanswered (it reports and carries on, as in every other test that builds
    // a provider); answering it would start a speed test with a 5 s timer. The
    // status stream would throw, unhandled, so that one gets an answer.
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (call) async => null,
    );
    dir = io.Directory.systemTemp.createTempSync('hero_art_');
    final file = io.File('${dir.path}${io.Platform.pathSeparator}art.png')
      ..writeAsBytesSync(_png);
    manager = _CountingManager(file.path);
  });

  tearDownAll(() {
    // Not restored: reading the default manager would build the real one (it
    // needs path_provider), and each test file runs in its own isolate.
    try {
      dir.deleteSync(recursive: true);
    } on io.FileSystemException {
      // Windows can hold the PNG a moment after the last decode.
    }
  });

  setUp(() {
    manager.loads.clear();
    CachedNetworkImageProvider.defaultCacheManager = manager;
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
  });

  Widget overlay(_Provider provider) => MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: provider),
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
        ],
        child: const MaterialApp(
          home: GlobalMusicOverlay(child: SizedBox.expand()),
        ),
      );

  // Without a ThemeProvider, as lyric_morph_test builds it: with one, a track with
  // artwork starts a timer the binding flags when the test ends.
  Widget player(_Provider provider) =>
      ChangeNotifierProvider<MusicProvider>.value(
        value: provider,
        child: MaterialApp(
          home: NowPlayingScreen(track: provider.currentTrack!),
        ),
      );

  group('the overlay warms the entry the player reads', () {
    testWidgets('the overlay\'s warm is the ImageCache entry the hero builds on',
        (tester) async {
      final provider = await _provider(tester, _track());

      // 1. What the player's hero asks the ImageCache for.
      await tester.pumpWidget(player(provider));
      await tester.pump();
      expect(_heroImages, findsWidgets, reason: 'the player draws its artwork');
      final heroKey = await (tester.widget<Image>(_heroImages.first).image)
          .obtainKey(ImageConfiguration.empty);

      // 2. A cold cache and a closed player: only the overlay's warm runs.
      final cache = PaintingBinding.instance.imageCache;
      cache.clear();
      cache.clearLiveImages();
      await tester.pumpWidget(overlay(provider));
      await tester.pump();

      expect(cache.containsKey(heroKey), isTrue,
          reason: 'the hero reads this exact entry, so the warm must put it '
              'there; anything else is a second decode on the first frame');
      await _finish(tester, provider);
    });

    testWidgets('building the hero after the warm costs no second load',
        (tester) async {
      final provider = await _provider(tester, _track());
      await tester.pumpWidget(overlay(provider));
      await tester.pump();

      final warmed = List<String>.of(manager.loads);
      expect(warmed, hasLength(1), reason: 'the overlay warms the artwork once');

      // The player's artwork, built the way the player builds it. It must find
      // what the overlay warmed.
      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 300,
          height: 300,
          child: FallbackNetworkImage.forUrl(
            _art,
            memCacheWidth: AppImageCache.heroMemCache,
            placeholder: const SizedBox.shrink(),
          ),
        ),
      ));
      await tester.pump();

      expect(manager.loads, warmed,
          reason: 'the hero found the warmed entry, so it asked for nothing '
              'more: ${manager.loads}');
      await _finish(tester, provider);
    });
  });

  group('one decode per flight', () {
    testWidgets('the lyrics morph never changes what the hero decodes',
        (tester) async {
      final provider = await _provider(tester, _track());
      await tester.pumpWidget(player(provider));
      await _loadHero(tester);

      final atRest = _decodeWidths(tester);
      expect(atRest, [AppImageCache.heroMemCache]);
      final loadsAtRest = manager.loads.length;

      // Open the lyrics: the artwork shrinks to the header across ~420 ms. Walk
      // the whole flight, and the return.
      Future<void> fly() async {
        await tester.tap(_heroBox);
        await tester.pump();
        for (var i = 0; i < 22; i++) {
          await tester.pump(const Duration(milliseconds: 35));
          expect(_decodeWidths(tester), atRest,
              reason: 'frame $i: a new size is a new ImageCache key, so a new '
                  'decode on an animated frame');
          expect(_placeholders(tester), 0,
              reason: 'frame $i: the hero showed its placeholder mid-flight');
        }
      }

      await fly(); // open
      await tester.pump(const Duration(milliseconds: 400));
      await fly(); // close

      expect(manager.loads.length, loadsAtRest,
          reason: 'no load after the hero first landed: ${manager.loads}');
      await _finish(tester, provider);
    });

    testWidgets('the outgoing mix artwork keeps the hero decode too',
        (tester) async {
      // The moment after the handoff: the hero already shows the incoming song, and the song
      // that left is laid over it, fading away.
      final provider = await _provider(tester, _track())
        ..outgoing = _track(art: _outgoingArt, id: 'outgoing1234');
      await tester.pumpWidget(player(provider));
      await _loadHero(tester);

      provider.mix.value = const TransitionUiState(
        phase: TransitionPhase.fading,
        progress: 0.6,
        outgoingId: 'outgoing1234',
        incomingId: 'track1234567',
        isMix: true,
        handedOff: true,
        spanMs: 8000,
      );
      await tester.pump();
      expect(_decodeWidths(tester), hasLength(2),
          reason: 'the hero and the outgoing artwork');
      expect(_decodeWidths(tester).toSet(), {AppImageCache.heroMemCache});

      await tester.tap(_heroBox);
      await tester.pump();
      for (var i = 0; i < 22; i++) {
        await tester.pump(const Duration(milliseconds: 35));
        expect(_decodeWidths(tester).toSet(), {AppImageCache.heroMemCache},
            reason: 'frame $i: the outgoing art changed size mid-flight');
      }
      await _finish(tester, provider);
    });
  });
}
