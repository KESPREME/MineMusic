import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/backup/backup_service.dart';
import 'package:music_streaming_app/services/move/app_move.dart';
import 'package:music_streaming_app/services/update/update_downloader.dart';
import 'package:music_streaming_app/services/update/update_models.dart';
import 'package:music_streaming_app/services/update/update_repository.dart';
import 'package:music_streaming_app/services/update/update_service.dart';
import 'package:music_streaming_app/widgets/update/move_sheet.dart';
import 'package:music_streaming_app/widgets/update/update_coordinator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_playback.dart';

class _ScriptedMove extends AppMove {
  _ScriptedMove({
    required Directory root,
    super.canInstall,
    super.openInstallSettings,
    super.installApk,
  }) : _root = root,
       super(support: () async => root);

  final Directory _root;
  bool isTrusted = false;
  bool isMoved = false;
  String? moveStatus;
  int estimateBytes = 16 * 1024 * 1024;
  int? freeSpaceBytes = 2 * 1024 * 1024 * 1024;
  Successor? nextSuccessor;
  int prepareCalls = 0;
  int receiveCalls = 0;
  bool? lastMergeOnly;
  bool failReceiveOnce = false;
  bool refuseSignInOnce = false;
  bool peerOpenedNext = false;
  final List<String> actions = [];
  int downloadCalls = 0;
  File? fakeApk;

  @override
  Future<bool> get trusted async => isTrusted;

  @override
  Future<bool> get moved async => isMoved;

  @override
  Future<bool> consumePeerOpened() async {
    final v = peerOpenedNext;
    peerOpenedNext = false;
    return v;
  }

  @override
  Future<String?> status() async => moveStatus;

  @override
  Future<int> estimate() async => estimateBytes;

  @override
  Future<int?> freeBytes() async => freeSpaceBytes;

  @override
  Future<Successor> successor() async =>
      nextSuccessor ??
      const Successor(
        ReleaseInfo(
          version: '1.5.0',
          build: 150,
          tag: 'v1.5.0+150',
          channel: UpdateChannel.stable,
          notes: ReleaseNotes(),
          asset: ReleaseAsset(
            name: 'MineMusic-1.5.0.apk',
            url: 'https://example.org/MineMusic-1.5.0.apk',
            abi: 'arm64-v8a',
            size: 46 * 1000 * 1000,
            sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
          ),
        ),
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      );

  @override
  Future<File> download(Successor next, MoveProgress report) async {
    downloadCalls++;
    if (fakeApk != null) return fakeApk!;
    return super.download(next, report);
  }

  @override
  Future<void> prepare(MoveProgress report) async {
    prepareCalls++;
    report('Preparing your library', null);
  }

  @override
  Future<void> receive(
    MoveProgress report, {
    RestoreHooks? hooks,
    bool mergeOnly = false,
  }) async {
    receiveCalls++;
    lastMergeOnly = mergeOnly;
    if (refuseSignInOnce) {
      refuseSignInOnce = false;
      throw const MovedSignInRefused();
    }
    if (failReceiveOnce) {
      failReceiveOnce = false;
      throw const FormatException('boom');
    }
    report('Restoring your library', null);
  }

  @override
  Future<void> action(String method) async {
    actions.add(method);
  }

  @override
  Future<void> later() async {
    actions.add('later');
    File('${_root.path}/later').createSync(recursive: true);
  }
}

