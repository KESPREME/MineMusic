// What is stored and cannot be read is never written over: the listening log,
// recent searches and the equalizer's saved state.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/eq/eq_platform.dart';
import 'package:music_streaming_app/services/equalizer_service.dart';
import 'package:music_streaming_app/services/listening_stats.dart';
import 'package:music_streaming_app/services/search_history_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _NoEq extends Fake implements EqPlatform {}

/// A disk that takes no writes.
class _NoWrites extends InMemorySharedPreferencesStore {
  _NoWrites(super.data) : super.withData();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

/// A version 1 log with one play of [minutes], [at] seconds after the epoch.
String _log(int minutes, {int at = 1777600000, String id = 'a'}) => jsonEncode({
      'v': 1,
      'tracks': {
        id: {'t': 'Song $id'}
      },
      'untracked': <String, int>{},
      'plays': [
        [at, minutes * 60000, id]
      ],
    });

Future<SharedPreferences> _stored(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SharedPreferences.getInstance();
}

/// Loads the log and records one minute, as a session would.
Future<ListeningStats> _listen({int hour = 10}) async {
  var now = DateTime(2026, 5, 1, hour);
  final stats = ListeningStats(clock: () => now);
  await stats.load();
  stats.onPlayingChanged(true);
  now = now.add(const Duration(minutes: 1));
  stats.onPlayingChanged(false);
  await pumpEventQueue();
  return stats;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the listening log', () {
    const log = ListeningStats.logKey, aside = ListeningStats.asideKey;

    for (final bad in {
      'damaged': '{"v":1,"plays":[[17',
      'from a newer version': '{"v":2,"listens":[]}',
    }.entries) {
      test('a log ${bad.key} is set aside before anything is saved', () async {
        final p = await _stored({log: bad.value});
        await _listen();
        expect(p.getString(aside), bad.value);
        expect(jsonDecode(p.getString(log)!)['plays'], hasLength(1));
      });
    }

    test('a second unreadable log replaces neither the copy nor itself', () async {
      final p = await _stored({log: 'second', aside: 'first'});
      final stats = await _listen();
      expect(p.getString(aside), 'first');
      expect(p.getString(log), 'second');
      expect(stats.minutesThisYear, 1, reason: 'still counted for this run');
    });

    test('a log that is not even text is left alone', () async {
      final p = await _stored({log: 7});
      await _listen();
      expect(p.get(log), 7);
    });

    test('the copy is taken back in once it can be read', () async {
      final p = await _stored({aside: _log(10), log: _log(5, at: 1777700000, id: 'b')});
      final stats = ListeningStats(clock: () => DateTime(2026, 5, 9));
      await stats.load();
      expect(stats.minutesThisYear, 15);
      expect(p.getString(aside), isNull);

      final again = ListeningStats(clock: () => DateTime(2026, 5, 9));
      await again.load();
      expect(again.minutesThisYear, 15, reason: 'on disk, counted once');
      expect(again.tracks.keys, containsAll(<String>['a', 'b']));
    });

    test('a copy still in place after it was merged is not counted twice', () async {
      // The merged log was written and one more play recorded, but the copy
      // was never removed.
      final merged = jsonDecode(_log(10)) as Map<String, dynamic>;
      (merged['plays'] as List).add([1777700000, 300000, 'b']);
      await _stored({aside: _log(10), log: jsonEncode(merged)});
      final stats = ListeningStats(clock: () => DateTime(2026, 5, 9));
      await stats.load();
      expect(stats.minutesThisYear, 15);
    });

    test('a bad entry costs that entry, and stays in the log', () async {
      final p = await _stored({
        log: jsonEncode({
          'v': 1,
          'tracks': {
            'a': {'t': 'Song a'},
            'b': {'t': 5},
          },
          'untracked': {'2026': 'many'},
          'plays': [
            [1777600000, 600000, 'a'],
            'nonsense',
            [1777600100, 60000, 9],
            [1777600200, 300000, 'b'],
          ],
        })
      });
      final stats = await _listen();
      expect(stats.minutesThisYear, 16);
      expect(stats.tracks['a']?.title, 'Song a');

      final kept = jsonDecode(p.getString(log)!) as Map<String, dynamic>;
      expect(kept['plays'], contains('nonsense'));
      expect(kept['plays'], hasLength(5));
      expect(kept['tracks']['b'], {'t': 5});
      expect(kept['untracked'], {'2026': 'many'});
    });

    test('the old total leaves its place only once the log holds it', () async {
      final p = await _stored(
          {ListeningStats.storageKey: '{"y":2026,"ms":600000}'});
      await ListeningStats().load();
      expect(p.getString(ListeningStats.storageKey), isNull);
      expect(jsonDecode(p.getString(log)!)['untracked'], {'2026': 600000});
    });

    test('the old total stays when the log cannot be written', () async {
      final p = await _stored({
        ListeningStats.storageKey: '{"y":2026,"ms":600000}',
        log: 'second',
        aside: 'first',
      });
      await _listen();
      expect(p.getString(ListeningStats.storageKey), isNotNull);
    });

    test('the old total survives a write that fails', () async {
      SharedPreferencesStorePlatform.instance = _NoWrites({
        'flutter.${ListeningStats.storageKey}': '{"y":2026,"ms":600000}',
      });
      SharedPreferences.resetStatic();
      addTearDown(SharedPreferences.resetStatic);
      await ListeningStats().load();
      final stored = await SharedPreferencesStorePlatform.instance.getAll();
      expect(stored['flutter.${ListeningStats.storageKey}'], isNotNull);
    });

    test('an old total that cannot be read is not deleted', () async {
      final p = await _stored({ListeningStats.storageKey: 'not json'});
      await _listen();
      expect(p.getString(ListeningStats.storageKey), 'not json');
    });

    test('clearing the history removes the copy too, and saving works again', () async {
      final p = await _stored({log: 'second', aside: 'first'});
      var now = DateTime(2026, 5, 1, 10);
      final stats = ListeningStats(clock: () => now);
      await stats.load();
      await stats.clear();
      expect(p.getString(aside), isNull);
      expect(p.getString(log), isNull);
      stats.onPlayingChanged(true);
      now = now.add(const Duration(minutes: 1));
      stats.onPlayingChanged(false);
      await pumpEventQueue();
      expect(p.getString(log), isNotNull);
    });
  });

  group('recent searches', () {
    const key = 'recent_search_entries', copy = SearchHistoryStore.copyKey;
    const partly = '[{"id":"x","title":"kept"},{"title":"no id"}]';

    for (final bad in {'unreadable': '{not json', 'partly read': partly}.entries) {
      test('a list that is ${bad.key} is copied before it is written over', () async {
        final p = await _stored({key: bad.value});
        final store = SearchHistoryStore();
        await store.load();
        await store.addQuery('new');
        expect(p.getString(copy), bad.value);
        expect(p.getString(key), contains('new'));
      });
    }

    test('with the copy taken, the stored list is left alone', () async {
      final p = await _stored({key: '{second', copy: '{first'});
      final store = SearchHistoryStore();
      await store.load();
      await store.addQuery('new');
      expect(p.getString(key), '{second');
      expect(p.getString(copy), '{first');
      expect(store.entries.single.title, 'new');

      await store.clear();
      expect(p.getString(key), '[]');
      expect(p.getString(copy), isNull);
    });
  });

  group('the equalizer', () {
    const key = 'eq_state_v2', copy = 'eq_state_v2_unreadable';

    Future<void> openAndSave() async {
      final eq = EqualizerService.test(platform: _NoEq(), supported: false);
      await eq.initialize();
      await eq.flushSave();
      eq.dispose();
    }

    test('a state this build cannot read is kept before saving over it', () async {
      final p = await _stored({key: '{"v":3,"userPresets":["mine"]}'});
      await openAndSave();
      expect(p.getString(copy), '{"v":3,"userPresets":["mine"]}');
    });

    test('with the copy taken, it is left where it is', () async {
      final p = await _stored({key: 'second', copy: 'first'});
      await openAndSave();
      expect(p.getString(key), 'second');
      expect(p.getString(copy), 'first');
    });
  });
}
