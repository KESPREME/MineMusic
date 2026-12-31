import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/m3/components/m3_chip.dart';
import 'package:music_streaming_app/m3/components/m3_sheet.dart';
import 'package:music_streaming_app/m3/components/m3_slider.dart';
import 'package:music_streaming_app/m3/components/m3_switch.dart';
import 'package:music_streaming_app/m3/sheets/m3_sleep_timer_sheet.dart';
import 'package:music_streaming_app/m3/sheets/m3_song_sheets.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/lofi_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/audio_output_service.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_service.dart';
import 'package:music_streaming_app/utils/audio_facts.dart';
import 'package:music_streaming_app/widgets/song_sheet_plan.dart';
import 'package:music_streaming_app/widgets/themed_album_detail_screen.dart';
import 'package:music_streaming_app/widgets/themed_artist_detail_screen.dart';
import 'package:music_streaming_app/widgets/themed_options_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Track _song({
  String id = 'abcdefghijk',
  String album = 'Troubadour',
  String artist = 'Artist',
  String source = 'youtube',
}) =>
    Track(
      id: id,
      trackName: 'A fairly long song title that will not fit on one line',
      artistName: artist,
      albumName: album,
      albumArtUrl: '',
      previewUrl: '',
      source: source,
      duration: const Duration(minutes: 3, seconds: 5),
    );

class _Music extends MusicProvider {
  AudioFacts? facts;
  @override
  Future<AudioFacts?> audioFactsFor(Track track) async => facts;

  final log = <String>[];
  final downloaded = <String>{};
  final running = <String, bool>{};
  final states = <LyricsProvider, ProviderState>{};
  LyricsProvider? source;
  Track? current;
  int? sleep;

  late final LofiController lofiController =
      LofiController(onChanged: (_) => notifyListeners());
  bool canvas = false;
  @override
  LofiController get lofi => lofiController;
  @override
  bool get isLofiEnabled => lofiController.enabled;
  @override
  bool get animatedCanvasEnabled => canvas;
  @override
  Future<void> setAnimatedCanvasEnabled(bool value) async {
    log.add('canvas $value');
    canvas = value;
    notifyListeners();
  }

  @override
  Track? get currentTrack => current;
  @override
  bool get isPlaying => current != null;
  @override
  bool isTrackDownloadedSync(String trackId) => downloaded.contains(trackId);
  @override
  Map<String, bool> get isDownloading => running;
  @override
  Future<void> downloadTrack(Track track) async => log.add('download');
  @override
  void cancelDownload(String trackId) => log.add('cancel');
  @override
  Future<void> deleteDownloadedTrack(String trackId) async {
    downloaded.remove(trackId);
    log.add('delete download');
  }

  @override
  void playNext(Track track) {
    log.add('next');
    super.playNext(track);
  }

  @override
  void addToQueue(Track track) {
    log.add('queue');
    super.addToQueue(track);
  }

  @override
  int? get sleepTimerChoice => sleep;
  @override
  void setSleepTimer(int minutes) {
    log.add('sleep $minutes');
    sleep = minutes < 0 ? null : minutes;
    notifyListeners();
  }

  @override
  LyricsProvider? get lyricsSourceProvider => source;
  @override
  ProviderState lyricsStateOf(LyricsProvider provider) =>
      states[provider] ?? ProviderState.notFetched;
  @override
  Future<void> selectLyricsProvider(LyricsProvider provider) async {
    log.add('source ${provider.name}');
    source = provider;
    notifyListeners();
  }

  @override
  void refreshLyricsForSourceChange() => log.add('lyrics again');
}

class _Audio extends AudioOutputService {
  final log = <String>[];

  @override
  Future<void> openBluetoothSettings() async => log.add('bluetooth');
  @override
  Future<void> openSoundSettings() async => log.add('sound');
  @override
  Future<void> setDeviceVolume(double value, {bool notify = true}) async {
    volume = value;
    log.add('volume ${notify ? 'done' : 'held'}');
    if (notify) notifyListeners();
  }
}