class _FakeDownloadingMusic extends Fake implements MusicProvider {
  _FakeDownloadingMusic(this.downloading);
  final List<Track> downloading;
  @override
  List<Track> get currentlyDownloadingTracks => downloading;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

Map<String, dynamic> _releaseJson({
  required String version,
  required int build,
}) {
  final tag = 'v$version+$build';
  final app = {
    'schema': 1,
    'app': 'mine-music',
    'version': version,
    'build': build,
    'tag': tag,
    'channel': 'stable',
    'package': AppPlatform.standard,
    'certificate': 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
    'assets': [
      {
        'name': 'MineMusic-$version.apk',
        'abi': 'arm64-v8a',
        'url': 'https://example.org/$tag/MineMusic-$version.apk',
        'size': 46000000,
        'sha256': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      },
    ],
  };
  return {
    'schema': 1,
    'app': 'mine-music',
    'version': version,
    'build': build,
    'tag': tag,
    'channel': 'stable',
    'package': AppPlatform.bridge,
    'certificate': 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
    'assets': [
      {
        'name': 'MineMusic-old-app-update-$version-arm64-v8a.apk',
        'abi': 'arm64-v8a',
        'url': 'https://example.org/$tag/MineMusic-old-app-update-$version-arm64-v8a.apk',
        'size': 47000000,
        'sha256': 'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd',
      },
    ],
    'successor': app,
  };
}

MockClient _feedClient(Map<String, dynamic> manifest) {
  final tag = manifest['tag'] as String;
  final rest = {
    'tag_name': tag,
    'name': 'Mine Music ${manifest['version']}',
    'draft': false,
    'prerelease': false,
    'assets': [
      {
        'name': 'update.json',
        'state': 'uploaded',
        'size': 1000,
        'browser_download_url': 'https://example.org/$tag/update.json',
      },
    ],
  };
  return MockClient((req) async {
    if (req.url.path.endsWith('/releases/latest')) {
      return http.Response(jsonEncode(rest), 200);
    }
    if (req.url.path.endsWith('/update.json')) {
      return http.Response(jsonEncode(manifest), 200);
    }
    return http.Response('not found', 404);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() {
    resetMoveSessionForTest();
    tmp = Directory.systemTemp.createTempSync('move_smooth_');
    SharedPreferences.setMockInitialValues({});
    mockPlaybackChannels();
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  Future<void> settleCoordinator(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('1) bridge 1.5.0 start dismisses What\'s new and shows only the move sheet with plain copy',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      UpdatePrefs.lastRunVersion: '1.4.0+110',
    });
    final service = UpdateService(
      updatesDir: () async => tmp,
      repository: UpdateRepository(
        client: _feedClient(_releaseJson(version: '1.5.0', build: 150)),
        packageName: AppPlatform.bridge,
      ),
      appInfo: () async => const AppInfo(
        packageName: AppPlatform.bridge,
        versionName: '1.5.0',
        versionCode: 150,
        abis: ['arm64-v8a'],
        sdkInt: 34,
      ),
    );
    final move = _ScriptedMove(root: tmp);

    await tester.runAsync(service.initialize);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      navigatorKey: rootNavigatorKey,
      builder: (context, child) => UpdateCoordinator(
        service: service,
        move: move,
        settleDelay: const Duration(milliseconds: 50),
        retryDelay: const Duration(milliseconds: 50),
        child: child!,
      ),
      home: const Scaffold(body: Text('Home')),
    ));
    await settleCoordinator(tester);

    expect(service.whatsNew, isNull, reason: 'What\'s new marked seen on bridge start');
    expect(find.text('Mine Music is moving'), findsOneWidget);
    expect(find.textContaining('One more quick install'), findsOneWidget);
    expect(
      find.textContaining('This copy signs out once the new one works. You choose when to remove it.'),
      findsOneWidget,
    );
    // Point 8: plain download size, no technical "Allow at least" text.
    expect(find.textContaining('Mine Music 1.5.0 · 46.0 MB'), findsOneWidget);
    expect(find.textContaining('Allow at least'), findsNothing);
    // Dismissing does NOT open a second sheet.
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Mine Music was updated'), findsNothing);
    service.dispose();
  });

  testWidgets('2) unknown-apps permission shows neutral hint, stays calm if refused, auto-continues once allowed',
      (tester) async {
    var allowed = false;
    var openedSettings = 0;
    final installedPaths = <String>[];
    final apkFile = File('${tmp.path}/MineMusic-1.5.0.apk')..writeAsBytesSync([1, 2, 3]);
    final move = _ScriptedMove(
      root: tmp,
      canInstall: () async => allowed,
      openInstallSettings: () async => openedSettings++,
      installApk: (path) async {
        installedPaths.add(path);
        return InstallResult.started;
      },
    )..fakeApk = apkFile;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'bridge',
          move: move,
          finish: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install the new app'));
    await tester.pumpAndSettle();
    expect(openedSettings, 1);
    expect(find.text('Retry'), findsNothing, reason: 'no red error or Retry');
    expect(find.text('Install the new app'), findsOneWidget);
    expect(find.textContaining('Allow installs from Mine Music'), findsOneWidget);

    // Return from Settings with permission still off -> still no red error, no download.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(move.downloadCalls, 0);
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Install the new app'), findsOneWidget);

    // Now allow permission and resume -> continues automatically!
    allowed = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(move.downloadCalls, 1);
    expect(move.prepareCalls, 1);
    expect(installedPaths, [apkFile.path]);
  });

