import 'dart:convert';
import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// The file type FileInfo wants lives in package:file, which flutter_cache_manager
// brings in; a test fixture is the only place this repo needs to name it.
// ignore: depend_on_referenced_packages
import 'package:file/local.dart';

import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/global_music_overlay.dart';
import 'package:music_streaming_app/widgets/liquid_glass_nav_bar.dart';
import 'package:music_streaming_app/widgets/player_dock.dart';

/// The real overlay, over a stand-in page, with the real Now Playing screen as the
/// player, parked at any point of a dock flight.
///
/// The page is what the page under the real flight has: a list with pictures and
/// the real glass tab bar with the real pill as its accessory (what MainScreen
/// puts there). Nothing here is the app's shell, its feed or its ambient wash, so
/// a number measured on this scene is a floor for the app's.
const flightSceneSize = Size(400, 900);

// A 1x1 PNG: the smallest thing the engine will decode.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

const _art = 'https://lh3.googleusercontent.com/flight-art=w60-h60';

abstract class _ManagerBase extends Fake implements BaseCacheManager {}

/// Answers every image request with the same real PNG, so the artwork decodes.
class _Manager extends _ManagerBase with ImageCacheManager {
  _Manager(this._path);

  final String _path;

  Stream<FileResponse> _answer(String url) => Stream.value(FileInfo(
        const LocalFileSystem().file(_path),
        FileSource.Online,
        DateTime.now().add(const Duration(days: 1)),
        url,
      ));

  @override
  Stream<FileResponse> getFileStream(String url,
          {String? key, Map<String, String>? headers, bool withProgress = false}) =>
      _answer(url);

  @override
  Stream<FileResponse> getImageFile(String url,
          {String? key,
          Map<String, String>? headers,
          bool withProgress = false,
          int? maxHeight,
          int? maxWidth}) =>
      _answer(url);
}

class _Provider extends MusicProvider {
  _Provider(this._track);

  Track _track;
  final ValueNotifier<TransitionUiState> mix =
      ValueNotifier<TransitionUiState>(TransitionUiState.idle);

  @override
  Track? get currentTrack => restored ? _track : null;

  /// False until the last session's song is back, as at a cold start.
  bool restored = true;

  void restore() {
    restored = true;
    notifyListeners();
  }

  @override
  ValueListenable<TransitionUiState> get transitionState => mix;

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

  /// What the transport buttons asked for, by name.
  final List<String> asked = [];

  @override
  Future<void> skipToNext({bool byListener = true}) async => asked.add('next');

  @override
  Future<void> skipToPrevious() async => asked.add('previous');

  @override
  Future<void> pauseTrack() async => asked.add('pause');

  @override
  Future<void> resumeTrack() async => asked.add('resume');
}

class _Shell extends StatelessWidget {
  const _Shell();

  @override
  Widget build(BuildContext context) => Scaffold(
        extendBody: true,
        body: ListView.builder(
          itemCount: 40,
          itemBuilder: (context, i) => SizedBox(
            height: 72,
            child: Row(children: [
              ColoredBox(
                color: Color(0xFF204060 + i * 0x040404),
                child: const SizedBox(width: 56, height: 56),
              ),
              Text('Song $i'),
            ]),
          ),
        ),
        bottomNavigationBar: LiquidGlassNavBar(
          currentIndex: 0,
          onTap: (_) {},
          searchMode: false,
          minimizeController: lgw.GlassTabBarMinimizeController(
            behavior: lgw.GlassBarMinimizeBehavior.onScrollDown,
          ),
          items: const [
            BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
            BottomNavigationBarItem(icon: Icon(Icons.explore), label: 'Explore'),
            BottomNavigationBarItem(icon: Icon(Icons.library_music), label: 'Library'),
          ],
        ),
      );
}

/// Call once per file, from `setUpAll`: the artwork's network is a PNG on disk.
io.Directory setUpFlightScene() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  SharedPreferences.setMockInitialValues(<String, Object>{});
  binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
    (call) async => null,
  );
  final dir = io.Directory.systemTemp.createTempSync('flight_scene_');
  final file = io.File('${dir.path}${io.Platform.pathSeparator}art.png')
    ..writeAsBytesSync(_png);
  CachedNetworkImageProvider.defaultCacheManager = _Manager(file.path);
  return dir;
}

void tearDownFlightScene(io.Directory dir) {
  try {
    dir.deleteSync(recursive: true);
  } on io.FileSystemException {
    // Windows can hold the PNG a moment after the last decode.
  }
}

/// A mounted scene and the hand that parks its panel.
class FlightScene {
  FlightScene._(this._tester, this._boundary, this._provider);

