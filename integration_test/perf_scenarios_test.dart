// Scripted UI scenarios for the performance harness (plan T1-T9).
//
// Drives the REAL app (`main()` from lib/main.dart) and records one timeline
// per scenario with `binding.traceAction`. Run it with tool/perf/run_perf.ps1,
// which wraps `flutter drive --profile` and turns the timelines into a table;
// see docs/PERF-HARNESS.md.
//
// Rules this file follows:
//  * Time passes by pumping 8 ms at a time. Never `pumpAndSettle`: the app has
//    animations that repeat for as long as they are on screen, so it never settles.
//  * Every scenario runs twice, `_paused` and `_playing`. The gap between the two
//    is what playing audio costs the UI thread. Playback comes from a local file
//    so a run is repeatable (see `_fixturePaths`); without it only `_paused`
//    runs and the `_playing` rows say why.
//  * A scenario whose UI is not there (no playlist card on an empty Home, no
//    track loaded) is recorded as skipped with the reason, never failed.
//  * An error the app throws while a scenario runs does not end the run: it gets
//    a row of its own, `<name>_<phase>_error`, next to the measured one.
//  * Each scenario is played once untraced first, so the traced run is warm
//    (shaders, image decodes, route caches). Cold start is not measured here.
//  * No production code is touched and no keys were added to it. Finders use
//    the visible tab labels, the Semantics labels already in the widgets, widget
//    types, and `ValueKey` prefixes that already exist in the Home screen.
//
// Test code, not app code: it logs with `debugPrint` outside `kDebugMode` on
// purpose, because the run is a profile build.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/main.dart' as app;
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/innertube/innertube_service.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/bitchord_detail.dart';
import 'package:music_streaming_app/widgets/library/library_shelves.dart';
import 'package:music_streaming_app/widgets/mini_player.dart';
import 'package:music_streaming_app/widgets/themed_album_detail_screen.dart';
import 'package:music_streaming_app/widgets/themed_artist_detail_screen.dart';
import 'package:music_streaming_app/widgets/themed_nav_bar.dart';
import 'package:provider/provider.dart';

import '../test_driver/perf_guard.dart';
import '../test_driver/perf_math.dart' show kPerfMetaKey;

/// Where the audio fixture is looked for, in order. The first is the one
/// `run_perf.ps1 -Fixture` pushes; the second needs no storage permission.
/// Anything over 50 KB works (smaller files are treated as corrupt by the app).
const List<String> _fixturePaths = <String>[
  '/sdcard/Music/perf_fixture.mp3',
  '/sdcard/Android/data/com.example.music_streaming_app/files/perf_fixture.mp3',
];

/// How frames are scheduled while the test pumps; see `_framePolicy`.
const String _framePolicyName =
    String.fromEnvironment('PERF_FRAME_POLICY', defaultValue: 'benchmarkLive');

/// Comma-separated scenario names to run (all when empty), for quick re-runs.
const String _only = String.fromEnvironment('PERF_ONLY');

/// Frames come from the engine's vsync, as for a user. `benchmarkLive` makes a
/// pump a plain delay and lets the framework's own frame requests drive the
/// rendering. The Live binding schedules another frame after every frame, so
/// this harness cannot measure how many frames an IDLE screen draws (use the
/// PerfTrace `PERF_WINDOW` log lines for that); it measures what each frame
/// costs and whether transitions hold the refresh rate.
LiveTestWidgetsFlutterBindingFramePolicy get _framePolicy => switch (_framePolicyName) {
      'fadePointers' => LiveTestWidgetsFlutterBindingFramePolicy.fadePointers,
      'fullyLive' => LiveTestWidgetsFlutterBindingFramePolicy.fullyLive,
      'onlyPumps' => LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps,
      _ => LiveTestWidgetsFlutterBindingFramePolicy.benchmarkLive,
    };

const Duration _step = Duration(milliseconds: 8);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = _framePolicy;

  final log = PerfErrorLog();
  testWidgets('perf scenarios', (tester) => runKeepingAsyncErrors(
        () => _run(tester, binding, log),
        log,
        onError: (e, st) => debugPrint('PERF app error: $e\n$st'),
      ));
}

