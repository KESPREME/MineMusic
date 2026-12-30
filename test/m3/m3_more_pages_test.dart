import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/components/m3_slider.dart';
import 'package:music_streaming_app/m3/components/m3_switch.dart';
import 'package:music_streaming_app/m3/pages/more/m3_account_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_equalizer_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_story_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_song_code_dialog.dart';
import 'package:music_streaming_app/m3/pages/more/m3_transitions_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_update_page.dart';
import 'package:music_streaming_app/models/playlist.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/eq/eq_platform.dart';
import 'package:music_streaming_app/services/equalizer_service.dart';
import 'package:music_streaming_app/services/listening_stats.dart';
import 'package:music_streaming_app/services/replay/replay_summary.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:music_streaming_app/services/update/update_downloader.dart';
import 'package:music_streaming_app/services/update/update_models.dart';
import 'package:music_streaming_app/services/update/update_repository.dart';
import 'package:music_streaming_app/services/update/update_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'm3_screens_host.dart';

final _song = Track(
  id: 'a',
  trackName: 'Song a',
  artistName: 'Artist',
  albumName: 'Album',
  previewUrl: '',
);

class _Player extends ChangeNotifier implements MusicProvider {
  _Player(this.listeningStats);

  @override
  final ListeningStats listeningStats;

  @override
  bool get isPlayerExpanded => false;

  @override
  final playerNavigatorKey = GlobalKey<NavigatorState>();

  @override
  Track? get currentTrack => null;

  @override
  bool get isPlaying => false;

  final played = <String>[];
  final created = <String>[];

