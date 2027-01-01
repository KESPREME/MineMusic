import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/backup/backup_file.dart';
import 'package:music_streaming_app/services/backup/backup_service.dart'
    show BackupService;
import 'package:music_streaming_app/services/backup/backup_merge.dart';
import 'package:music_streaming_app/services/backup/restore_journal.dart';
import 'package:music_streaming_app/services/backup/restore_signal.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Phone phone;
  late FakeHooks hooks;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('backup_test');
    phone = Phone(temp);
    hooks = FakeHooks();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => temp.deleteSync(recursive: true));

  Map<String, Object> library() => {
        'userPlaylists': jsonEncode([
          playlist('pl_1', ['a', 'b'], pinned: true),
        ]),
        'likedSongs': songs(['a', 'c']),
        'recentlyPlayed': songs(['c']),
        'playlist_last_played_v1': '{"pl_1":5}',
        'home_view_quickPicks': 'list',
        'm3_quick_picks_cards': true,
        'listening_log_v1': log([(100, 60000, 'a')]),
        'app_theme_mode': 1,
        'wifiBitrate': 320,
        'synced_lyrics': false,
        'accent_preset': 'custom',
        'lyrics_providers_order': <String>['lrclib', 'kugou'],
        'eq_state_v2': '{"perOutput":false}',
      };

  Future<BackupData> exported([Phone? from]) async {
    final file = await (from ?? phone).service.export();
    return phone.service.read(file.built.bytes);
  }

  group('round trip', () {
    test('every kind of value comes back as it was', () {
      for (final value in <Object>[
        'text ✓ "quoted"',
        true,
        false,
        42,
        -1,
        2.5,
        3.0,
        <String>['a', ''],
        <String>[],
      ]) {
        final back = decodeValue(
            jsonDecode(jsonEncode(encodeValue(value))) as Object);
        expect(back, value);
        expect(back.runtimeType.toString(), value.runtimeType.toString());
      }
    });

    test('a library goes to a new phone', () async {
      SharedPreferences.setMockInitialValues(library());
      final before = await everything();
      final file = await phone.service.export();
      expect(file.name, 'mine-music-backup-2027-01-01.json');

      SharedPreferences.setMockInitialValues({});
      final backup = await phone.service.read(file.built.bytes);
      expect(backup.appVersion, '1.2.1');
      expect(backup.createdAt, DateTime(2027, 1, 1, 12));
      expect(backup.summary.playlists, 1);
      expect(backup.summary.liked, 2);
      expect(backup.summary.history, 1);
      expect(backup.summary.plays, 1);
      expect(backup.summary.settings, 6);

      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      expect(await everything(), before);
      expect(hooks.calls, ['hold', 'reload']);
    });

    test('Replace takes away what the file does not have', () async {
      SharedPreferences.setMockInitialValues({'likedSongs': songs(['a'])});
      final backup = await exported();
      SharedPreferences.setMockInitialValues({
        'likedSongs': songs(['z']),
        'wifiBitrate': 64,
        'youtube_cookies': 'mine',
      });
      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      expect(await everything(),
          {'likedSongs': songs(['a']), 'youtube_cookies': 'mine'});
    });

    test('what cannot be read is said, and left alone by Replace', () async {
      SharedPreferences.setMockInitialValues(
          {'likedSongs': '[{"id":', 'recentlyPlayed': songs(['a'])});
      final backup = await exported();
      expect(backup.unreadable, ['likedSongs']);
      SharedPreferences.setMockInitialValues({'likedSongs': songs(['k'])});
      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      expect(ids((await everything())['likedSongs']), ['k']);
    });
  });

  group('sign-in data and other secrets', () {
    const secrets = {
      'youtube_cookies': 'SECRET-COOKIE SID=abc',
      'youtube_account_sessions_v2': '[{"email":"SECRET-EMAIL"}]',
      'active_google_account_id_v2': 'SECRET-ACCOUNT',
      'active_youtube_profile_id_v2': 'SECRET-PROFILE',
      'playback_visitor_id': 'SECRET-VISITOR',
      'explore_shown_v1:SECRET-KEY-ID': 'SECRET-SHOWN',
      'home_feed_snapshot_v6_SECRET-KEY-ID': 'SECRET-FEED',
      'home_section_memory_v2_SECRET-KEY-ID': 'SECRET-MEMORY',
      'session_v1_core': 'SECRET-QUEUE',
      'downloadedTracks': 'SECRET-DOWNLOAD',
      'recent_search_entries': 'SECRET-SEARCH',
      'recommendation_profile': 'SECRET-PROFILE-MODEL',
      'update_etag': 'SECRET-ETAG',
      'moments_dismissed': 'SECRET-CARD',
      'welcome_v1': 'SECRET-WELCOME',
      'a_key_of_tomorrow': 'SECRET-UNKNOWN',
      'likedSongs_unreadable': 'SECRET-COPY',
    };

    test('never reach the file', () async {
      SharedPreferences.setMockInitialValues({
        ...library(),
        ...secrets,
        'recentlyPlayed': jsonEncode([
          song('a',
              previewUrl:
                  'https://r1.googlevideo.com/videoplayback?ip=SECRET-IP'),
        ]),
      });
      final file = await phone.service.export();
      final text = utf8.decode(file.built.bytes);
      expect(text, isNot(contains('SECRET')));
      for (final key in secrets.keys.where((k) => k != 'likedSongs_unreadable')) {
        expect(text, isNot(contains('"$key"')), reason: key);
      }
      expect(text, contains('likedSongs'));
    });

    test('cannot be written by a made-up file', () async {
      SharedPreferences.setMockInitialValues(
          {'youtube_cookies': 'mine', 'playback_visitor_id': 'me'});
      final bytes = writeBackup(BackupData(
        values: {
          'youtube_cookies': 'theirs',
          'playback_visitor_id': 'them',
          'session_v1_core': 'theirs',
          'wifiBitrate': 128,
        },
        createdAt: DateTime(2027),
        appVersion: '1',
      ));
      final backup = await phone.service.read(bytes);
      expect(backup.values.keys, ['wifiBitrate']);
      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      expect(await everything(), {
        'youtube_cookies': 'mine',
        'playback_visitor_id': 'me',
        'wifiBitrate': 128,
      });
    });
  });

  group('a file that cannot be trusted changes nothing', () {
    Uint8List made(Map<String, Object> values, {int version = kBackupVersion}) =>
        writeBackup(
            BackupData(
                values: values, createdAt: DateTime(2027), appVersion: '1'),
            version: version);

    Future<void> refused(Uint8List bytes, BackupProblem why) async {
      SharedPreferences.setMockInitialValues(library());
      final before = await everything();
      await expectLater(
          phone.service.read(bytes),
          throwsA(isA<BackupProblem>()
              .having((p) => p.message, 'message', why.message)));
      expect(await everything(), before);
      expect(phone.folder.existsSync(), isFalse);
    }

    final good = {'likedSongs': songs(['q']), 'wifiBitrate': 64};

    test('one changed letter', () async {
      final text = utf8.decode(made(good)).replaceFirst('Song q', 'Song w');
      await refused(utf8.encode(text), BackupProblem.damaged);
    });

    test('cut short', () async {
      final bytes = made(good);
      await refused(
          Uint8List.sublistView(bytes, 0, bytes.length - 20),
          BackupProblem.damaged);
    });

    test('some other file', () async {
      await refused(utf8.encode('{"a":1}'), BackupProblem.notABackup);
      await refused(
          Uint8List.fromList([0x50, 0x4b, 3, 4, 0xff, 0xfe]),
          BackupProblem.notABackup);
      await refused(Uint8List(0), BackupProblem.notABackup);
    });

    test('too large', () async {
      await refused(Uint8List(kMaxBackupBytes + 1), BackupProblem.tooLarge);
    });

    test('from a newer version', () async {
      await refused(
          made(good, version: kBackupVersion + 1), BackupProblem.newer);
    });

    test('a value of the wrong type or shape', () async {
      await refused(made({'wifiBitrate': 'fast'}), BackupProblem.damaged);
      await refused(made({'likedSongs': '{}'}), BackupProblem.damaged);
      await refused(made({'likedSongs': 'not json'}), BackupProblem.damaged);
    });
  });

  group('Add to what is here', () {
    Future<Map<String, Object?>> add(
        Map<String, Object> here, Map<String, Object> theirs,
        {bool settings = false}) async {
      SharedPreferences.setMockInitialValues(theirs);
      final backup = await exported();
      SharedPreferences.setMockInitialValues(here);
      await phone.service.restore(backup, RestoreMode.add,
          hooks: hooks, settings: settings);
      return everything();
    }

    test('liked songs: this phone first, then the new ones, once each',
        () async {
      final after = await add({
        'likedSongs': songs(['b', 'a'])
      }, {
        'likedSongs': songs(['c', 'a', 'd', 'c'])
      });
      expect(ids(after['likedSongs']), ['b', 'a', 'c', 'd']);
    });

    test('history keeps its twenty', () async {
      final after = await add({
        'recentlyPlayed': songs([for (var i = 0; i < 15; i++) 'h$i'])
      }, {
        'recentlyPlayed': songs([for (var i = 0; i < 15; i++) 't$i'])
      });
      final history = ids(after['recentlyPlayed']);
      expect(history, hasLength(20));
      expect(history.first, 'h0');
      expect(history.last, 't4');
    });

    test('playlists by id: songs join, new lists go at the end', () async {
      final after = await add({
        'userPlaylists': jsonEncode([
          playlist('pl_1', ['a', 'b'], name: 'Mine', order: 0, updated: 5),
          playlist('pl_2', ['x']),
        ]),
        'playlist_last_played_v1': '{"pl_1":10,"pl_2":3}',
      }, {
        'userPlaylists': jsonEncode([
          playlist('pl_3', ['z'], order: 0),
          playlist('pl_1', ['c', 'a'], name: 'Theirs', pinned: true, updated: 9),
        ]),
        'playlist_last_played_v1': '{"pl_1":8,"pl_2":30,"pl_3":1}',
      });
      final lists = jsonDecode(after['userPlaylists']! as String) as List;
      expect([for (final p in lists) p['id']], ['pl_1', 'pl_2', 'pl_3']);
      expect(lists[0]['name'], 'Mine');
      expect([for (final t in lists[0]['tracks']) t['id']], ['a', 'b', 'c']);
      expect(lists[0]['pinned'], true);
      expect(lists[0]['updatedAt'], 9);
      expect((lists[2] as Map).containsKey('order'), isFalse);
      expect(jsonDecode(after['playlist_last_played_v1']! as String),
          {'pl_1': 10, 'pl_2': 30, 'pl_3': 1});
    });

    test('settings stay unless asked for', () async {
      final here = <String, Object>{'wifiBitrate': 64, 'likedSongs': songs([])};
      final theirs = <String, Object>{
        'wifiBitrate': 320,
        'synced_lyrics': false,
      };
      expect(await add(here, theirs), here);
      expect(await add(here, theirs, settings: true), {
        ...here,
        'wifiBitrate': 320,
        'synced_lyrics': false,
      });
    });

    test('a view choice of this phone stands', () async {
      final after = await add({
        'playlists_view_v1': 'list'
      }, {
        'playlists_view_v1': 'grid',
        'playlists_sort_v1': 'name',
      });
      expect(after['playlists_view_v1'], 'list');
      expect(after['playlists_sort_v1'], 'name');
    });

    test('the listening log: each play once, oldest first', () async {
      final after = await add({
        'listening_log_v1':
            log([(100, 40000, 'a'), (300, 5000, 'c')], untracked: {'2026': 9}),
      }, {
        'listening_log_v1': log(
            [(100, 90000, 'a'), (200, 7000, 'b'), (300, 1000, 'c')],
            untracked: {'2026': 5, '2025': 4}),
      });
      final stored =
          jsonDecode(after['listening_log_v1']! as String) as Map;
      expect(stored['plays'], [
        [100, 90000, 'a'],
        [200, 7000, 'b'],
        [300, 5000, 'c'],
      ]);
      expect(stored['untracked'], {'2026': 9, '2025': 4});
      expect((stored['tracks'] as Map).keys, containsAll(['a', 'b', 'c']));
    });

    test('adding the same backup twice adds nothing', () async {
      final once = await add(library(), library());
      expect(once, library());
    });

    test('what this phone cannot read is left as it is', () async {
      final after = await add(
          {'likedSongs': '[{'}, {'likedSongs': songs(['a'])});
      expect(after['likedSongs'], '[{');
    });
  });

  group('year totals', () {
    String totals(int since, int mark, Map<String, int> years) => jsonEncode({
          'v': 1,
          'since': since,
          'mark': [mark, 1000, 'a'],
          'years': {
            for (final e in years.entries) e.key: {'ms': e.value},
          },
        });
    int at(int year) => DateTime(year, 6).millisecondsSinceEpoch ~/ 1000;

    Map<String, Object?> plan(Map<String, Object> here,
            Map<String, Object> theirs, RestoreMode mode,
            {List<String> unreadable = const []}) =>
        planRestore(RestoreRequest(
          present: here,
          backup: BackupData(
              values: theirs,
              createdAt: DateTime(2027),
              appVersion: '1',
              unreadable: unreadable),
          mode: mode,
          coversPath: temp.path,
        ));

    test('whole logs: the totals are counted again from the joined log', () {
      final changes = plan({
        'listening_log_v1': log([(100, 1000, 'a')]),
        'replay_archive_v1': totals(100, 100, {'1970': 1000}),
      }, {
        'listening_log_v1': log([(50, 1000, 'b')]),
        'replay_archive_v1': totals(50, 50, {'1970': 1000}),
      }, RestoreMode.add);
      expect(changes.containsKey('replay_archive_v1'), isTrue);
      expect(changes['replay_archive_v1'], isNull);
    });

    test('nothing new in the log: the totals stay', () {
      final same = {
        'listening_log_v1': log([(100, 1000, 'a')]),
        'replay_archive_v1': totals(100, 100, {'1970': 1000}),
      };
      expect(plan(same, same, RestoreMode.add), isEmpty);
    });

    test('a trimmed log: the fuller side stands with its own mark', () {
      // Both logs start later than what their totals count from.
      final here = {
        'listening_log_v1': log([(at(2027), 1000, 'a')]),
        'replay_archive_v1':
            totals(at(2024), at(2027), {'2025': 50, '2027': 10}),
      };
      final theirs = {
        'listening_log_v1': log([(at(2026), 1000, 'b')]),
        'replay_archive_v1': totals(
            at(2023), at(2026), {'2024': 20, '2025': 40, '2026': 500}),
      };
      final changes = plan(here, theirs, RestoreMode.add);
      final joined =
          jsonDecode(changes['replay_archive_v1']! as String) as Map;
      // Theirs is the base: the app counts this phone's later play into it.
      expect(joined['mark'], [at(2026), 1000, 'a']);
      expect(joined['since'], at(2023));
      expect(joined['years'], {
        '2024': {'ms': 20},
        // Before the mark's year: the fuller of the two, never the sum.
        '2025': {'ms': 50},
        '2026': {'ms': 500},
        // 2027 is counted from the log, not added here.
      });
    });

    test('Replace never leaves old totals beside a new log', () {
      final here = {
        'listening_log_v1': log([(100, 1000, 'a')]),
        'replay_archive_v1': totals(100, 100, {'1970': 1000}),
      };
      final theirs = {'listening_log_v1': log([(200, 1000, 'b')])};
      for (final unreadable in [
        <String>[],
        ['replay_archive_v1'],
      ]) {
        final changes =
            plan(here, theirs, RestoreMode.replace, unreadable: unreadable);
        expect(changes.containsKey('replay_archive_v1'), isTrue);
        expect(changes['replay_archive_v1'], isNull);
        expect(changes['listening_log_v1'], theirs['listening_log_v1']);
      }
    });
  });

  group('a restore cut short', () {
    final before = {'likedSongs': songs(['old']), 'wifiBitrate': 64};
    final after = {'likedSongs': songs(['new']), 'synced_lyrics': false};
    final plan = <String, Object?>{...after, 'wifiBitrate': null};

    test('before the journal is in place: the old state', () async {
      SharedPreferences.setMockInitialValues(before);
      phone.folder.createSync(recursive: true);
      phone.file('restore_journal.json.part').writeAsStringSync('{"ent');
      phone.file('before_restore.next.json').writeAsStringSync('{}');
      await phone.service.recover();
      expect(await everything(), before);
      expect(phone.file('before_restore.next.json').existsSync(), isFalse);
    });

    test('half way through: the next start finishes it', () async {
      SharedPreferences.setMockInitialValues(before);
      final journal = RestoreJournal(phone.folder);
      await journal.write(plan);
      journal.pendingSafety.writeAsStringSync('{"entries":{}}');
      // The process dies after the first value.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('likedSongs', after['likedSongs']! as String);

      await phone.service.recover();
      expect(await everything(), after);
      expect(journal.journal.existsSync(), isFalse);
      expect(journal.safety.existsSync(), isTrue, reason: 'Undo still works');
    });

    test('a journal cannot write what a file cannot', () async {
      SharedPreferences.setMockInitialValues({});
      await RestoreJournal(phone.folder)
          .write({'youtube_cookies': 'x', 'wifiBitrate': 1});
      await phone.service.recover();
      expect(await everything(), {'wifiBitrate': 1});
    });

    test('the journal is on disk before the first value changes', () async {
      SharedPreferences.setMockInitialValues(before);
      final real = await SharedPreferences.getInstance();
      final journal = RestoreJournal(phone.folder);
      final seen = <bool>[];
      final watched = _Prefs(real,
          beforeWrite: () => seen.add(journal.journal.existsSync()));
      final other = Phone(temp, prefs: () async => watched);
      await other.service.restore(
          BackupData(
              values: after, createdAt: DateTime(2027), appVersion: '1'),
          RestoreMode.replace,
          hooks: hooks);
      expect(seen, isNotEmpty);
      expect(seen, everyElement(isTrue));
    });

    test('a write that fails: back to how it was, and said', () async {
      SharedPreferences.setMockInitialValues(before);
      final real = await SharedPreferences.getInstance();
      var writes = 0;
      final flaky = _Prefs(real, fails: () => ++writes == 2);
      final other = Phone(temp, prefs: () async => flaky);
      await expectLater(
          other.service.restore(
              BackupData(
                  values: after, createdAt: DateTime(2027), appVersion: '1'),
              RestoreMode.replace,
              hooks: hooks),
          throwsA(isA<BackupProblem>().having(
              (p) => p.message, 'message', contains('nothing was changed'))));
      expect(await everything(), before);
      expect(await phone.service.undoSince(), isNull);
      expect(hooks.calls, ['hold', 'reload']);
    });

    test('if it cannot even go back, the next start does', () async {
      SharedPreferences.setMockInitialValues(before);
      final real = await SharedPreferences.getInstance();
      var writes = 0;
      final dead = _Prefs(real, fails: () => ++writes >= 2);
      final other = Phone(temp, prefs: () async => dead);
      await expectLater(
          other.service.restore(
              BackupData(
                  values: after, createdAt: DateTime(2027), appVersion: '1'),
              RestoreMode.replace,
              hooks: hooks),
          throwsA(isA<BackupProblem>()));
      expect(restoreUnfinished, isTrue);
      // A start that cannot either says so, and the one after is through.
      await other.service.recover();
      expect(restoreUnfinished, isTrue);
      await phone.service.recover();
      expect(restoreUnfinished, isFalse);
      expect(await everything(), before);
    });
  });

  group('Undo', () {
    test('puts back exactly what was here', () async {
      SharedPreferences.setMockInitialValues(library());
      final backup = await exported();
      final mine = <String, Object>{
        'likedSongs': songs(['mine']),
        'wifiBitrate': 64,
        'youtube_cookies': 'mine',
      };
      SharedPreferences.setMockInitialValues(mine);
      expect(await phone.service.undoSince(), isNull);

      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      expect(await phone.service.undoSince(), DateTime(2027, 1, 1, 12));

      await phone.service.undo(hooks: hooks);
      expect(await everything(), mine);
      expect(await phone.service.undoSince(), isNull);
    });

    test('a damaged copy changes nothing', () async {
      SharedPreferences.setMockInitialValues(library());
      final before = await everything();
      phone.folder.createSync(recursive: true);
      phone.file('before_restore.json').writeAsStringSync('{"ent');
      await expectLater(
          phone.service.undo(hooks: hooks), throwsA(isA<BackupProblem>()));
      expect(await everything(), before);
    });
  });

  group('playlist covers', () {
    File cover(String name, List<int> bytes) {
      phone.covers.createSync(recursive: true);
      return File('${phone.covers.path}${Platform.pathSeparator}$name')
        ..writeAsBytesSync(bytes);
    }

    String imageOf(Object? stored) =>
        (jsonDecode(stored! as String) as List).single['imageUrl'] as String;

    test('travel in the file, without this phone path', () async {
      final file = cover('cover_1.png', [1, 2, 3, 4]);
      SharedPreferences.setMockInitialValues({
        'userPlaylists':
            jsonEncode([playlist('pl_1', ['a'], image: file.path)]),
      });
      final saved = await phone.service.export();
      expect(utf8.decode(saved.built.bytes), isNot(contains('cover_1')));

      file.deleteSync();
      SharedPreferences.setMockInitialValues({});
      final backup = await phone.service.read(saved.built.bytes);
      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      final path = imageOf((await everything())['userPlaylists']);
      expect(File(path).readAsBytesSync(), [1, 2, 3, 4]);
    });

    test('one too big stays on the phone it is on', () async {
      final big = cover('cover_2.jpg', Uint8List(kMaxCoverBytes + 1));
      SharedPreferences.setMockInitialValues({
        'userPlaylists':
            jsonEncode([playlist('pl_1', ['a'], image: big.path)]),
      });
      final saved = await phone.service.export();
      expect(saved.built.data.skippedCovers, 1);
      expect(saved.built.bytes.length, lessThan(10000));
      final backup = await phone.service.read(saved.built.bytes);

      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      expect(imageOf((await everything())['userPlaylists']), big.path);

      big.deleteSync();
      SharedPreferences.setMockInitialValues({});
      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      expect(imageOf((await everything())['userPlaylists']), '');
    });

    test('a path in a file is never kept, nor read into the next one',
        () async {
      final secret = File('${temp.path}${Platform.pathSeparator}secret.jpg')
        ..writeAsStringSync('private');
      for (final image in [
        secret.path,
        Uri.file(secret.path).toString(),
        'FILE://${secret.path}',
        'content://x/1',
      ]) {
        final backup = BackupData(
          values: {
            'userPlaylists': jsonEncode([playlist('pl_1', [], image: image)]),
          },
          createdAt: DateTime(2027),
          appVersion: '1',
        );
        await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
        expect(imageOf((await everything())['userPlaylists']), '');
      }
      // Nor one that is already here.
      SharedPreferences.setMockInitialValues({
        'userPlaylists': jsonEncode([playlist('pl_1', [], image: secret.path)]),
      });
      final saved = await phone.service.export();
      expect(saved.built.data.covers, isEmpty);
      expect(utf8.decode(saved.built.bytes), isNot(contains('secret')));
    });

    test('go first when the file would be too large to restore', () {
      final file = cover('cover_3.png', Uint8List(4000));
      final request = BackupRequest(
        stored: {
          'userPlaylists':
              jsonEncode([playlist('pl_1', ['a'], image: file.path)]),
        },
        createdAt: DateTime(2027),
        appVersion: '1',
        coversPath: phone.covers.path,
      );
      expect(buildBackup(request).data.covers, hasLength(1));
      final bare = buildBackup(request, most: 2000);
      expect(bare.data.covers, isEmpty);
      expect(bare.data.skippedCovers, 1);
      expect(() => buildBackup(request, most: 100),
          throwsA(BackupProblem.tooMuch));
    });

    test('a made-up name cannot leave the covers folder', () async {
      final backup = BackupData(
        values: {
          'userPlaylists': jsonEncode([
            playlist('pl_1', [], image: '$kCoverOnPhone../secret.jpg'),
          ]),
        },
        createdAt: DateTime(2027),
        appVersion: '1',
      );
      await phone.service.restore(backup, RestoreMode.replace, hooks: hooks);
      expect(imageOf((await everything())['userPlaylists']), '');
      expect(
          () => readBackup(writeBackup(BackupData(
              values: {},
              covers: {'../../x.png': 'AAAA'},
              createdAt: DateTime(2027),
              appVersion: '1'))),
          throwsA(BackupProblem.damaged));
    });
  });

  test('a large library is read and written', () async {
    SharedPreferences.setMockInitialValues({
      'likedSongs': songs([for (var i = 0; i < 20000; i++) 'id$i']),
    });
    final BackupService service = phone.service;
    final file = await service.export();
    final backup = await service.read(file.built.bytes);
    expect(backup.summary.liked, 20000);
  });
}

/// The real preferences with a watcher, or a write that fails.
class _Prefs implements SharedPreferences {
  _Prefs(this.real, {this.beforeWrite, this.fails});

  final SharedPreferences real;
  final void Function()? beforeWrite;
  final bool Function()? fails;

  Future<bool> _write(Future<bool> Function() write) async {
    beforeWrite?.call();
    if (fails?.call() ?? false) return false;
    return write();
  }

  @override
  Set<String> getKeys() => real.getKeys();
  @override
  Object? get(String key) => real.get(key);
  @override
  Future<bool> setString(String key, String value) =>
      _write(() => real.setString(key, value));
  @override
  Future<bool> setBool(String key, bool value) =>
      _write(() => real.setBool(key, value));
  @override
  Future<bool> setInt(String key, int value) =>
      _write(() => real.setInt(key, value));
  @override
  Future<bool> setDouble(String key, double value) =>
      _write(() => real.setDouble(key, value));
  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _write(() => real.setStringList(key, value));
  @override
  Future<bool> remove(String key) => _write(() => real.remove(key));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