Future<void> _run(
  WidgetTester tester,
  IntegrationTestWidgetsFlutterBinding binding,
  PerfErrorLog log,
) async {
  final h = _Harness(tester, binding);
  final oldOnError = FlutterError.onError;
  app.main();
  await h.waitForApp();

  // The app installed its own handler; note what it reports, then pass it on.
  final appOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    // Silent reports are the expected ones (a cover that would not load).
    if (!details.silent) log.add(details.exceptionAsString());
    appOnError?.call(details);
  };

  final fixture = await _findFixture();
  h.meta['frame_policy'] = _framePolicyName;
  h.meta['build_mode'] = kProfileMode ? 'profile' : (kReleaseMode ? 'release' : 'debug');
  h.meta['os'] = Platform.operatingSystemVersion;
  h.meta['display_refresh_rate_hz'] = tester.view.display.refreshRate;
  h.meta['fixture'] = fixture.path ?? 'none: ${fixture.reason}';
  if (!kProfileMode) {
    debugPrint('PERF WARNING: not a profile build; timings are not representative.');
  }

  final wanted = _only.isEmpty
      ? null
      : _only.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();
  final scenarios = <_Scenario>[
    for (final s in _scenarios)
      if (wanted == null || wanted.contains(s.name)) s,
  ];

  h.reportErrors('startup', log);
  for (final phase in const <String>['paused', 'playing']) {
    h.phase = phase;
    String? unplayable;
    try {
      unplayable = await h.loadFixture(fixture);
    } catch (e, st) {
      debugPrint('PERF fixture load failed: $e\n$st');
      unplayable = 'loading the fixture threw: $e';
    }
    if (unplayable != null) h.meta['${phase}_phase_note'] = unplayable;
    h.reportErrors('load_$phase', log);
    for (final s in scenarios) {
      final key = '${s.name}_$phase';
      if (phase == 'playing' && unplayable != null) {
        h.skip(key, unplayable);
        continue;
      }
      debugPrint('PERF scenario $key');
      try {
        final String? reason = await s.run(h);
        if (reason != null) h.skip(key, reason);
      } catch (e, st) {
        debugPrint('PERF scenario $key failed: $e\n$st');
        h.skip(key, '$e', error: true);
      }
      try {
        await h.closeAll();
      } catch (e, st) {
        debugPrint('PERF closing after $key failed: $e\n$st');
        log.add(e);
      }
      h.reportErrors(key, log);
      // Read with the app in front: the rate at start-up can be the one from
      // before the display switched.
      h.meta['display_refresh_rate_hz_end'] = tester.view.display.refreshRate;
    }
  }
  FlutterError.onError = oldOnError;
}

// ---------------------------------------------------------------------------
// Fixture
// ---------------------------------------------------------------------------

class _Fixture {
  const _Fixture(this.path, this.reason);
  final String? path;
  final String reason;
}

/// The first readable fixture file, or why there is none. Opening a byte is the
/// readable test: on Android 13+ the file can exist and still be refused until
/// the audio permission is granted.
Future<_Fixture> _findFixture() async {
  final problems = <String>[];
  for (final p in _fixturePaths) {
    try {
      final f = File(p);
      if (!await f.exists()) {
        problems.add('$p is missing');
        continue;
      }
      if (await f.length() < 50 * 1024) {
        problems.add('$p is under 50 KB');
        continue;
      }
      await f.openRead(0, 1).first;
      return _Fixture(p, '');
    } catch (e) {
      problems.add('$p is not readable ($e)');
    }
  }
  return _Fixture(
    null,
    'no readable audio fixture: ${problems.join('; ')}. '
    'Push one with tool/perf/run_perf.ps1 -Fixture <file.mp3>.',
  );
}

// ---------------------------------------------------------------------------
// Harness
// ---------------------------------------------------------------------------

class _Harness {
  _Harness(this.tester, this.binding) {
    // The same map is filled in as the run goes, so a run that dies half way
    // still reports what it knew.
    binding.reportData ??= <String, dynamic>{};
    binding.reportData![kPerfMetaKey] = meta;
  }

  final WidgetTester tester;
  final IntegrationTestWidgetsFlutterBinding binding;

  /// `paused` or `playing`; the suffix of every report key.
  String phase = 'paused';

  /// Run facts for `meta.json`.
  final Map<String, dynamic> meta = <String, dynamic>{};

  MusicProvider get music => Provider.of<MusicProvider>(
        tester.element(find.byType(app.MainScreen)),
        listen: false,
      );

