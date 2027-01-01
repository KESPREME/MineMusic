import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/welcome/welcome_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _fresh = AppInfo(
    versionName: '1.3.0', versionCode: 1, firstInstallMs: 5, lastUpdateMs: 5);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('eligibility', () {
    const empty = WelcomeLaunch();
    const used = WelcomeLaunch(hasKeys: true);
    const legacy = WelcomeState(WelcomeStatus.legacy);

    WelcomeLaunch held(String raw) => WelcomeLaunch(stored: raw, hasKeys: true);

    test('a fresh install is shown it, and remembers that it is due', () {
      final d = decideWelcome(empty, installedMs: 5, updatedMs: 5);
      expect(d.show, isTrue);
      expect(d.page, 0);
      expect(d.write, const WelcomeState(WelcomeStatus.inProgress));
    });

    test('any key at all means an old user', () {
      final d = decideWelcome(used, installedMs: 5, updatedMs: 5);
      expect(d.show, isFalse);
      expect(d.write, legacy);
    });

    test('an updated install is an old user', () {
      final d = decideWelcome(empty, installedMs: 5, updatedMs: 9);
      expect(d.show, isFalse);
      expect(d.write, legacy);
    });

    test('a read that failed shows nothing and stores nothing', () {
      for (final d in [
        decideWelcome(null, installedMs: 5, updatedMs: 5),
        decideWelcome(empty),
        decideWelcome(empty, installedMs: 5),
        decideWelcome(empty, installedMs: 0, updatedMs: 0),
      ]) {
        expect(d.show, isFalse);
        expect(d.write, isNull);
      }
    });

    test('a welcome under way comes back at its page, even after an update', () {
      final d = decideWelcome(
          held(const WelcomeState(WelcomeStatus.inProgress, 3).encode()),
          installedMs: 5,
          updatedMs: 9);
      expect(d.show, isTrue);
      expect(d.page, 3);
      expect(d.write, isNull);
    });

    test('finished, skipped and legacy are final', () {
      for (final status in [
        WelcomeStatus.completed,
        WelcomeStatus.skipped,
        WelcomeStatus.legacy,
      ]) {
        final d = decideWelcome(held(WelcomeState(status).encode()));
        expect(d.show, isFalse, reason: status.name);
        expect(d.write, isNull);
      }
    });

    test('corrupt stored state shows nothing and is not written over', () {
      for (final Object raw in [
        'not json',
        '[]',
        '{"status":"else"}',
        '{"page":1}',
        7,
      ]) {
        final d = decideWelcome(WelcomeLaunch(stored: raw, hasKeys: true),
            installedMs: 5, updatedMs: 5);
        expect(d.show, isFalse, reason: '$raw');
        expect(d.write, isNull);
      }
    });

    test('a bad page is page 0', () {
      expect(
          WelcomeState.decode('{"status":"inProgress","page":-2}')!.page, 0);
      expect(
          WelcomeState.decode('{"status":"inProgress","page":"x"}')!.page, 0);
    });
  });

  group('store', () {
    test('fresh: due is stored, and read back by the next launch', () async {
      SharedPreferences.setMockInitialValues({});
      final store = WelcomeStore(appInfo: () async => _fresh);
      final launch = await store.readLaunch();
      expect(launch!.hasKeys, isFalse);
      expect((await store.classify(launch)).show, isTrue);

      await store.save(const WelcomeState(WelcomeStatus.inProgress, 2));
      final next = await store.classify(await store.readLaunch());
      expect(next.show, isTrue);
      expect(next.page, 2);

      await store.save(const WelcomeState(WelcomeStatus.completed, 4));
      expect((await store.classify(await store.readLaunch())).show, isFalse);
    });

    test('the snapshot is not changed by later writes', () async {
      SharedPreferences.setMockInitialValues({});
      final store = WelcomeStore(appInfo: () async => _fresh);
      final launch = await store.readLaunch();
      await (await SharedPreferences.getInstance()).setBool('other', true);
      expect((await store.classify(launch)).show, isTrue);
    });

    test('an old user is stored as legacy without asking the host', () async {
      SharedPreferences.setMockInitialValues({'likedSongs': '[]'});
      var asked = 0;
      final store = WelcomeStore(appInfo: () async {
        asked++;
        return _fresh;
      });
      expect((await store.classify(await store.readLaunch())).show, isFalse);
      expect(asked, 0);
      final p = await SharedPreferences.getInstance();
      expect(WelcomeState.decode(p.getString(WelcomeStore.key))!.status,
          WelcomeStatus.legacy);
    });

    test('no native side: not shown, nothing stored', () async {
      SharedPreferences.setMockInitialValues({});
      AppPlatform.resetCache();
      final store = WelcomeStore();
      expect((await store.classify(await store.readLaunch())).show, isFalse);
      final p = await SharedPreferences.getInstance();
      expect(p.getKeys(), isEmpty);
    });

    test('unreadable preferences: not shown', () async {
      final store = WelcomeStore(
          prefs: () async => throw StateError('no'),
          appInfo: () async => _fresh);
      expect(await store.readLaunch(), isNull);
      expect((await store.classify(null)).show, isFalse);
    });

    test('corrupt value survives a launch', () async {
      SharedPreferences.setMockInitialValues({WelcomeStore.key: '{oops'});
      final store = WelcomeStore(appInfo: () async => _fresh);
      expect((await store.classify(await store.readLaunch())).show, isFalse);
      final p = await SharedPreferences.getInstance();
      expect(p.getString(WelcomeStore.key), '{oops');
    });

    test('AppInfo reads both install times', () {
      final info =
          AppInfo.fromMap({'firstInstallTime': 3, 'lastUpdateTime': 4});
      expect(info.firstInstallMs, 3);
      expect(info.lastUpdateMs, 4);
    });
  });
}
