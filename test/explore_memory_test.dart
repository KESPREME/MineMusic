import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/explore/explore_controller.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import 'package:music_streaming_app/services/explore/explore_memory.dart';
import 'package:music_streaming_app/services/recommendation/taste_profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

var _day = DateTime(2027, 1, 1, 12);

ExploreMemory _memory() => ExploreMemory(now: () => _day);

final _songs = [
  for (var i = 0; i < 60; i++)
    Track(
      id: 'song$i'.padRight(11, 'x'),
      trackName: 'Song $i',
      artistName: 'Artist $i',
      albumName: '',
      previewUrl: '',
      albumArt: 'https://img/$i.jpg',
    ),
];

ExploreController _feed(ExploreMemory memory, int seed) => ExploreController(
      engine: ExploreEngine(random: Random(seed)),
      memory: memory,
      fetchSources: (anchor) async => ExploreSources(account: _songs),
      play: (track, upcoming) async {},
      profileProvider: () => TasteProfile.build(events: const []),
      recordSwipeOutcome: (_, {required wasAccepted}) {},
      isCurrentTrack: (_) => false,
      onAutoplayChanged: (_) {},
    );

Future<List<String>> _listen(ExploreController c, int pages) async {
  await c.start();
  for (var i = 1; i < pages; i++) {
    await c.settle(i);
  }
  return [for (final i in c.session!.items.take(pages)) i.id];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _day = DateTime(2027, 1, 1, 12);
  });

  test('what was shown survives a restart', () async {
    final before = _memory();
    final seen = await _listen(_feed(before, 1), 10);
    await before.flush();

    // The app again: nothing in memory but what was written.
    final after = _memory();
    await after.load();
    expect(after.recentAges().keys, containsAll(seen));
    // The same draw, and none of it comes back.
    final again = _feed(after, 1);
    await again.start();
    expect(
        {for (final i in again.session!.items) i.id}.intersection(seen.toSet()),
        isEmpty);
  });

  test('songs are let back after a few days', () async {
    final memory = _memory()..record('one11111111', 'one|a');
    _day = _day.add(const Duration(days: ExploreMemory.keepDays - 1));
    expect(memory.recentAges(),
        {'one11111111': 4, 'one|a': ExploreMemory.keepDays - 1});
    _day = _day.add(const Duration(days: 1));
    expect(memory.recentAges(), isEmpty);
  });

  test('it holds the latest 400', () async {
    final memory = _memory();
    for (var i = 0; i < 450; i++) {
      memory.record('id$i', 'key$i');
    }
    await memory.flush();
    final read = _memory();
    await read.load();
    expect(read.lengthOf(), ExploreMemory.capacity);
    expect(read.recentAges().containsKey('id49'), isFalse);
    expect(read.recentAges().containsKey('id50'), isTrue);
  });

  test('a song shown before the list is read is not lost', () async {
    final first = _memory()..record('old11111111', 'old|a');
    await first.flush();
    final second = _memory()..record('new11111111', 'new|a');
    await second.flush();
    final third = _memory();
    await third.load();
    expect(third.recentAges().keys,
        containsAll(['old11111111', 'new11111111']));
  });

  test('writes wait and come as one', () async {
    final memory = ExploreMemory(
        now: () => _day, writeAfter: const Duration(milliseconds: 20));
    memory
      ..record('a', 'a|a')
      ..record('b', 'b|b');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ExploreMemory.keyFor('anon')), isNull);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(prefs.getString(ExploreMemory.keyFor('anon')), contains('"b"'));
  });

  test('garbage in the store is an empty memory', () async {
    SharedPreferences.setMockInitialValues(
        {ExploreMemory.keyFor('anon'): '{not json'});
    final memory = _memory();
    await memory.load();
    expect(memory.recentAges(), isEmpty);
  });

  test('switched off, it writes nothing', () async {
    final memory = ExploreMemory(enabled: false)..record('a', 'a|a');
    await memory.flush();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(ExploreMemory.keyFor('anon')), isNull);
  });

  test('each account has its own list', () async {
    final memory = _memory()
      ..record('one11111111', 'one|a', 'acct_1')
      ..record('two11111111', 'two|a', 'acct_2_ch');
    await memory.flush();
    final read = _memory();
    await read.load('acct_1');
    await read.load('acct_2_ch');
    await read.load();
    expect(read.recentAges('acct_1').keys, {'one11111111', 'one|a'});
    expect(read.recentAges('acct_2_ch').keys, {'two11111111', 'two|a'});
    expect(read.recentAges(), isEmpty);
  });

  test('a removed account is forgotten, each of its channels', () async {
    final memory = _memory()
      ..record('one11111111', 'one|a', 'gone')
      ..record('two11111111', 'two|a', 'gone_channel')
      ..record('tre11111111', 'tre|a', 'gonefishing');
    await memory.flush();
    memory.record('for11111111', 'for|a', 'gone');
    await memory.forget('gone');
    await memory.flush();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {ExploreMemory.keyFor('gonefishing')});
    expect(memory.recentAges('gone'), isEmpty);
  });

  test('a refresh brings other songs', () async {
    // Nothing shown is remembered here: the session's own list does it.
    final c = _feed(ExploreMemory(enabled: false), 1);
    await c.start();
    final first = {for (final i in c.session!.items) i.id};
    await c.refresh();
    final second = {for (final i in c.session!.items) i.id};
    expect(second, isNotEmpty);
    expect(second.intersection(first), isEmpty);
  });
}