  /// Lets time pass, a frame at a time, for [d] of wall clock.
  Future<void> wait(Duration d) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed < d) {
      await tester.pump(_step);
    }
  }

  Future<void> ms(int n) => wait(Duration(milliseconds: n));

  /// Waits for the main screen, then lets start-up work (feed, update check,
  /// session restore) quieten down before anything is measured.
  Future<void> waitForApp() async {
    final clock = Stopwatch()..start();
    while (clock.elapsed < const Duration(seconds: 120)) {
      if (find.byType(ThemedNavBar).evaluate().isNotEmpty) break;
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(ThemedNavBar), findsWidgets, reason: 'the app never reached its main screen');
    await wait(const Duration(seconds: 8));
    await closeAll();
  }

  /// Taps the centre of the first hit-testable match. False when there is none.
  Future<bool> tap(Finder f) async {
    final hit = f.hitTestable();
    if (hit.evaluate().isEmpty) return false;
    await tester.tap(hit.first, warnIfMissed: false);
    return true;
  }

  /// The system back button, exactly as the engine delivers it. Only call it
  /// when something is open: at Home with nothing open it leaves the app.
  Future<void> systemBack() async {
    final message = const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/navigation',
      message,
      (_) {},
    );
  }

  bool get playerOpen => music.isPlayerExpanded;
  bool get pageOpen => mainNavigatorKey.currentState?.canPop() ?? false;

  /// Back, but only when the shell would use it to close something.
  Future<bool> backIfOpen() async {
    if (!playerOpen && !pageOpen) return false;
    await systemBack();
    return true;
  }

  /// Closes the player, pages, sheets and dialogs, so the next scenario starts
  /// from the tab bar.
  Future<void> closeAll() async {
    for (var i = 0; i < 5; i++) {
      if (playerOpen || pageOpen) {
        await systemBack();
      } else if (ModalRouteTracker.anyModalOpen.value &&
          (rootNavigatorKey.currentState?.canPop() ?? false)) {
        rootNavigatorKey.currentState!.pop();
      } else {
        break;
      }
      await ms(700);
    }
  }

  // The tab bar's own labels, found inside it so a "Home" on a page cannot match.
  Finder tabLabel(String label) =>
      find.descendant(of: find.byType(ThemedNavBar), matching: find.text(label));

  Finder get searchButton =>
      find.descendant(of: find.byType(ThemedNavBar), matching: find.byIcon(Icons.search_rounded));

  /// Switches tab like a user. When the bar is collapsed (after scrolling with a
  /// track loaded) the labels are not on screen, so ask the shell instead.
  Future<void> goTab(String label, int index) async {
    await closeAll();
    if (!await tap(tabLabel(label))) music.requestTab(index);
    await ms(800);
  }

  Future<void> goHome() => goTab('Home', 0);
  Future<void> goLibrary() => goTab('Library', 2);

  /// Opens the full player from the mini player. False when it never opened.
  Future<bool> openPlayer() async {
    if (music.currentTrack == null) return false;
    final mini = find.byType(MiniPlayer).hitTestable();
    if (mini.evaluate().isEmpty) return false;
    final r = tester.getRect(mini.first);
    // Left of centre: the title, not the transport buttons on the right.
    await tester.tapAt(Offset(r.left + r.width * 0.4, r.center.dy));
    final clock = Stopwatch()..start();
    while (!playerOpen && clock.elapsed < const Duration(seconds: 3)) {
      await ms(50);
    }
    await ms(1000);
    return playerOpen;
  }

  /// A Semantics node's widget, matched on its label, without turning the
  /// semantics tree on (which would slow every frame being measured).
  Finder semantics(String label) => find.byWidgetPredicate(
        (Widget w) => w is Semantics && w.properties.label == label,
        description: 'Semantics(label: $label)',
      );

  /// A widget whose `ValueKey<String>` starts with [prefix].
  Finder keyPrefix(String prefix) => find.byWidgetPredicate(
        (Widget w) {
          final k = w.key;
          return k is ValueKey<String> && k.value.startsWith(prefix);
        },
        description: 'key starting "$prefix"',
      );

  /// The app's own "Update available" sheet can open at any time after a launch
  /// and would be measured in place of the screen under it.
  Future<void> dismissUpdateSheet() async {
    if (await tap(find.text('Later'))) await ms(700);
  }

  /// Plays [body] once untraced (warm), then once under `traceAction`.
  Future<void> measure(String name, Future<void> Function() body) async {
    await dismissUpdateSheet();
    await body();
    await ms(600);
    await binding.traceAction(body, reportKey: '${name}_$phase');
    await ms(300);
  }

  /// Loads the fixture as a queue of 12 and leaves it paused or playing to suit
  /// [phase]. Returns why it cannot, or null on success.
  Future<String?> loadFixture(_Fixture fixture) async {
    final path = fixture.path;
    if (path == null) return fixture.reason;
    await closeAll();
    // Fresh ids per phase: playing the track that is already current toggles it.
    final tracks = <Track>[
      for (var i = 0; i < 12; i++)
        Track(
          id: 'perf_${phase}_$i',
          trackName: 'Perf fixture $i',
          artistName: 'Perf',
          albumName: 'Perf',
          previewUrl: path,
          source: 'local',
        ),
    ];
    await music.playOfflineTrack(tracks.first, contextList: tracks);
    await ms(3000);
    if (phase == 'paused') {
      await music.pauseTrack();
      await ms(1000);
      if (music.isPlaying) return 'the fixture would not pause';
    } else if (!music.isPlaying) {
      return 'the fixture loaded but audio is not playing';
    }
    return null;
  }

  /// A row for what the app threw since the last call, if it threw anything.
  void reportErrors(String key, PerfErrorLog log) {
    final line = log.take();
    if (line != null) skip('${key}_error', 'app error during $key: $line', error: true);
  }

  void skip(String key, String reason, {bool error = false}) {
    binding.reportData![key] = <String, dynamic>{
      'skipped': reason,
      if (error) 'error': true,
    };
  }
}

