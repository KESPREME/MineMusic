// Where a session is kept: the secure store and nowhere else, without the
// update signing anyone out.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/auth_models.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/explore/explore_memory.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

/// A keystore the test can break.
class _Store extends Fake implements FlutterSecureStorage {
  final Map<String, String> data = {};

  /// Writes that throw before one works; -1 for all of them.
  int writeFailures = 0;
  bool readFails = false;

  /// Accepts a write and then gives nothing back.
  bool forgets = false;
  final List<String> calls = [];

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (readFails) throw Exception('keystore');
    return data[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    calls.add('write');
    if (writeFailures != 0) {
      if (writeFailures > 0) writeFailures--;
      throw Exception('keystore');
    }
    if (!forgets) data[key] = value!;
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.remove(key);
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    calls.add('recreate');
    data.clear();
  }
}

const _secureKey = 'accounts';
const _mirrorKey = 'youtube_account_sessions_v2';
const _legacyKey = 'youtube_cookies';

Map<String, dynamic> _account(String id, {String? active}) => {
      'id': id,
      'email': '$id@example.com',
      'cookies': [
        {'name': 'SAPISID', 'value': 'sapisid_$id'},
      ],
      'profiles': [
        {'id': 'page_${id}_a', 'name': 'Personal'},
        {'id': 'page_${id}_b', 'name': 'Brand', 'pageId': 'PAGE$id'},
      ],
      'activeProfileId': active ?? 'page_${id}_a',
    };

/// What an earlier build left behind: two accounts, the second one's brand
/// channel selected.
final String _twoAccounts =
    jsonEncode([_account('one'), _account('two', active: 'page_two_b')]);