enum _Look { dark, light, black }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Music music;
  late ThemeProvider themes;
  late _Audio audio;
  late List<String> shared;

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
    ModalRouteTracker.debugReset();
    music.log.clear();
    music.downloaded.clear();
    music.running.clear();
    music.states.clear();
    music.source = null;
    music.current = null;
    music.sleep = null;
    music.canvas = false;
    music.lofiController.setEnabled(false);
    music.clearQueue();
    music.setHideMiniPlayer(false);
    music.setPlayerExpanded(false);
    for (final playlist in List<Playlist>.of(music.userPlaylists)) {
      music.deletePlaylistWithUndo(playlist.id);
    }
    music.unlikeSong(_song().id);
    audio = _Audio();
    shared = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/share'),
            (call) async {
      shared.add(call.method);
      return 'ok';
    });
  });

  /// A page with a button that runs [open]. With [player], the page is on the
  /// player's own navigator.
  Future<void> pump(
    WidgetTester tester,
    void Function(BuildContext) open, {
    Size size = const Size(400, 900),
    double textScale = 1,
    bool rtl = false,
    _Look look = _Look.dark,
    bool player = false,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    Widget page() => Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => open(context),
                child: const Text('open'),
              ),
            ),
          ),
        );

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ChangeNotifierProvider<AudioOutputService>.value(value: audio),
      ],
      child: MaterialApp(
        theme: M3Theme.build(
          scheme: schemeFromSeed(M3Color.fallbackSeed,
              look == _Look.light ? Brightness.light : Brightness.dark),
          black: look == _Look.black,
        ),
        builder: (context, child) => Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: child!,
        ),
        home: player
            ? Navigator(
                key: music.playerNavigatorKey,
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => page()),
              )
            : Navigator(
                key: mainNavigatorKey,
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => page()),
              ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> song(
    WidgetTester tester, {
    Track? track,
    SongSheetOrigin origin = SongSheetOrigin.auto,
    String? playlistId,
    VoidCallback? onDislike,
  }) =>
      pump(
        tester,
        (context) => showM3SongSheet(context,
            track: track ?? _song(),
            origin: origin,
            playlistId: playlistId,
            onDislike: onDislike),
      );

  Finder action(SongAction a) => find.byKey(ValueKey(a)).first;

  /// Pulls the sheet up first when [a] is still below the screen.
  Future<void> reveal(WidgetTester tester, SongAction a) async {
    final foot = tester.view.physicalSize.height - 24;
    if (tester.getCenter(action(a)).dy > foot &&
        find.bySemanticsLabel('Expand sheet').evaluate().isNotEmpty) {
      await tester.tap(find.byKey(M3Sheet.handleKey).first);
      // Not pumpAndSettle: a download's loader never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.ensureVisible(action(a));
  }

  Future<void> tapAction(WidgetTester tester, SongAction a) async {
    await reveal(tester, a);
    await tester.tap(action(a));
    await tester.pump();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  void gone() => expect(find.byType(M3Sheet), findsNothing);

  group('the song sheet', () {
    testWidgets('from the player, lo-fi and the animated cover are switches',
        (tester) async {
      music.current = _song();
      await song(tester, origin: SongSheetOrigin.nowPlaying);
      List<bool> values() => [
            for (final s in tester.widgetList<M3Switch>(find.byType(M3Switch)))
              s.value
          ];
      expect(find.text('Lo-fi'), findsOneWidget);
      expect(find.text('Animated cover art'), findsOneWidget);
      expect(find.text('Plays a looping video cover when a song has one'),
          findsOneWidget);
      expect(values(), [false, false]);

      await tapText(tester, 'Lo-fi');
      expect(music.lofiController.enabled, isTrue);
      expect(values(), [true, false]);
      await tapText(tester, 'Animated cover art');
      expect(music.log, ['canvas true']);
      expect(values(), [true, true]);

      // Nowhere else: they are the player's, not the song's.
      await tester.pumpWidget(const SizedBox());
      await song(tester, origin: SongSheetOrigin.home);
      expect(find.byType(M3Switch), findsNothing);
    });

    testWidgets('each place gets the rows the plan gives it', (tester) async {
      for (final origin in SongSheetOrigin.values) {
        if (origin == SongSheetOrigin.auto) continue;
        final playlist = origin == SongSheetOrigin.playlist ? 'pl_1' : null;
        await song(tester, origin: origin, playlistId: playlist);
        final plan = planSongSheet(
          origin: origin,
          track: _song(),
          hasPlaylistId: playlist != null,
          isHistory: origin == SongSheetOrigin.history,
        );
        for (final a in SongAction.values) {
          expect(find.byKey(ValueKey(a)).evaluate().isNotEmpty, plan.has(a),
              reason: '$origin $a');
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('hides the mini player while it is up', (tester) async {
      await song(tester);
      expect(music.hideMiniPlayer, isTrue);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      gone();
      expect(music.hideMiniPlayer, isFalse);
    });

    testWidgets('Play next acts once, says so and closes', (tester) async {
      await song(tester, origin: SongSheetOrigin.home);
      await tapAction(tester, SongAction.playNext);
      expect(find.text('Playing next'), findsOneWidget);
      await tester.tap(action(SongAction.playNext));
      await tester.pumpAndSettle();
      expect(music.log, ['next']);
      expect(music.upNext.single.id, _song().id);
      expect(find.textContaining('next'), findsOneWidget);
      gone();
    });

    testWidgets('Add to queue and Share', (tester) async {
      await song(tester);
      await tapAction(tester, SongAction.addToQueue);
      await tester.pumpAndSettle();
      expect(music.log, ['queue']);
      gone();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tapAction(tester, SongAction.share);
      await tester.pumpAndSettle();
      expect(shared, hasLength(1));
      gone();
    });

    testWidgets('the like button toggles and stays open', (tester) async {
      await song(tester);
      await tester.tap(find.bySemanticsLabel('Like'));
      await tester.pumpAndSettle();
      expect(music.isSongLiked(_song().id), isTrue);
      expect(find.bySemanticsLabel('Unlike'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Unlike'));
      await tester.pumpAndSettle();
      expect(music.isSongLiked(_song().id), isFalse);
    });

    testWidgets('download, cancel, and remove after asking', (tester) async {
      await song(tester);
      await tapAction(tester, SongAction.download);
      await tester.pumpAndSettle();
      expect(music.log, ['download']);
      gone();

      music.log.clear();
      music.running[_song().id] = true;
      await tester.tap(find.text('open'));
      // The loader never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('0%'), findsOneWidget);
      await tapAction(tester, SongAction.download);
      expect(music.log, ['cancel']);
      await tester.pumpWidget(const SizedBox());

      music.log.clear();
      music.running.clear();
      music.downloaded.add(_song().id);
      await song(tester);
      await tapAction(tester, SongAction.download);
      await tester.pumpAndSettle();
      await tapText(tester, 'Cancel');
      expect(music.log, isEmpty);
      await tapAction(tester, SongAction.download);
      await tester.pumpAndSettle();
      await tapText(tester, 'Remove');
      expect(music.log, ['delete download']);
      // Stays open, and offers the download again.
      expect(find.byType(M3Sheet), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
    });

    testWidgets('in Downloads, removing closes the sheet', (tester) async {
      music.downloaded.add(_song().id);
      await song(tester, origin: SongSheetOrigin.downloads);
      await tapAction(tester, SongAction.removeDownload);
      await tester.pumpAndSettle();
      // The tile behind says Remove too.
      await tester.tap(find.text('Remove').last);
      await tester.pumpAndSettle();
      expect(music.log, ['delete download']);
      gone();
    });

    Future<Widget> pushed(WidgetTester tester, SongAction a) async {
      final routes = <Route<dynamic>>[];
      final navigator = mainNavigatorKey.currentState!;
      await tapAction(tester, a);
      // Read the new page before a frame would build it.
      navigator.popUntil((route) {
        routes.add(route);
        return true;
      });
      final route = routes.single as MaterialPageRoute<void>;
      final page = route.builder(navigator.context);
      navigator.removeRoute(route);
      await tester.pumpAndSettle();
      return page;
    }

    testWidgets('Go to album and Go to artist leave the player',
        (tester) async {
      music.setPlayerExpanded(true);
      await song(tester);
      final album = await pushed(tester, SongAction.goToAlbum);
      expect((album as ThemedAlbumDetailScreen).albumName, 'Troubadour');
      expect(music.isPlayerExpanded, isFalse);
      gone();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final artist = await pushed(tester, SongAction.goToArtist);
      expect((artist as ThemedArtistDetailScreen).artistName, 'Artist');
      gone();
    });

    testWidgets('a joint credit asks which artist', (tester) async {
      await song(tester, track: _song(artist: 'Ann, Bo'));
      await tapAction(tester, SongAction.goToArtist);
      await tester.pumpAndSettle();
      expect(find.text('Choose artist'), findsOneWidget);
      expect(find.byType(M3Sheet), findsNWidgets(2));
      await tester.tap(find.text('Bo'));
      final routes = <Route<dynamic>>[];
      mainNavigatorKey.currentState!.popUntil((route) {
        routes.add(route);
        return true;
      });
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Not interested calls back', (tester) async {
      var disliked = 0;
      await song(tester,
          origin: SongSheetOrigin.explore, onDislike: () => disliked++);
      await tapAction(tester, SongAction.notInterested);
      await tester.pumpAndSettle();
      expect(disliked, 1);
      gone();
    });

    testWidgets('Remove from queue', (tester) async {
      music.addToQueue(_song());
      await song(tester, origin: SongSheetOrigin.queue);
      await tapAction(tester, SongAction.removeFromQueue);
      expect(music.upNext, isEmpty);
      // The row is still there to say what happened.
      expect(find.text('Removed'), findsOneWidget);
      await tester.pump(Motion.entrance);
      await tester.pumpAndSettle();
      gone();
    });

    testWidgets('Remove from playlist can be undone', (tester) async {
      final playlist = await music.createPlaylistWith(
          name: 'Mine', tracks: [_song(), _song(id: 'other')]);
      await song(tester, playlistId: playlist!.id);
      await tapAction(tester, SongAction.removeFromPlaylist);
      await tester.pumpAndSettle();
      expect(music.playlistById(playlist.id)!.tracks, hasLength(1));
      gone();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(music.playlistById(playlist.id)!.tracks.first.id, _song().id);
    });

    testWidgets('Remove from history can be undone', (tester) async {
      music.debugSetRecentlyPlayed([_song(), _song(id: 'other')]);
      await song(tester, origin: SongSheetOrigin.history);
      await tapAction(tester, SongAction.removeFromHistory);
      await tester.pumpAndSettle();
      expect(music.recentlyPlayed.map((t) => t.id), ['other']);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(music.recentlyPlayed.first.id, _song().id);
    });

    testWidgets('Song info and Sleep timer open their sheets',
        (tester) async {
      await song(tester);
      await tapAction(tester, SongAction.songInfo);
      await tester.pumpAndSettle();
      expect(find.text('3:05'), findsOneWidget);
      expect(find.text('YouTube'), findsOneWidget);
      expect(find.text('Quality'), findsNothing, reason: 'it is not known');
      expect(find.byType(M3Sheet), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());

      music.facts = const AudioFacts('Opus', kbps: 141);
      await song(tester);
      await tapAction(tester, SongAction.songInfo);
      await tester.pumpAndSettle();
      expect(find.text('Quality'), findsOneWidget);
      expect(find.text('Opus \u00b7 141 kbps'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      await song(tester);
      await tapAction(tester, SongAction.sleepTimer);
      await tester.pumpAndSettle();
      // The sheet's heading, over the menu's row.
      expect(find.text('Sleep timer'), findsNWidgets(2));
      expect(find.byType(M3Sheet), findsNWidgets(2));
    });

    testWidgets('Material You opens it through the themed sheet',
        (tester) async {
      await tester.runAsync(() => themes.switchTheme(AppThemeMode.materialYou));
      addTearDown(() => themes.switchTheme(AppThemeMode.glassmorphism));
      var disliked = 0;
      await pump(
        tester,
        (context) => ThemedOptionsSheet.show(context,
            track: _song(),
            origin: SongSheetOrigin.explore,
            onDislike: () => disliked++),
      );
      expect(find.byType(M3SongMenu), findsOneWidget);
      await tapAction(tester, SongAction.notInterested);
      await tester.pumpAndSettle();
      expect(disliked, 1);
    });
  });

  group('sleep timer', () {
    Future<void> open(WidgetTester tester) =>
        pump(tester, showM3SleepTimerSheet);

    testWidgets('a preset, then time left, then off', (tester) async {
      var now = DateTime(2030);
      m3SleepClock = () => now;
      addTearDown(() => m3SleepClock = DateTime.now);

      await open(tester);
      expect(find.text('Off'), findsOneWidget);
      expect(find.text('Turn off'), findsNothing);
      await tapText(tester, '30 min');
      expect(music.log, ['sleep 30']);
      expect(find.text('Sleep timer set for 30 minutes'), findsOneWidget);
      gone();

      now = now.add(const Duration(minutes: 1));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Stops in 29:00'), findsOneWidget);
      now = now.add(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Stops in 28:58'), findsOneWidget);
      expect(
          tester
              .widget<M3Chip>(find.widgetWithText(M3Chip, '30 min'))
              .selected,
          isTrue);

      await tapText(tester, 'Turn off');
      expect(music.log.last, 'sleep -1');
      expect(music.sleep, isNull);
    });

    testWidgets('end of song and a custom length', (tester) async {
      await open(tester);
      await tapText(tester, 'End of song');
      expect(music.log, ['sleep 0']);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Stops when this song ends'), findsOneWidget);
      final slider = find.byType(M3Slider);
      await tester.tapAt(tester.getCenter(slider));
      await tester.pumpAndSettle();
      final minutes =
          tester.widget<M3Slider>(slider).value.round();
      expect(minutes, inInclusiveRange(55, 65));
      await tapText(tester, 'Start timer');
      expect(music.log.last, 'sleep $minutes');
    });

    testWidgets('a timer from elsewhere shows without a countdown',
        (tester) async {
      music.sleep = 45;
      await open(tester);
      expect(find.text('45 minute timer is on'), findsOneWidget);
    });
  });

  group('audio output', () {
    const devices = [
      AudioOutputDevice(id: 1, kind: 'phone', name: '', isActive: true),
      AudioOutputDevice(id: 2, kind: 'bluetooth', name: 'Buds', isActive: false),
      AudioOutputDevice(id: 3, kind: 'wired', name: '', isActive: false),
    ];

    testWidgets('picking a row opens its system page', (tester) async {
      audio.outputs = devices;
      await pump(tester, showM3OutputSheet);
      expect(find.text('Playing here'), findsOneWidget);
      await tapText(tester, 'Buds');
      expect(audio.log, ['bluetooth']);
      gone();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Wired headphones');
      expect(audio.log.last, 'sound');

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tapText(tester, 'This phone');
      expect(audio.log, ['bluetooth', 'sound']);
      gone();
    });

    testWidgets('the volume is set, and told once the finger lifts',
        (tester) async {
      audio
        ..outputs = devices
        ..volume = 0.2;
      await pump(tester, showM3OutputSheet);
      await tester.tapAt(tester.getCenter(find.byType(M3Slider)));
      await tester.pumpAndSettle();
      expect(audio.volume, closeTo(0.5, 0.05));
      expect(audio.log, ['volume held', 'volume done']);
    });
  });

  group('lyrics source', () {
    // Made inside a test: it opens an HTTP client.
    late LyricsService service;
    LyricsProvider at(int i) =>
        service.providerOrder.where(service.isEnabled).elementAt(i);

    setUp(() async {
      service = LyricsService();
      await service.resetProvidersToDefault();
    });

    testWidgets('a choice is made and the sheet goes once it shows',
        (tester) async {
      music.states[at(1)] = ProviderState.notFound;
      music.states[at(2)] = ProviderState.found;
      await pump(tester, showM3LyricsSourceSheet);
      expect(find.text('No source yet'), findsOneWidget);
      expect(find.text('Not found'), findsOneWidget);
      // Nothing to choose there.
      await tester.tap(find.text(at(1).displayName));
      await tester.pumpAndSettle();
      expect(music.log, isEmpty);
      await tapText(tester, at(2).displayName);
      expect(music.log, ['source ${at(2).name}']);
      gone();
    });

    testWidgets('order and on/off, and one lookup when it closes',
        (tester) async {
      final first = at(0);
      await pump(tester, showM3LyricsSourceSheet,
          size: const Size(400, 1600));
      await tapText(tester, 'Sources and order');
      final toggle = find.byWidgetPredicate(
          (w) => w is M3Switch && w.semanticLabel == first.displayName);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(service.isEnabled(first), isFalse);
      expect(music.log, isEmpty);

      // Drag the second source onto the first place.
      final second = service.providerOrder[1];
      final handle = find.byIcon(Icons.drag_indicator_rounded).at(1);
      final drag = await tester.startGesture(tester.getCenter(handle));
      await tester.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 6; i++) {
        await drag.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await drag.up();
      await tester.pumpAndSettle();
      expect(service.providerOrder.first, second);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(music.log, ['lyrics again']);
      // Back closed the upper sheet only.
      expect(find.byType(M3Sheet), findsOneWidget);
      expect(find.text(first.displayName), findsNothing);
    });

    testWidgets('the last source stays on', (tester) async {
      for (final p in service.providerOrder.skip(1)) {
        await service.setProviderEnabled(p, false);
      }
      await pump(tester, showM3LyricsSourceSheet,
          size: const Size(400, 1600));
      await tapText(tester, 'Sources and order');
      await tester.tap(find.byWidgetPredicate((w) =>
          w is M3Switch &&
          w.semanticLabel == service.providerOrder.first.displayName));
      await tester.pumpAndSettle();
      expect(service.isEnabled(service.providerOrder.first), isTrue);
      expect(find.text('At least one source must stay on.'), findsOneWidget);
    });
  });

  group('add to playlist', () {
    testWidgets('into the ticked playlists', (tester) async {
      final a = await music.createPlaylistWith(name: 'Road');
      await music.createPlaylistWith(name: 'Has it', tracks: [_song()]);
      await song(tester);
      await tapAction(tester, SongAction.addToPlaylist);
      await tester.pumpAndSettle();
      expect(find.text('Already in this playlist'), findsOneWidget);
      await tapText(tester, 'Road');
      await tapText(tester, 'Add to Road');
      expect(music.playlistById(a!.id)!.tracks.single.id, _song().id);
      expect(find.text('Added to Road'), findsOneWidget);
      gone();
    });

    testWidgets('a new playlist', (tester) async {
      await pump(tester,
          (context) => showM3AddToPlaylistSheet(context, [_song()]));
      await tapText(tester, 'New playlist');
      await tester.enterText(find.byType(TextField).first, 'Fresh');
      await tester.pump();
      await tapText(tester, 'Create');
      expect(music.userPlaylists.single.name, 'Fresh');
      expect(music.userPlaylists.single.tracks.single.id, _song().id);
      expect(find.text('Created "Fresh"'), findsOneWidget);
      gone();
    });

    testWidgets('many playlists can be searched', (tester) async {
      for (var i = 0; i < 6; i++) {
        await music.createPlaylistWith(name: 'List $i');
      }
      await pump(tester,
          (context) => showM3AddToPlaylistSheet(context, [_song()]));
      await tester.enterText(find.byType(TextField), 'list 3');
      await tester.pumpAndSettle();
      expect(find.text('List 3'), findsOneWidget);
      expect(find.text('List 1'), findsNothing);
    });
  });

  group('back', () {
    testWidgets('closes the sheet, not the page', (tester) async {
      await song(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      gone();
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('from the player the sheet is on the player\'s navigator',
        (tester) async {
      await pump(tester, (context) => showM3SongSheet(context, track: _song()),
          player: true);
      final navigator = music.playerNavigatorKey.currentState!;
      // What the shell's back handler looks at.
      expect(navigator.canPop(), isTrue);
      await tapAction(tester, SongAction.addToPlaylist);
      await tester.pumpAndSettle();
      expect(navigator.canPop(), isTrue);
      await tapText(tester, 'New playlist');
      // The dialog is there too, over the sheet.
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.byType(M3Sheet), findsNWidgets(2));
      navigator.pop();
      await tester.pumpAndSettle();
      // The song's sheet waited under it.
      expect(find.byType(M3SongMenu), findsOneWidget);
      expect(find.text('Add to playlist'), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();
      gone();
      expect(navigator.canPop(), isFalse);
    });
  });

  group('a sheet over the song\'s', () {
    Finder sheets() => find.byType(M3Sheet);

    testWidgets('the sleep timer comes back with the choice on its row',
        (tester) async {
      await song(tester);
      for (final (choice, shown) in [
        ('30 min', '30 min'),
        ('End of song', 'End of song'),
        ('Turn off', null),
      ]) {
        await tapAction(tester, SongAction.sleepTimer);
        await tester.pumpAndSettle();
        expect(sheets(), findsNWidgets(2));
        // The last one is the upper sheet's.
        await tester.tap(find.text(choice).last);
        await tester.pumpAndSettle();
        expect(sheets(), findsOneWidget, reason: choice);
        final row = action(SongAction.sleepTimer);
        for (final value in ['30 min', 'End of song']) {
          expect(find.descendant(of: row, matching: find.text(value)),
              value == shown ? findsOneWidget : findsNothing,
              reason: choice);
        }
      }
    });

    testWidgets('a song added to a playlist closes both', (tester) async {
      await music.createPlaylistWith(name: 'Road');
      await song(tester);
      await tapAction(tester, SongAction.addToPlaylist);
      await tester.pumpAndSettle();
      expect(sheets(), findsNWidgets(2));
      await tapText(tester, 'Road');
      await tapText(tester, 'Add to Road');
      expect(find.text('Added to Road'), findsOneWidget);
      gone();
    });

    testWidgets('a new playlist closes both too', (tester) async {
      await song(tester);
      await tapAction(tester, SongAction.addToPlaylist);
      await tester.pumpAndSettle();
      await tapText(tester, 'New playlist');
      await tester.enterText(find.byType(TextField).first, 'Fresh');
      await tester.pump();
      await tapText(tester, 'Create');
      expect(find.text('Created "Fresh"'), findsOneWidget);
      gone();
    });

    testWidgets('back, or a tap above, closes the upper one only',
        (tester) async {
      await song(tester);
      for (final close in [
        () => tester.binding.handlePopRoute(),
        () => tester.tapAt(const Offset(200, 10)),
      ]) {
        await tapAction(tester, SongAction.songInfo);
        await tester.pumpAndSettle();
        expect(sheets(), findsNWidgets(2));
        await close();
        await tester.pumpAndSettle();
        expect(sheets(), findsOneWidget);
        expect(find.byType(M3SongMenu), findsOneWidget);
      }
    });

    testWidgets('a double tap opens one', (tester) async {
      await song(tester);
      for (final a in [
        SongAction.addToPlaylist,
        SongAction.songInfo,
        SongAction.sleepTimer,
      ]) {
        await reveal(tester, a);
        await tester.pumpAndSettle();
        await tester.tap(action(a));
        await tester.tap(action(a), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(sheets(), findsNWidgets(2), reason: '$a');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(sheets(), findsOneWidget, reason: '$a');
      }
    });

    testWidgets('the song code is a dialog over the menu', (tester) async {
      await song(tester);
      await tapAction(tester, SongAction.code);
      await tester.pumpAndSettle();
      expect(find.byType(M3SongMenu), findsOneWidget);
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('a screen reader is brought back to the row', (tester) async {
      final handle = tester.ensureSemantics();
      final focused = <int>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility,
              (message) async {
        final event = message! as Map<Object?, Object?>;
        if (event['type'] == 'focus') focused.add(event['nodeId']! as int);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility, null));

      await song(tester);
      await tapAction(tester, SongAction.sleepTimer);
      await tester.pumpAndSettle();
      focused.clear();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(focused,
          contains(tester.getSemantics(action(SongAction.sleepTimer)).id));
      handle.dispose();
    });

    testWidgets('it opens where it was left, pulled up', (tester) async {
      await song(tester);
      await reveal(tester, SongAction.sleepTimer);
      await tester.pumpAndSettle();
      final row = tester.getRect(action(SongAction.sleepTimer));
      await tester.tap(action(SongAction.sleepTimer));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getRect(action(SongAction.sleepTimer)), row);
    });
  });

  group('the song sheet opens at its main actions', () {
    Future<void> open(WidgetTester tester,
            {Size size = const Size(412, 915),
            double textScale = 1,
            bool rtl = false}) =>
        pump(
          tester,
          (context) => showM3SongSheet(context,
              track: _song(), origin: SongSheetOrigin.nowPlaying),
          size: size,
          textScale: textScale,
          rtl: rtl,
        );
    double top(WidgetTester tester) =>
        tester.getTopLeft(find.byKey(M3Sheet.surfaceKey)).dy;

    testWidgets('the rest is a pull away', (tester) async {
      music.current = _song();
      await open(tester);
      // The player's own header stays clear above it.
      expect(top(tester), greaterThan(915 * 0.2));
      final rest = top(tester);
      expect(tester.getRect(action(SongAction.goToArtist)).bottom,
          lessThanOrEqualTo(915));
      expect(tester.getRect(action(SongAction.sleepTimer)).top,
          greaterThanOrEqualTo(915));
      expect(find.bySemanticsLabel('Expand sheet'), findsOneWidget);

      await tester.drag(find.text('Animated cover art'), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(top(tester), lessThan(rest));
      for (final a in [SongAction.songInfo, SongAction.sleepTimer]) {
        expect(tester.getRect(action(a)).bottom, lessThanOrEqualTo(915));
      }
    });

    testWidgets('small screen, large text, right to left', (tester) async {
      for (final rtl in [false, true]) {
        await open(tester,
            size: const Size(360, 640), textScale: 1.3, rtl: rtl);
        expect(tester.takeException(), isNull, reason: 'rtl $rtl');
        await reveal(tester, SongAction.sleepTimer);
        await tester.pumpAndSettle();
        expect(tester.getRect(action(SongAction.sleepTimer)).bottom,
            lessThanOrEqualTo(640),
            reason: 'rtl $rtl');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('with reduced motion it is there at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(tester);
      expect(top(tester), greaterThan(915 * 0.2));
    });

    testWidgets('for a screen reader it opens whole', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(tester);
      expect(tester.getRect(action(SongAction.sleepTimer)).bottom,
          lessThanOrEqualTo(915));
    });
  });

  group('fits and builds', () {
    final sheets = <String, void Function(BuildContext)>{
      'song': (c) => showM3SongSheet(c,
          track: _song(),
          origin: SongSheetOrigin.queue,
          playlistId: 'pl_1',
          onDislike: () {}),
      'sleep': showM3SleepTimerSheet,
      'output': showM3OutputSheet,
      'lyrics': showM3LyricsSourceSheet,
      'playlist': (c) => showM3AddToPlaylistSheet(c, [_song()]),
    };

    for (final MapEntry(key: name, value: open) in sheets.entries) {
      testWidgets('$name: small screen, large text, right to left',
          (tester) async {
        audio.outputs = const [
          AudioOutputDevice(
              id: 1,
              kind: 'bluetooth',
              name: 'A headset with a very long product name indeed',
              isActive: true),
        ];
        music.sleep = 30;
        await music.createPlaylistWith(
            name: 'A playlist with a long name that goes on and on');
        for (final rtl in [false, true]) {
          await pump(tester, open,
              size: const Size(360, 640), textScale: 1.3, rtl: rtl);
          expect(tester.takeException(), isNull, reason: 'rtl $rtl');
          expect(find.byType(M3Sheet), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        }
      });

      testWidgets('$name: light, dark and black', (tester) async {
        for (final look in _Look.values) {
          await pump(tester, open, look: look);
          expect(tester.takeException(), isNull, reason: look.name);
          expect(find.byType(M3Sheet), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  });
}