// ---------------------------------------------------------------------------
// Scenarios. Each returns null when it measured, or why it could not.
// ---------------------------------------------------------------------------

class _Scenario {
  const _Scenario(this.name, this.run);
  final String name;
  final Future<String?> Function(_Harness h) run;
}

final List<_Scenario> _scenarios = <_Scenario>[
  const _Scenario('tabs', _tabs),
  const _Scenario('push_pop', _pushPopHome),
  const _Scenario('push_pop_liked', _pushPopLiked),
  const _Scenario('player_open_close', _playerOpenClose),
  const _Scenario('lyrics_toggle', _lyricsToggle),
  const _Scenario('queue_toggle', _queueToggle),
  const _Scenario('options_sheet', _optionsSheet),
  const _Scenario('scroll_home', _scrollHome),
  const _Scenario('scroll_library', _scrollLibrary),
  const _Scenario('skip5', _skip5Open),
  const _Scenario('skip5_closed', _skip5Closed),
  const _Scenario('idle_home', _idleHome),
  const _Scenario('open_artist', _openArtist),
  const _Scenario('open_album', _openAlbum),
  const _Scenario('scroll_artist', _scrollArtist),
  const _Scenario('scroll_album', _scrollAlbum),
  const _Scenario('album_actions', _albumActions),
];

/// T1: Home, Library, Search, Home through the real tab bar.
Future<String?> _tabs(_Harness h) async {
  await h.goHome();
  if (h.tabLabel('Library').hitTestable().evaluate().isEmpty) {
    return 'the tab bar shows no "Library" label (collapsed?)';
  }
  await h.measure('tabs', () async {
    await h.tap(h.tabLabel('Library'));
    await h.ms(700);
    var inSearch = false;
    if (await h.tap(h.searchButton)) {
      inSearch = true;
      await h.ms(900);
    }
    // Home from the search bar: its tab if it is shown, else back (which leaves
    // search; the tab is Library, so back can never leave the app from here).
    if (!await h.tap(h.tabLabel('Home')) && inSearch) {
      await h.systemBack();
    }
    await h.ms(800);
    await h.tap(h.tabLabel('Home'));
    await h.ms(700);
  });
  return null;
}

/// T2 on Home: the first playlist card, then back.
Future<String?> _pushPopHome(_Harness h) async {
  await h.goHome();
  final card = h.keyPrefix('pl_');
  if (card.evaluate().isEmpty) {
    return 'no playlist card on Home (empty feed: offline or signed out)';
  }
  await h.tester.ensureVisible(card.first);
  await h.ms(400);
  if (card.hitTestable().evaluate().isEmpty) return 'the playlist card is not tappable';
  await h.measure('push_pop', () async {
    if (!await h.tap(card)) return;
    await h.ms(1000);
    await h.backIfOpen();
    await h.ms(900);
  });
  return null;
}