  testWidgets('3) after Android installs the new app, returning to original opens it automatically once',
      (tester) async {
    final apkFile = File('${tmp.path}/MineMusic-1.5.0.apk')..writeAsBytesSync([1, 2, 3]);
    final move = _ScriptedMove(
      root: tmp,
      canInstall: () async => true,
      installApk: (_) async => InstallResult.started,
    )..fakeApk = apkFile;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'bridge',
          move: move,
          finish: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install the new app'));
    await tester.pumpAndSettle();
    expect(move.prepareCalls, 1);

    // User installed the new app and returns to original.
    move.isTrusted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(move.actions.where((a) => a == 'open'), hasLength(1));
    expect(find.text('Open Mine Music'), findsOneWidget,
        reason: 'button stays as fallback');

    // A second resume does not yank the user away again.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(move.actions.where((a) => a == 'open'), hasLength(1));
  });

  testWidgets('4) new app starts copying automatically when ready (cold and warm) with guards',
      (tester) async {
    // 4a. Cold start with status == 'ready' auto-starts copying once.
    final coldMove = _ScriptedMove(root: tmp)..moveStatus = 'ready';
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'offer',
          warm: false,
          move: coldMove,
          finish: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(coldMove.receiveCalls, 1);
    expect(coldMove.lastMergeOnly, isFalse);
    expect(find.text('Your music is here'), findsOneWidget);

    // 4b. Warm sheet with downloads running does NOT auto-start.
    resetMoveSessionForTest();
    final busyMove = _ScriptedMove(root: tmp)..moveStatus = 'ready';
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: ChangeNotifierProvider<MusicProvider>.value(
        value: _FakeDownloadingMusic([
          Track(
            id: 'song_1',
            trackName: 'Song 1',
            artistName: 'Artist',
            albumName: '',
            previewUrl: '',
          ),
        ]),
        child: Scaffold(
          body: buildMovePanelForTest(
            mode: 'offer',
            warm: true,
            move: busyMove,
            finish: () {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(busyMove.receiveCalls, 0);
    expect(find.textContaining('Wait for your downloads'), findsOneWidget);

    // 4c. Warm sheet with no downloads auto-starts with mergeOnly == true.
    resetMoveSessionForTest();
    final warmMove = _ScriptedMove(root: tmp)..moveStatus = 'ready';
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'offer',
          warm: true,
          move: warmMove,
          finish: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(warmMove.receiveCalls, 1);
    expect(warmMove.lastMergeOnly, isTrue);

    // 4d. Error shows Retry and does not auto-loop.
    resetMoveSessionForTest();
    final errMove = _ScriptedMove(root: tmp)
      ..moveStatus = 'ready'
      ..failReceiveOnce = true;
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'offer',
          warm: false,
          move: errMove,
          finish: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(errMove.receiveCalls, 1);
    expect(find.text('Retry'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(errMove.receiveCalls, 1, reason: 'must not auto-loop after error');

    // 4e. status == null stays on "Start in the original app".
    resetMoveSessionForTest();
    final setupMove = _ScriptedMove(root: tmp)..moveStatus = null;
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'offer',
          warm: false,
          move: setupMove,
          finish: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(setupMove.receiveCalls, 0);
    expect(find.text('Start in the original app'), findsOneWidget);
  });

  testWidgets('5) after Remove original app, cancelled stays and confirmed removal finishes automatically',
      (tester) async {
    var finished = false;
    final move = _ScriptedMove(root: tmp)
      ..isTrusted = true
      ..moveStatus = 'ready';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'offer',
          move: move,
          finish: () => finished = true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Your music is here'), findsOneWidget);

    await tester.tap(find.text('Remove original app'));
    await tester.pumpAndSettle();
    expect(move.actions, contains('uninstall'));

    // Cancelled Android dialog -> original still trusted -> stays on done screen.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(finished, isFalse);
    expect(find.text('Your music is here'), findsOneWidget);

    // Approved Android dialog -> original gone -> finishes automatically.
    move.isTrusted = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(finished, isTrue);
  });

  test('6) verified move APK in cache/updates/move survives UpdateService sweep and is reused with zero HTTP fetches',
      () async {
    final updatesRoot = Directory('${tmp.path}/updates')..createSync(recursive: true);
    final moveDir = Directory('${updatesRoot.path}/move');
    final bytes = List<int>.generate(4096, (i) => i % 251);
    final digest = sha256.convert(bytes).toString();

    var httpHits = 0;
    final httpClient = MockClient((req) async {
      httpHits++;
      return http.Response.bytes(bytes, 200, headers: {
        'content-length': '${bytes.length}',
      });
    });

    const channel = MethodChannel('mine_music/move');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'verify') return true;
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    final move = AppMove(
      support: () async => tmp,
      free: (_) async => 1 << 30,
      updatesDir: () async => moveDir,
      downloader: () => UpdateDownloader(client: httpClient),
    );
    final successor = Successor(
      ReleaseInfo(
        version: '1.5.0',
        build: 150,
        tag: 'v1.5.0+150',
        channel: UpdateChannel.stable,
        notes: const ReleaseNotes(),
        asset: ReleaseAsset(
          name: 'MineMusic-1.5.0.apk',
          url: 'https://example.org/v1.5.0%2B150/MineMusic-1.5.0.apk',
          abi: 'arm64-v8a',
          size: bytes.length,
          sha256: digest,
        ),
      ),
      'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
    );

    // First download hits HTTP once and saves into cache/updates/move/.
    final first = await move.download(successor, (_, __) {});
    expect(httpHits, 1);
    expect(first.existsSync(), isTrue);

    // Simulate app kill + restart: UpdateService.initialize() sweeps cache/updates/.
    final service = UpdateService(
      updatesDir: () async => updatesRoot,
      appInfo: () async => const AppInfo(
        packageName: AppPlatform.bridge,
        versionName: '1.5.0',
        versionCode: 150,
        abis: ['arm64-v8a'],
        sdkInt: 34,
      ),
    );
    await service.initialize();
    service.dispose();
    expect(first.existsSync(), isTrue,
        reason: 'UpdateService sweep must not delete cache/updates/move/');

    // Next tap after cancelled install or app kill reuses verified file with 0 HTTP calls!
    final second = await move.download(successor, (_, __) {});
    expect(httpHits, 1, reason: 'must reuse verified APK without re-downloading');
    expect(second.resolveSymbolicLinksSync(), first.resolveSymbolicLinksSync());
  });

  testWidgets('7) bridge stays quiet after Not now on 1.5.0, then offers move once when 1.6.0 arrives',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'move_offered': true,
      UpdatePrefs.lastRunVersion: '1.5.0+150',
    });

    // 7a. Still on 1.5.0 with 1.5.0 latest -> quiet.
    final sameService = UpdateService(
      updatesDir: () async => tmp,
      repository: UpdateRepository(
        client: _feedClient(_releaseJson(version: '1.5.0', build: 150)),
        packageName: AppPlatform.bridge,
      ),
      appInfo: () async => const AppInfo(
        packageName: AppPlatform.bridge,
        versionName: '1.5.0',
        versionCode: 150,
        abis: ['arm64-v8a'],
        sdkInt: 34,
      ),
    );
    final move = _ScriptedMove(root: tmp);
    await tester.runAsync(() => sameService.check(force: true));
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      navigatorKey: rootNavigatorKey,
      builder: (context, child) => UpdateCoordinator(
        service: sameService,
        move: move,
        settleDelay: const Duration(milliseconds: 50),
        retryDelay: const Duration(milliseconds: 50),
        child: child!,
      ),
      home: const Scaffold(body: Text('Home')),
    ));
    await settleCoordinator(tester);
    expect(find.text('Mine Music is moving'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    sameService.dispose();

    // 7b. 1.6.0+151 arrives -> offers the move sheet (not plain update prompt), ONCE.
    final nextService = UpdateService(
      updatesDir: () async => tmp,
      repository: UpdateRepository(
        client: _feedClient(_releaseJson(version: '1.6.0', build: 151)),
        packageName: AppPlatform.bridge,
      ),
      appInfo: () async => const AppInfo(
        packageName: AppPlatform.bridge,
        versionName: '1.5.0',
        versionCode: 150,
        abis: ['arm64-v8a'],
        sdkInt: 34,
      ),
    );
    await tester.runAsync(() => nextService.check(force: true));
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      navigatorKey: rootNavigatorKey,
      builder: (context, child) => UpdateCoordinator(
        service: nextService,
        move: move,
        settleDelay: const Duration(milliseconds: 50),
        retryDelay: const Duration(milliseconds: 50),
        child: child!,
      ),
      home: const Scaffold(body: Text('Home')),
    ));
    await settleCoordinator(tester);
    expect(find.text('Mine Music is moving'), findsOneWidget);
    expect(find.text('Update available'), findsNothing);
    expect(nextService.shouldPrompt, isFalse, reason: 'marked prompted for 1.6.0+151');
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    nextService.dispose();
  });