  @override
  Future<Playlist?> createPlaylistWith({
    required String name,
    List<Track>? tracks,
    String? imageUrl,
    String description = '',
  }) async {
    created.add(name);
    return Playlist(
        id: 'p', name: name, imageUrl: '', tracks: tracks ?? const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repo extends UpdateRepository {
  @override
  Future<FetchResult> fetchLatest({
    required UpdateChannel channel,
    required List<String> abis,
    String? etag,
  }) async =>
      Fetched(
        ReleaseInfo(
          version: '1.1.0',
          build: 142,
          tag: 'v1.1.0+142',
          publishedAt: DateTime.utc(2026, 10, 20),
          notes: const ReleaseNotes(
            title: 'A calmer app',
            sections: [
              ReleaseSection(title: 'New', items: ['Equalizer presets']),
            ],
          ),
          releaseUrl: 'https://github.com/o/r/releases/tag/x',
          asset: ReleaseAsset(
            name: 'a.apk',
            url: 'https://github.com/o/r/releases/download/x/a.apk',
            size: 1000,
            sha256: 'a' * 64,
          ),
        ),
        'e',
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('equalizer', () {
    Future<EqualizerService> pump(WidgetTester tester,
        {Size size = const Size(360, 2400),
        double textScale = 1,
        bool rtl = false}) async {
      final service = EqualizerService.test(platform: FakeEqPlatform());
      await tester.runAsync(service.initialize);
      await pumpScreen(tester, M3EqualizerPage(service: service),
          size: size, textScale: textScale, rtl: rtl);
      return service;
    }

    testWidgets('a preset switches it on and the bands move to it',
        (tester) async {
      final eq = await pump(tester);
      await tester.tap(find.byKey(const ValueKey('preset_bass_boost')));
      await settle(tester);
      expect(eq.isEnabled, isTrue);
      expect(eq.currentPresetId, 'bass_boost');
      final bands =
          tester.state<M3EqBandsState>(find.byType(M3EqBands)).springs;
      for (var i = 0; i < bands.length; i++) {
        expect(bands[i].value, closeTo(eq.profile.gains[i], 0.1));
      }
    });

    testWidgets('dragging a band changes only that band', (tester) async {
      final eq = await pump(tester);
      final sliders = find.descendant(
          of: find.byType(M3EqBands), matching: find.byType(M3Slider));
      await tester.drag(sliders.at(2), const Offset(0, -80));
      await settle(tester);
      expect(eq.profile.gains[2], greaterThan(0));
      expect(eq.profile.gains[0], 0);
      expect(eq.currentPresetId, 'custom');
    });

    testWidgets('the switch in the bar turns it off again', (tester) async {
      final eq = await pump(tester);
      await tester.tap(find.byType(M3Switch).first);
      await settle(tester);
      expect(eq.isEnabled, isTrue);
      await tester.tap(find.byType(M3Switch).first);
      await settle(tester);
      expect(eq.isEnabled, isFalse);
    });

    testWidgets('separate settings per output shows the outputs',
        (tester) async {
      final eq = await pump(tester);
      expect(find.text('Bluetooth'), findsNothing);
      await tester.ensureVisible(find.text('Separate settings per output'));
      await settle(tester);
      await tester.tap(find.text('Separate settings per output'));
      await settle(tester);
      expect(eq.perOutput, isTrue);
      expect(find.text('Bluetooth'), findsOneWidget);
    });

    testWidgets('fits a small phone with large text, mirrored',
        (tester) async {
      await pump(tester,
          size: const Size(360, 640), textScale: 1.3, rtl: true);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('transitions: the switch and the style are saved',
      (tester) async {
    final settings = TransitionSettings();
    await settings.load();
    await pumpScreen(tester, M3TransitionsPage(settings: settings),
        size: const Size(360, 2400));
    await tester.tap(find.text('Blend songs'));
    await settle(tester);
    expect(settings.enabled, isTrue);
    await tester.tap(find.text('AutoMix'));
    await settle(tester);
    expect(settings.style, TransitionStyle.automix);
    expect(find.text('Match tempo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('song code names the song and closes', (tester) async {
    final stats = ListeningStats();
    await pumpScreen(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => openM3SongCode(context, _song),
          child: const Text('go'),
        ),
      ),
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: _Player(stats)),
      ],
    );
    await tester.tap(find.text('go'));
    await settle(tester);
    expect(find.text('Song a'), findsOneWidget);
    expect(find.text('Artist'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await settle(tester);
    expect(find.byType(M3SongCodeDialog), findsNothing);
  });

  testWidgets('update: shows the waiting version, notes and settings',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('m3_upd');
    addTearDown(() => dir.deleteSync(recursive: true));
    final service = UpdateService(
      repository: _Repo(),
      downloader: UpdateDownloader(),
      updatesDir: () async => dir,
      appInfo: () async => const AppInfo(
          versionName: '1.0.4',
          versionCode: 100,
          packageName: 'x',
          sdkInt: 34,
          abis: ['arm64-v8a']),
      installer: (_) async => InstallResult.started,
      canInstall: () async => true,
    );
    await tester.runAsync(service.initialize);
    await tester.runAsync(service.check);
    addTearDown(service.dispose);
    await pumpScreen(tester,
        M3UpdatePage(service: service, now: () => DateTime.utc(2026, 10, 21)),
        size: const Size(360, 2400));
    expect(find.text("What's new"), findsOneWidget);
    expect(find.text('Equalizer presets'), findsOneWidget);
    expect(find.text('Skip this version'), findsOneWidget);
    expect(service.autoCheck, isTrue);
    await tester.tap(find.text('Check automatically'));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(service.autoCheck, isFalse);
  });

  group('replay', () {
    Future<_Player> pump(WidgetTester tester,
        {bool plays = true, Size size = const Size(360, 3000)}) async {
      var now = DateTime(2026, 9, 28, 20);
      final stats = ListeningStats(clock: () => now);
      await tester.runAsync(stats.load);
      if (plays) {
        stats.onTrackChanged(_song);
        stats.onPlayingChanged(true);
        now = now.add(const Duration(minutes: 30));
        stats.onPlayingChanged(false);
      }
      final player = _Player(stats);
      await pumpScreen(tester, M3ReplayPage(now: now), size: size, providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: player),
      ]);
      return player;
    }

    testWidgets('shows what was played and saves it as a playlist',
        (tester) async {
      final player = await pump(tester);
      expect(find.text('Play your Replay'), findsOneWidget);
      expect(find.text('Top songs'), findsOneWidget);
      await tester.tap(find.text('Save top songs as a playlist'));
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(player.created.single, 'Replay 2026');
    });

    testWidgets('nothing played says so', (tester) async {
      await pump(tester, plays: false);
      expect(find.text('Nothing played this year yet'), findsOneWidget);
      expect(find.text('Play your Replay'), findsNothing);
    });

    testWidgets('fits a small phone', (tester) async {
      await pump(tester, size: const Size(360, 640));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the story moves on by itself and by a tap', (tester) async {
      final player = await pump(tester);
      final summary = ReplaySummary.of(
          player.listeningStats, ReplayPeriod.year,
          now: DateTime(2026, 9, 28, 21));
      await pumpScreen(tester,
          M3ReplayStoryPage(summary: summary), size: const Size(360, 640));
      final state = tester.state(find.byType(M3ReplayStoryPage));
      expect(state.mounted, isTrue);
      await tester.tapAt(const Offset(300, 300));
      await settle(tester);
      await tester.pump(const Duration(seconds: 7));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('account', () {
    Future<AuthService> signedIn(
        WidgetTester tester, List<Map<String, Object>> accounts) async {
      late AuthService auth;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues(accounts.isEmpty
            ? {}
            : {'youtube_account_sessions_v2': jsonEncode(accounts)});
        auth = AuthService();
        auth.debugResetRestoreFlag();
        await auth.init();
      });
      await pumpScreen(tester, const M3AccountPage(), providers: [
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<MusicProvider>.value(
            value: _Player(ListeningStats())),
      ]);
      return auth;
    }

    testWidgets('signed out offers a way in', (tester) async {
      await signedIn(tester, []);
      expect(find.text('Not signed in'), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
    });

    Map<String, Object> account(String id, String name) => {
          'id': id,
          'name': name,
          'email': '$id@example.com',
          'cookies': [
            {'name': 'SSID', 'value': 'ssid_$id'},
            {'name': 'SAPISID', 'value': 'sapisid_$id'},
          ],
          'profiles': <Object>[],
        };

    testWidgets('removing an account asks first', (tester) async {
      final auth = await signedIn(
          tester, [account('one', 'Ada'), account('two', 'Bo')]);
      expect(auth.accounts, hasLength(2));
      await tester.tap(find.bySemanticsLabel('Remove account').first);
      await settle(tester);
      expect(find.text('Remove this account?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(auth.accounts, hasLength(2));
    });
  });
}