/// T2 offline: Library > Liked Songs (the same collection page as an album or
/// playlist, with no network needed), then back.
Future<String?> _pushPopLiked(_Harness h) async {
  await h.goLibrary();
  final row = find.text('Liked Songs');
  if (row.hitTestable().evaluate().isEmpty) return 'no "Liked Songs" entry on Library';
  await h.measure('push_pop_liked', () async {
    if (!await h.tap(row)) return;
    await h.ms(1000);
    await h.backIfOpen();
    await h.ms(900);
  });
  return null;
}

/// T3: the mini player opens the full player, back closes it.
Future<String?> _playerOpenClose(_Harness h) async {
  await h.goHome();
  if (h.music.currentTrack == null) return 'no track loaded';
  if (find.byType(MiniPlayer).hitTestable().evaluate().isEmpty) return 'no mini player on screen';
  await h.measure('player_open_close', () async {
    final mini = find.byType(MiniPlayer).hitTestable();
    if (mini.evaluate().isEmpty) return;
    final r = h.tester.getRect(mini.first);
    await h.tester.tapAt(Offset(r.left + r.width * 0.4, r.center.dy));
    await h.ms(1100);
    await h.backIfOpen();
    await h.ms(1000);
  });
  return null;
}

/// Opens the player, then runs [body] with the control named [label] inside it.
Future<String?> _inPlayer(
  _Harness h,
  String name,
  String label,
  Future<void> Function(Finder control) body,
) async {
  await h.goHome();
  if (!await h.openPlayer()) return 'the player did not open (no track loaded?)';
  final control = find.descendant(
    of: find.byType(NowPlayingScreen),
    matching: h.semantics(label),
  );
  if (control.hitTestable().evaluate().isEmpty) {
    return 'no "$label" control in the player';
  }
  await h.measure(name, () => body(control));
  return null;
}

/// T4: lyrics view open and closed.
Future<String?> _lyricsToggle(_Harness h) => _inPlayer(h, 'lyrics_toggle', 'Lyrics tab', (c) async {
      await h.tap(c);
      await h.ms(1200);
      await h.tap(c);
      await h.ms(1000);
    });

/// T5: queue open and closed.
Future<String?> _queueToggle(_Harness h) => _inPlayer(h, 'queue_toggle', 'Queue tab', (c) async {
      await h.tap(c);
      await h.ms(1200);
      await h.tap(c);
      await h.ms(1000);
    });

/// T6: long-press a song to open its options sheet, then close it. Prefers the
/// Library "Recently played" rail (the fixture lands there), else a Home row.
Future<String?> _optionsSheet(_Harness h) async {
  await h.goLibrary();
  var row = find.byType(LibraryArtCard);
  if (row.hitTestable().evaluate().isEmpty) {
    await h.goHome();
    row = h.keyPrefix('compact_');
    if (row.evaluate().isNotEmpty) {
      await h.tester.ensureVisible(row.first);
      await h.ms(400);
    }
  }
  if (row.hitTestable().evaluate().isEmpty) {
    return 'no song row to long-press (nothing played yet and Home is empty)';
  }
  await h.measure('options_sheet', () async {
    final hit = row.hitTestable();
    if (hit.evaluate().isEmpty) return;
    await h.tester.longPress(hit.first, warnIfMissed: false);
    await h.ms(1100);
    await h.backIfOpen();
    await h.ms(900);
  });
  return null;
}

/// The first vertical scrollable that can be touched: the page's own list.
Finder get _pageScrollable => find
    .byWidgetPredicate((Widget w) => w is Scrollable && w.axis == Axis.vertical)
    .hitTestable();

Future<String?> _scroll(_Harness h, String name, {required bool library}) async {
  await (library ? h.goLibrary() : h.goHome());
  if (_pageScrollable.evaluate().isEmpty) return 'no scrollable page on screen';
  await h.measure(name, () async {
    for (var i = 0; i < 2; i++) {
      await h.tester.fling(_pageScrollable.first, const Offset(0, -520), 2400, warnIfMissed: false);
      await h.ms(1300);
    }
    for (var i = 0; i < 2; i++) {
      await h.tester.fling(_pageScrollable.first, const Offset(0, 520), 2400, warnIfMissed: false);
      await h.ms(1300);
    }
  });
  return null;
}

/// T7: fling Home down and up.
Future<String?> _scrollHome(_Harness h) => _scroll(h, 'scroll_home', library: false);

/// T7: fling Library down and up.
Future<String?> _scrollLibrary(_Harness h) => _scroll(h, 'scroll_library', library: true);

