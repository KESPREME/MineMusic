import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/backup/backup_service.dart';
import 'package:music_streaming_app/services/move/app_move.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup/backup_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('mine_music/move');
  const session = '00000000-0000-0000-0000-000000000001';
  const secret = 'test-cookie-never-export';
  final blob = jsonEncode([
    {
      'id': 'one',
      'cookies': [
        {'name': 'SAPISID', 'value': secret}
      ],
      'profiles': [
        {'id': 'page', 'name': 'Name'}
      ],
      'activeProfileId': 'page'
    }
  ]);
  late Directory root, old, app;
  late AppMove move;
  late bool bridge, ready, signedIn, verified;
  late int free;
  String? stop, corrupt;
  final copies = <String>[];
  final logs = <String>[];
  final original = debugPrint;
  Directory getSide() => bridge ? old : app;
  String file(Directory side, String name) => '${side.path}/move/$name';
  void progress(String label, double? value) => logs.add(label);

  void interrupt(String step) {
    if (stop == step) {
      stop = null;
      throw PlatformException(code: 'paused');
    }
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync();
    old = Directory('${root.path}/old')..createSync();
    app = Directory('${root.path}/app')..createSync();
    bridge = true;
    signedIn = true;
    ready = verified = false;
    stop = corrupt = null;
    copies.clear();
    logs.clear();
    debugPrint = (String? m, {int? wrapWidth}) => logs.add(m ?? '');
    free = 1 << 30;
    final music = Directory('${old.path}/offline_music')..createSync();
    final cover = File('${old.path}/covers/cover_1.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    for (final name in ['a.mp3', 'b.mp3', 'b.jpg']) {
      File('${music.path}/$name').writeAsStringSync('track $name');
    }
    SharedPreferences.setMockInitialValues({
      'likedSongs': songs(['one']),
      'userPlaylists': jsonEncode([
        playlist('list', ['one'], image: cover.path)
      ]),
      'autoplayEnabled': false,
      'downloadedTracks': jsonEncode([
        for (final id in ['a', 'b'])
          {'id': id, 'filePath': '${music.path}/$id.mp3', 'track': song(id)},
        // Its file is gone: it must not block the rest.
        {'id': 'c', 'filePath': '${music.path}/c.mp3', 'track': song('c')}
      ]),
    });
    FlutterSecureStorage.setMockInitialValues({'accounts': blob});
    AuthService().debugResetRestoreFlag();
    await AuthService().init();
    expect(AuthService().isLoggedIn, isTrue);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments;
      final name = args?['name'];
      final step = call.method == 'copy' ? 'copy $name' : call.method;
      interrupt(step);
      switch (call.method) {
        case 'begin':
          return session;
        case 'folder':
          return (Directory(file(getSide(), ''))..createSync(recursive: true))
              .path;
        case 'register':
          await File(args['file']).copy(file(old, name));
          return null;
        case 'seal':
          expect(args['signedIn'], true);
          ready = true;
          return null;
        case 'status':
          return ready
              ? 'ready'
              : signedIn
                  ? null
                  : session;
        case 'copy':
          expect(ready, true);
          copies.add(name);
          final copied =
              await File(file(old, name)).copy(file(app, 'incoming'));
          if (corrupt == name) await copied.writeAsString('bad');
          return null;
        case 'accounts':
          expect(ready, true);
          return {
            'accounts': blob,
            'active_google_account_id_v2': 'one',
            'active_youtube_profile_id_v2': 'page'
          };
        case 'confirm':
          expect(verified, true);
          expect(args['session'], session);
          ready = signedIn = false;
          Directory(file(old, '')).deleteSync(recursive: true);
          interrupt('after confirm');
          return session;
        default:
          fail(call.method);
      }
    });
    move = AppMove(
        free: (_) async => free,
        support: () async => getSide(),
        backup: BackupService(
            appInfo: () async => AppInfo.unknown,
            folder: () async => Directory('${getSide().path}/journal'),
            coversFolder: () async => Directory('${getSide().path}/covers')),
        validate: (headers) async {
          expect(headers['Cookie'], contains(secret));
          interrupt('validate');
          verified = true;
        });
    await move.prepare(progress);
    for (final name in ['index', 'library']) {
      expect(File(file(old, name)).readAsStringSync(), isNot(contains(secret)));
    }
    bridge = false;
    AuthService().debugResetRestoreFlag();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    debugPrint = original;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    AuthService().debugResetRestoreFlag();
    root.deleteSync(recursive: true);
    expect(logs.join(), isNot(contains(secret)));
  });

  Future<void> check() async {
    expect(signedIn, false);
    expect(ready, false);
    expect(File(file(app, 'done')).readAsStringSync(), session);
    final prefs = await SharedPreferences.getInstance();
    final rows = jsonDecode(prefs.getString('downloadedTracks')!) as List;
    expect(rows, hasLength(2));
    expect(File(rows.first['filePath']).readAsStringSync(), 'track a.mp3');
    expect(File(rows.last['artPath']).readAsStringSync(), 'track b.jpg');
    expect(rows.first['filePath'], startsWith(app.path));
    expect(File('${old.path}/offline_music/a.mp3').existsSync(), true);
    final list = jsonDecode(prefs.getString('userPlaylists')!).first;
    expect(File(list['imageUrl']).readAsBytesSync(), [1, 2, 3]);
    await AuthService().init();
    expect(AuthService().isLoggedIn, true);
    expect(AuthService().activeProfileId, 'page');
    expect(utf8.decode((await move.backup.export()).built.bytes),
        isNot(contains(secret)));
    await expectLater(move.receive(progress), throwsFormatException);
  }

  for (final step in [
    'status',
    'copy index',
    'copy library',
    'copy 0',
    'copy 1',
    'copy 2',
    'accounts',
    'validate',
    'confirm',
    'after confirm'
  ]) {
    test('resume after interruption at $step', () async {
      stop = step;
      await expectLater(move.receive(progress), throwsA(anything));
      expect(stop, isNull);
      expect(signedIn, step != 'after confirm');
      await move.receive(progress);
      await check();
      expect(copies.where((name) => name == '0'), hasLength(1));
      expect((await SharedPreferences.getInstance()).getBool('autoplayEnabled'),
          false);
    });
  }

  test('low space and wrong bytes leave source available for retry', () async {
    free = 1;
    await expectLater(move.receive(progress), throwsA(isA<LowSpace>()));
    expect(signedIn, true);
    free = 1 << 30;
    corrupt = '1';
    await expectLater(move.receive(progress), throwsFormatException);
    expect(signedIn, true);
    corrupt = null;
    await move.receive(progress);
    await check();
  });

  test('an absent session needs no network and leaves local sign-in alone',
      () async {
    FlutterSecureStorage.setMockInitialValues({'accounts': blob});
    await AuthService().acceptMove({}, (headers) async => fail('network'));
    await AuthService().init();
    expect(AuthService().activeAccountId, 'one');
  });

  test('the connection failed without logging the credential or saving it',
      () async {
    await expectLater(
        AuthService().acceptMove({'accounts': blob}, (headers) async {
          throw StateError(headers['Cookie']!);
        }),
        throwsA(isA<StateError>()
            .having((e) => e.toString(), 'message', isNot(contains(secret)))));
    expect(await const FlutterSecureStorage().read(key: 'accounts'), isNull);
    expect(signedIn, true);
  });

  test('a refused sign-in is told apart from a lost connection', () async {
    await expectLater(
        AuthService().acceptMove({'accounts': blob},
            (_) async => throw Exception('account_menu failed: 401')),
        throwsA(isA<MovedSignInRefused>()));
    await expectLater(
        AuthService().acceptMove({'accounts': blob},
            (_) async => throw const SocketException('offline')),
        throwsStateError);
    expect(await const FlutterSecureStorage().read(key: 'accounts'), isNull);
  });

  test('a picture too large to copy does not hold the move back', () async {
    final kept = await SharedPreferences.getInstance();
    await kept.clear();
    SharedPreferences.setMockInitialValues({
      'userPlaylists': jsonEncode([
        playlist('list', ['one'], image: '${old.path}/covers/cover_1.png')
      ]),
      'downloadedTracks': '[]',
    });
    File('${old.path}/covers/cover_1.png')
        .writeAsBytesSync(Uint8List(4 * 1024 * 1024));
    bridge = true;
    Directory(file(old, '')).deleteSync(recursive: true);
    FlutterSecureStorage.setMockInitialValues({'accounts': blob});
    AuthService().debugResetRestoreFlag();
    await AuthService().init();
    await move.prepare(progress);
    bridge = false;
    AuthService().debugResetRestoreFlag();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await move.receive(progress);
    expect(move.coversLeft, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('userPlaylists')!), hasLength(1));
  });

  test('not now is remembered until the original starts a move', () async {
    expect(await move.shouldOffer, isTrue);
    await move.later();
    expect(await move.shouldOffer, isTrue, reason: 'a move is waiting');
    ready = false;
    expect(await move.shouldOffer, isFalse);
  });

  test('an existing encrypted account survives a move', () async {
    FlutterSecureStorage.setMockInitialValues(
        {'accounts': blob.replaceAll('one', 'two')});
    await move.receive(progress);
    await AuthService().init();
    expect(AuthService().accounts.map((a) => a.accountId),
        unorderedEquals(['one', 'two']));
  });

  test('merge preserves existing settings and liked songs', () async {
    SharedPreferences.setMockInitialValues({
      'likedSongs': songs(['two']),
      'autoplayEnabled': true
    });
    await move.receive(progress);
    final p = await SharedPreferences.getInstance();
    expect(ids(p.getString('likedSongs')), unorderedEquals(['one', 'two']));
    expect(p.getBool('autoplayEnabled'), true);
    await check();
  });
}