Map<String, Object> _oldPrefs() => {
      _mirrorKey: _twoAccounts,
      _legacyKey: jsonEncode({'SAPISID': 'ancient'}),
      'active_google_account_id_v2': 'two',
      'active_youtube_profile_id_v2': 'page_two_b',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Store store;
  late int webCleared;
  late List<String> notices;
  final auth = AuthService();

  setUpAll(() => auth.notices.listen((n) => notices.add(n)));

  setUp(() {
    store = _Store();
    webCleared = 0;
    notices = [];
    auth.debugResetRestoreFlag();
    auth.debugUseStores(
        secure: store, clearWebCookies: () async => webCleared++);
  });

  tearDownAll(() => auth.debugUseStores());

  Future<SharedPreferences> launch([Map<String, Object>? prefs]) async {
    if (prefs != null) SharedPreferences.setMockInitialValues(prefs);
    auth.debugResetRestoreFlag();
    await auth.init();
    await pumpEventQueue();
    return SharedPreferences.getInstance();
  }

  /// No cookie value anywhere in preferences.
  void expectNothingInTheClear(SharedPreferences p) {
    for (final key in p.getKeys()) {
      expect('${p.get(key)}', isNot(contains('sapisid')), reason: key);
      expect('${p.get(key)}', isNot(contains('ancient')), reason: key);
    }
  }

  void expectBothSignedIn() {
    expect(auth.accounts.map((a) => a.accountId), ['one', 'two']);
    expect(auth.activeAccountId, 'two');
    expect(auth.activeProfileId, 'page_two_b');
    expect(auth.signingCookie, 'sapisid_two');
    expect(auth.channelPageId, 'PAGEtwo');
  }

  test('the update moves the preferences copy into the secure store', () async {
    final p = await launch(_oldPrefs());
    expectBothSignedIn();
    expect(store.data[_secureKey], _twoAccounts);
    expectNothingInTheClear(p);
    expect(webCleared, 1);

    await launch();
    expectBothSignedIn();
  });

  test('a copy already matching the secure store is only removed', () async {
    store.data[_secureKey] = _twoAccounts;
    final p = await launch(_oldPrefs());
    expectBothSignedIn();
    expect(store.calls, isEmpty);
    expectNothingInTheClear(p);
  });

  test('the copy is the newer one when an earlier write had failed', () async {
    store.data[_secureKey] = jsonEncode([_account('one')]);
    await launch(_oldPrefs());
    expectBothSignedIn();
    expect(store.data[_secureKey], _twoAccounts);
  });

  for (final broken in {
    'cannot be written': () => store.writeFailures = -1,
    'gives nothing back': () => store.forgets = true,
  }.entries) {
    test('a secure store that ${broken.key} signs nobody out', () async {
      broken.value();
      final p = await launch(_oldPrefs());
      expectBothSignedIn();
      expect(p.getString(_mirrorKey), _twoAccounts,
          reason: 'still the only copy');
      expect(webCleared, 0);
      expect(notices, isEmpty, reason: 'nothing to sign in again for');

      await launch();
      expectBothSignedIn();
    });
  }

  test('an unreadable secure store still restores from the copy', () async {
    store.readFails = true;
    final p = await launch(_oldPrefs());
    expectBothSignedIn();
    expect(p.getString(_mirrorKey), isNotNull);
  });

  test('once moved, the flat jar of the first builds is gone too', () async {
    final p = await launch({
      _legacyKey: jsonEncode({'SAPISID': 'ancient'})
    });
    expect(auth.signingCookie, 'ancient');
    expect(store.data[_secureKey], contains('ancient'));
    expectNothingInTheClear(p);
  });

  test('a write that fails once is retried on a recreated store', () async {
    final p = await launch({});
    store.writeFailures = 1;
    await auth.saveCookies({'SAPISID': 'sapisid_new'});
    await pumpEventQueue();
    expect(store.calls, ['write', 'recreate', 'write']);
    expect(store.data[_secureKey], contains('sapisid_new'));
    expectNothingInTheClear(p);
    expect(notices, isEmpty);
  });

  test('a sign-in that cannot be stored lasts for the run, is said once, and is never written in the clear',
      () async {
    final p = await launch({});
    store.writeFailures = -1;
    await auth.saveCookies({'SAPISID': 'sapisid_new'});
    await auth.saveCookies({'SAPISID': 'sapisid_newer'});
    await pumpEventQueue();
    expect(auth.signingCookie, 'sapisid_newer');
    expect(notices, [contains('sign in again')]);
    expectNothingInTheClear(p);
  });

  test('a removed account does not come back from an old copy', () async {
    store.writeFailures = -1;
    final p = await launch(_oldPrefs());
    await auth.removeAccount('two');
    await pumpEventQueue();
    expectNothingInTheClear(p);
    expect(notices, hasLength(1));

    await launch();
    expect(auth.accounts, isEmpty);
  });

  test('what Explore showed an account goes with it', () async {
    final p = await launch(_oldPrefs());
    final memory = ExploreMemory.instance..enable();
    for (final identity in ['one_page_one_a', 'two_page_two_b', 'anon']) {
      memory.record('song1111111', 'song|a', identity);
    }
    await memory.flush();
    String key(String identity) => ExploreMemory.keyFor(identity);
    await auth.removeAccount('two');
    await pumpEventQueue();
    expect(p.getKeys(), isNot(contains(key('two_page_two_b'))));
    expect(p.getKeys(), contains(key('one_page_one_a')));
    await auth.logout();
    await pumpEventQueue();
    expect(p.getKeys(), isNot(contains(key('one_page_one_a'))));
    expect(p.getKeys(), contains(key('anon')));
  });

  test('signing out removes every copy and the WebView jar', () async {
    final p = await launch(_oldPrefs());
    webCleared = 0;
    await auth.logout();
    await pumpEventQueue();
    expect(store.data, isEmpty);
    expectNothingInTheClear(p);
    expect(webCleared, 1);
  });

  test('a new sign-in clears the WebView copy once stored', () async {
    await launch({});
    await auth.saveSession(cookies: const [
      AuthCookie(name: 'SAPISID', value: 'sapisid_new'),
    ]);
    expect(webCleared, 1);
  });

  test('the player says it, where the listener will see it', () async {
    await launch({});
    mockPlaybackChannels();
    final player = MusicProvider(
      audioService: FakeAudio(),
      innerTubeService: QuietInnerTube(),
      lyricsService: FakeLyricsWorld().service,
    );
    addTearDown(player.dispose);
    final said = <String>[];
    player.notices.listen(said.add);
    await settle(400);

    store.writeFailures = -1;
    await auth.saveCookies({'SAPISID': 'sapisid_new'});
    await settle();
    expect(said, [contains('sign in again')]);
  });

  group('Android backup', () {
    String read(String path) => File(path).readAsStringSync();
    final manifest = read('android/app/src/main/AndroidManifest.xml');

    /// The files a rules file lets out, comments aside.
    Iterable<String?> included(String name) {
      final xml = read('android/app/src/main/res/xml/$name.xml')
          .replaceAll(RegExp('<!--.*?-->', dotAll: true), '');
      return RegExp('<include [^>]*/>')
          .allMatches(xml)
          .map((m) => m[0]!.replaceAll(RegExp(r'\s+'), ' '));
    }

    const prefsOnly =
        '<include domain="sharedpref" path="FlutterSharedPreferences.xml" />';

    test('the manifest names both rule files', () {
      expect(manifest, contains('android:fullBackupContent="@xml/backup_rules"'));
      expect(manifest,
          contains('android:dataExtractionRules="@xml/backup_extraction_rules"'));
    });

    test('only the preferences leave the phone', () {
      expect(included('backup_rules'), [prefsOnly]);
      expect(included('backup_extraction_rules'), [prefsOnly, prefsOnly],
          reason: 'cloud backup and device transfer');
    });
  });
}