/// T8: five skip-next taps with the player open.
Future<String?> _skip5Open(_Harness h) => _inPlayer(h, 'skip5', 'Next track', (next) async {
      for (var i = 0; i < 5; i++) {
        await h.tap(next);
        await h.ms(900);
      }
      await h.ms(600);
    });

/// T9: five skips with the player closed, by swiping the mini player.
Future<String?> _skip5Closed(_Harness h) async {
  await h.goHome();
  if (h.music.currentTrack == null) return 'no track loaded';
  if (find.byType(MiniPlayer).hitTestable().evaluate().isEmpty) return 'no mini player on screen';
  await h.measure('skip5_closed', () async {
    for (var i = 0; i < 5; i++) {
      final mini = find.byType(MiniPlayer).hitTestable();
      if (mini.evaluate().isEmpty) return;
      await h.tester.flingFrom(h.tester.getCenter(mini.first), const Offset(-220, 0), 1200);
      await h.ms(900);
    }
    await h.ms(600);
  });
  return null;
}

// Artist and album pages. They need the network: the pages are real ones, found
// by name, so a run without a connection reports them as skipped.

/// Pages for the opening scenarios. Each phase opens its own, so an opening is
/// always a first one: nothing of the page is in memory.
const Map<String, List<String>> _detailArtists = <String, List<String>>{
  'paused': <String>['Coldplay', 'Daft Punk', 'Adele', 'Radiohead', 'Rihanna'],
  'playing': <String>['Arctic Monkeys', 'Tame Impala', 'Gorillaz', 'The Weeknd', 'Billie Eilish'],
};

typedef _Pages = ({List<Widget> artists, List<Widget> albums});
final Map<String, _Pages> _pages = <String, _Pages>{};

Future<_Pages> _detailPages(_Harness h) async {
  final known = _pages[h.phase];
  if (known != null) return known;
  final artists = <Widget>[];
  final albums = <Widget>[];
  for (final name in _detailArtists[h.phase]!) {
    try {
      final hit = (await InnerTubeService()
              .searchArtists(name, limit: 3)
              .timeout(const Duration(seconds: 12)))
          .first;
      artists.add(ThemedArtistDetailScreen(
        artistId: hit.id,
        artistName: name,
        artistImage: hit.albumArtUrl,
      ));
      final page = await InnerTubeService()
          .getArtistPageData(hit.id)
          .timeout(const Duration(seconds: 12));
      final album = page.shelves.expand((s) => s.items).firstWhere((i) => i.type == 'album');
      albums.add(ThemedAlbumDetailScreen(
        albumId: album.browseId,
        albumName: album.title,
        artistName: name,
        albumImage: album.imageUrl,
      ));
    } catch (e) {
      debugPrint('PERF no page for $name: $e');
    }
  }
  return _pages[h.phase] = (artists: artists, albums: albums);
}

/// Runs [body] and prints one line with EVERY frame it drew. The engine's trace
/// buffer holds a few dozen frames on some devices, far less than an opening.
///
/// `stall` is what a frame list cannot show: how long the UI isolate was busy in
/// one go (decoding a page, picking colours), from a timer that should come back
/// every 4 ms.
Future<void> _frames(_Harness h, String name, Future<void> Function() body) async {
  final build = <double>[], raster = <double>[];
  void onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      build.add(t.buildDuration.inMicroseconds / 1000);
      raster.add(t.rasterDuration.inMicroseconds / 1000);
    }
  }

  final clock = Stopwatch()..start();
  var last = 0;
  final gaps = <double>[];
  final when = <String>[];
  final timer = Timer.periodic(const Duration(milliseconds: 4), (_) {
    final now = clock.elapsedMicroseconds;
    gaps.add((now - last) / 1000);
    if (now - last > 60000) when.add('${last ~/ 1000}+${(now - last) ~/ 1000}');
    last = now;
  });
  WidgetsBinding.instance.addTimingsCallback(onTimings);
  try {
    await body();
    await h.ms(1100); // timings are reported in batches, up to a second late
  } finally {
    timer.cancel();
    WidgetsBinding.instance.removeTimingsCallback(onTimings);
  }
  String line(String what, List<double> v) {
    if (v.isEmpty) return '$what n=0';
    v.sort();
    double p(double q) => v[((v.length - 1) * q).round()];
    return '$what p50=${p(.5).toStringAsFixed(2)} p90=${p(.9).toStringAsFixed(2)} '
        'p99=${p(.99).toStringAsFixed(2)} max=${v.last.toStringAsFixed(1)} '
        'over8=${v.where((x) => x > 8.33).length} over16=${v.where((x) => x > 16.67).length}';
  }

  final long = gaps.where((g) => g > 24).toList();
  debugPrint('PERF_FRAMES ${name}_${h.phase} frames=${build.length} | ${line('build', build)} | '
      '${line('raster', raster)} | stall max=${gaps.fold<double>(0, (a, b) => a > b ? a : b).toStringAsFixed(1)} '
      'over24=${long.length} sum=${long.fold<double>(0, (a, b) => a + b).toStringAsFixed(0)}');
  if (when.isNotEmpty) debugPrint('PERF_STALLS ${name}_${h.phase} ${when.take(40).join(' ')}');
  h.binding.reportData!['${name}_${h.phase}'] = <String, dynamic>{'skipped': 'see PERF_FRAMES'};
}