  final WidgetTester _tester;
  final _Provider _provider;

  MusicProvider get provider => _provider;

  List<String> get asked => _provider.asked;

  /// The next song starts, wherever the panel is.
  void changeTrack(String name) {
    _provider._track = Track(
      id: 'next$name',
      trackName: name,
      artistName: _provider._track.artistName,
      albumName: _provider._track.albumName,
      previewUrl: '',
      albumArtUrl: _art,
    );
    _provider.restore();
  }
  final GlobalKey _boundary;
  double _at = 0.0;

  /// The scene as the test engine draws it: RGBA, [flightSceneSize].
  Future<Uint8List> pixels() async {
    final box = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await _tester.runAsync(() => box.toImage());
    final data = await _tester.runAsync(() => image!.toByteData(format: ui.ImageByteFormat.rawRgba));
    return data!.buffer.asUint8List();
  }

  /// The panel's progress: 0 closed, 1 open.
  double get at => _at;

  /// The finger's whole trip: the sheet's top edge goes from the top of the
  /// screen to the top of the pill, under it.
  double get travel => PlayerDock.instance.pillRect()!.top;

  void _pull(double to) {
    // A hair past the end, so rounding never leaves the panel short of open.
    PlayerDock.instance.onPull!((_at - to) * travel - (to >= 1 ? 1 : 0));
    _at = to;
  }

  /// Parks the panel at [t] as a finger would, with the dock frame live. The dock
  /// needs one frame of the player's layout behind it, so the first move is a hair.
  Future<void> park(double t) async {
    if (_at <= 0.0) {
      _pull(0.01);
      await _tester.pump();
      await _tester.pump(const Duration(milliseconds: 16));
    }
    _pull(t);
    await _tester.pump();
    await _tester.pump(const Duration(milliseconds: 16));
  }
}

Future<FlightScene> mountFlightScene(WidgetTester tester,
    {bool aboveTheNavigator = false, Size size = flightSceneSize}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  addTearDown(PlayerDock.instance.debugReset);
  PlayerDock.instance.debugReset();

  final cache = PaintingBinding.instance.imageCache;
  cache.clear();
  cache.clearLiveImages();

  final track = Track(
    id: 'flight1234567',
    trackName: 'Borderline',
    artistName: 'Tame Impala',
    albumName: 'Currents',
    previewUrl: '',
    albumArtUrl: _art,
  );
  final provider = (await tester.runAsync(() async => _Provider(track)))!;
  provider.restored = !aboveTheNavigator;
  final theme = ThemeProvider();
  final boundary = GlobalKey();
  await tester.pumpWidget(RepaintBoundary(
    key: boundary,
    child: MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: provider),
        ChangeNotifierProvider<ThemeProvider>.value(value: theme),
      ],
      child: MaterialApp(
        theme: GlassTheme.build(AccentColors.peach).copyWith(
          splashFactory: NoSplash.splashFactory,
        ),
        // Over the app's navigator, as main.dart has it, with a shell that takes
        // every back.
        builder: aboveTheNavigator
            ? (context, child) => GlobalMusicOverlay(child: child!)
            : null,
        home: aboveTheNavigator
            ? const PopScope(canPop: false, child: _Shell())
            : const GlobalMusicOverlay(child: _Shell()),
      ),
    ),
  ));
  if (aboveTheNavigator) {
    await tester.pump(const Duration(milliseconds: 100));
    provider.restore();
  }
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.byKey(const ValueKey('mini_player_lens')), findsOneWidget,
      reason: 'the pill is hosted by the tab bar, as in the app');
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
    theme.dispose();
  });
  return FlightScene._(tester, boundary, provider);
}

/// The mean of |a - b| over the red, green and blue bytes, in 0..255.
double meanPixelDiff(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var sum = 0;
  var n = 0;
  for (var i = 0; i < a.length; i += 4) {
    for (var c = 0; c < 3; c++) {
      sum += (a[i + c] - b[i + c]).abs();
      n++;
    }
  }
  return n == 0 ? 0 : sum / n;
}

/// [meanPixelDiff] over the pixels inside [region] of an image [width] wide.
double meanPixelDiffIn(Uint8List a, Uint8List b, {required int width, required Rect region}) {
  expect(a.length, b.length);
  var sum = 0;
  var n = 0;
  for (var y = region.top.floor(); y < region.bottom.ceil(); y++) {
    for (var x = region.left.floor(); x < region.right.ceil(); x++) {
      final i = (y * width + x) * 4;
      for (var c = 0; c < 3; c++) {
        sum += (a[i + c] - b[i + c]).abs();
        n++;
      }
    }
  }
  return n == 0 ? 0 : sum / n;
}