  testWidgets('8) space warning appears only when storage is short', (tester) async {
    final move = _ScriptedMove(root: tmp)..freeSpaceBytes = 10 * 1024 * 1024;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'bridge',
          move: move,
          finish: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Free up about'), findsOneWidget);
  });

  testWidgets(
      '9) cold refusal + Not now holds across app start and normal resume; original Open Mine Music reopens with button and no auto-start',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    var coldFinished = false;
    final move = _ScriptedMove(root: tmp)
      ..isTrusted = true
      ..moveStatus = 'ready'
      ..refuseSignInOnce = true;

    // 1. Cold start fails with MovedSignInRefused.
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'offer',
          warm: false,
          move: move,
          finish: () => coldFinished = true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(move.receiveCalls, 1);
    expect(find.text('Retry'), findsOneWidget);

    // 2. User taps Not now.
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(coldFinished, isTrue);
    expect(move.actions, contains('later'));

    // 3. Main app starts with UpdateCoordinator on the new app package ID.
    final service = UpdateService(
      updatesDir: () async => tmp,
      repository: UpdateRepository(
        client: _feedClient(_releaseJson(version: '1.5.0', build: 150)),
        packageName: AppPlatform.standard,
      ),
      appInfo: () async => const AppInfo(
        packageName: AppPlatform.standard,
        versionName: '1.5.0',
        versionCode: 150,
        abis: ['arm64-v8a'],
        sdkInt: 34,
      ),
    );
    await tester.runAsync(service.initialize);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      navigatorKey: rootNavigatorKey,
      builder: (context, child) => UpdateCoordinator(
        service: service,
        move: move,
        settleDelay: const Duration(milliseconds: 50),
        retryDelay: const Duration(milliseconds: 50),
        child: child!,
      ),
      home: const Scaffold(body: Text('Home')),
    ));
    await settleCoordinator(tester);

    // Must NOT reopen sheet or call receive() a second time!
    expect(find.text('Bring your music over'), findsNothing);
    expect(find.text('Your music is here'), findsNothing);
    expect(move.receiveCalls, 1, reason: 'no second receive after cold refusal + Not now');

    // 4. Normal app resume must ALSO stay quiet.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settleCoordinator(tester);
    expect(find.text('Bring your music over'), findsNothing);
    expect(move.receiveCalls, 1, reason: 'no reopen on normal resume');

    // 5. User goes to original app and taps Open Mine Music -> warm sheet
    //    reopens WITH the button and WITHOUT auto-start.
    move.peerOpenedNext = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settleCoordinator(tester);
    expect(find.text('Bring your music over'), findsOneWidget);
    expect(find.text('Bring everything over'), findsOneWidget);
    expect(move.receiveCalls, 1, reason: 'auto-start already used once in this process');

    // Tapping the button explicitly performs add-only receive and finishes.
    await tester.tap(find.text('Bring everything over'));
    await tester.pumpAndSettle();
    expect(move.receiveCalls, 2);
    expect(move.lastMergeOnly, isTrue);
    expect(find.text('Your music is here'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
  });

  testWidgets('10) bridge installed state also includes sign-out sentence', (tester) async {
    final move = _ScriptedMove(root: tmp)..isTrusted = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: buildMovePanelForTest(
          mode: 'bridge',
          move: move,
          finish: () {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Continue the move'), findsOneWidget);
    expect(
      find.textContaining('This copy signs out once the new one works. You choose when to remove it.'),
      findsOneWidget,
    );
  });
}