void _push(Widget page) => mainNavigatorKey.currentState!
    .push(MaterialPageRoute<void>(builder: (_) => page));

/// Nothing happens: what the numbers of [_frames] look like at rest.
Future<String?> _idleHome(_Harness h) async {
  await h.goHome();
  await _frames(h, 'idle_home', () => h.ms(4000));
  return null;
}

/// Push, let the page fill itself, back: once per page, never warmed up.
Future<String?> _openCold(_Harness h, String name, List<Widget> pages) async {
  if (pages.isEmpty) return 'no page to open (offline?)';
  await h.goHome();
  await h.dismissUpdateSheet();
  await _frames(h, name, () async {
    for (final page in pages) {
      _push(page);
      await h.ms(2600);
      await h.backIfOpen();
      await h.ms(700);
    }
  });
  return null;
}

Future<String?> _openArtist(_Harness h) async =>
    _openCold(h, 'open_artist', (await _detailPages(h)).artists);

Future<String?> _openAlbum(_Harness h) async =>
    _openCold(h, 'open_album', (await _detailPages(h)).albums);

/// Opens [page] and waits for its content, then runs [body] on it.
Future<String?> _onPage(
  _Harness h,
  String name,
  List<Widget> pages,
  Finder ready,
  Future<void> Function() body,
) async {
  if (pages.isEmpty) return 'no page to open (offline?)';
  await h.goHome();
  _push(pages.first);
  final clock = Stopwatch()..start();
  while (ready.evaluate().isEmpty) {
    if (clock.elapsed > const Duration(seconds: 15)) return 'the page never filled';
    await h.ms(100);
  }
  await h.ms(1200);
  await body(); // warm
  await _frames(h, name, body);
  await h.closeAll();
  return null;
}

Future<void> _flingPage(_Harness h) async {
  for (final dy in const <double>[-520, -520, -520, 520, 520, 520]) {
    await h.tester.flingFrom(const Offset(200, 480), Offset(0, dy), 2400);
    await h.ms(900);
  }
}

Future<String?> _scrollArtist(_Harness h) async => _onPage(h, 'scroll_artist',
        (await _detailPages(h)).artists, find.byType(TopSongsPagerGrid), () => _flingPage(h));

Future<String?> _scrollAlbum(_Harness h) async => _onPage(h, 'scroll_album',
        (await _detailPages(h)).albums, find.byType(BitchordSwipeableTrackRow), () => _flingPage(h));

/// The album page under a finger: the sort menu, the search field, a swiped row.
Future<String?> _albumActions(_Harness h) async => _onPage(h, 'album_actions',
        (await _detailPages(h)).albums, find.byType(BitchordSwipeableTrackRow), () async {
      await h.tap(h.semantics('Sort'));
      await h.ms(700);
      await h.tap(find.text('Title'));
      await h.ms(700);
      await h.tap(h.semantics('Search in album'));
      await h.ms(600);
      await h.tap(h.semantics('Close search'));
      await h.ms(600);
      final row = find.byType(BitchordSwipeableTrackRow).hitTestable();
      if (row.evaluate().isNotEmpty) {
        await h.tester.timedDrag(
            row.first, const Offset(60, 0), const Duration(milliseconds: 250));
        await h.ms(600);
      }
      await h.tap(h.semantics('Sort'));
      await h.ms(700);
      await h.tap(find.text('Album order'));
      await h.ms(700);
    });
