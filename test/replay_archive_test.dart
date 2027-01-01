import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/listening_stats.dart';
import 'package:music_streaming_app/services/replay/replay_archive.dart';
import 'package:music_streaming_app/services/replay/replay_recap.dart';
import 'package:music_streaming_app/services/replay/replay_summary.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The per-year totals: every play folded in exactly once, kept after the log
/// drops it, and read as the year it happened in.

class _Clock {
  _Clock(this.now);
  DateTime now;
  DateTime call() => now;
  void advance(Duration d) => now = now.add(d);
}

Track _t(String id, {String artist = 'A', String album = 'Alb', String? genre}) =>
    Track(
      id: id,
      trackName: 'Song $id',
      artistName: artist,
      albumName: album,
      albumArtUrl: 'https://example.com/$id.jpg',
      previewUrl: '',
      genre: genre,
    );

void _play(ListeningStats s, _Clock c, Track t, Duration d) {
  s.onTrackChanged(null);
  s.onTrackChanged(t);
  s.onPlayingChanged(true);
  c.advance(d);
  s.onPlayingChanged(false);
}

/// Lets the writes behind a play finish.
Future<void> _written() =>
    Future<void>.delayed(const Duration(milliseconds: 5));

Future<ListeningStats> _open(_Clock c) async {
  final s = ListeningStats(clock: c.call);
  await s.load();
  await _written();
  return s;
}

Future<String?> _stored(String key) async =>
    (await SharedPreferences.getInstance()).getString(key);

Future<void> _store(String key, String? value) async {
  final p = await SharedPreferences.getInstance();
  value == null ? await p.remove(key) : await p.setString(key, value);
}

/// A stored log of [plays] as (start, ms, track id).
String _log(List<(DateTime, int, String)> plays, {Map<int, int>? untracked}) =>
    jsonEncode({
      'v': 1,
      'tracks': {
        for (final id in {for (final p in plays) p.$3})
          id: {'t': 'Song $id', 'a': 'A', 'l': 'Alb', 'u': ''},
      },
      'untracked': {
        for (final e in (untracked ?? const <int, int>{}).entries)
          '${e.key}': e.value,
      },
      'plays': [
        for (final p in plays) [p.$1.millisecondsSinceEpoch ~/ 1000, p.$2, p.$3],
      ],
    });

const _min = Duration.millisecondsPerMinute;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ArchiveYear year(ListeningStats s, int y) => s.archive.years[y]!;

  group('each play once', () {
    test('a pause and resume grows the same play', () async {
      final c = _Clock(DateTime(2026, 5, 3, 20));
      final s = await _open(c);
      s.onTrackChanged(_t('a'));
      s.onPlayingChanged(true);
      c.advance(const Duration(seconds: 20));
      s.onPlayingChanged(false);
      expect(year(s, 2026).plays, 0, reason: 'not 30 s yet');
      s.onPlayingChanged(true);
      c.advance(const Duration(seconds: 20));
      s.onPlayingChanged(false);
      s.onPlayingChanged(true);
      c.advance(const Duration(minutes: 2));
      s.onPlayingChanged(false);
      expect(year(s, 2026).plays, 1);
      expect(year(s, 2026).ms, 160000);
      expect(year(s, 2026).songs['a']!.ms, 160000);
      expect(year(s, 2026).songs['a']!.plays, 1);
    });

    test('restarts add nothing', () async {
      final c = _Clock(DateTime(2026, 5, 3, 20));
      var s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      _play(s, c, _t('b'), const Duration(minutes: 4));
      await _written();
      for (var i = 0; i < 3; i++) {
        s = await _open(c);
      }
      expect(year(s, 2026).ms, 7 * _min);
      expect(year(s, 2026).plays, 2);
    });

    test('a crash after the log and before the totals is caught up', () async {
      final c = _Clock(DateTime(2026, 5, 3, 20));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      await _written();
      final before = await _stored(ReplayArchive.storageKey);
      s.onTrackChanged(_t('a'));
      s.onPlayingChanged(true);
      c.advance(const Duration(minutes: 2));
      s.onPlayingChanged(false); // the same play grows
      _play(s, c, _t('b'), const Duration(minutes: 4));
      await _written();
      await _store(ReplayArchive.storageKey, before);

      final next = await _open(c);
      expect(year(next, 2026).ms, 9 * _min);
      expect(year(next, 2026).plays, 2);
      expect(year(next, 2026).songs['a']!.ms, 5 * _min);
      expect(year(next, 2026).songs['a']!.plays, 1);
    });

    test('totals ahead of the log (its write lost) are not counted again',
        () async {
      final c = _Clock(DateTime(2026, 5, 3, 20));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      await _written();
      final oldLog = await _stored(ListeningStats.logKey);
      _play(s, c, _t('b'), const Duration(minutes: 4));
      await _written();
      await _store(ListeningStats.logKey, oldLog);

      final next = await _open(c);
      expect(year(next, 2026).ms, 7 * _min);
      _play(next, c, _t('c'), const Duration(minutes: 1));
      expect(year(next, 2026).ms, 8 * _min);
      expect(year(next, 2026).plays, 3);
    });

    test('a device clock set back loses nothing', () async {
      final c = _Clock(DateTime(2026, 5, 3, 20));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      c.now = DateTime(2026, 5, 1, 9);
      _play(s, c, _t('b'), const Duration(minutes: 4));
      expect(year(s, 2026).ms, 7 * _min);
      await _written();
      final next = await _open(c);
      expect(year(next, 2026).ms, 7 * _min);
    });

    test('plays before the log is read are folded once it is', () async {
      final c = _Clock(DateTime(2026, 5, 3, 20));
      final first = await _open(c);
      _play(first, c, _t('a'), const Duration(minutes: 30));
      await _written();

      final next = ListeningStats(clock: c.call);
      _play(next, c, _t('b'), const Duration(minutes: 5));
      await next.load();
      expect(year(next, 2026).ms, 35 * _min);
      await _written();
      expect(year(await _open(c), 2026).ms, 35 * _min);
    });
  });

  group('kept for good', () {
    test('an existing log is folded on the first run', () async {
      await _store(
          ListeningStats.logKey,
          _log([
            (DateTime(2025, 12, 30, 10), 3 * _min, 'old'),
            (DateTime(2026, 2, 1, 10), 4 * _min, 'a'),
          ]));
      final s = await _open(_Clock(DateTime(2026, 5, 3)));
      expect(year(s, 2025).ms, 3 * _min);
      expect(year(s, 2026).ms, 4 * _min);
      expect(s.years, [2026, 2025]);
      expect(s.archive.since, DateTime(2025, 12, 30, 10));
      expect(await _stored(ReplayArchive.storageKey), isNotNull);
    });

    test('the old minutes-only total counts in its year', () async {
      await _store(ListeningStats.logKey,
          _log([(DateTime(2026, 2, 1), 4 * _min, 'a')], untracked: {2026: _min}));
      final c = _Clock(DateTime(2026, 5, 3));
      final s = await _open(c);
      final r = ReplaySummary.of(s, ReplayPeriod.year, now: c.now);
      expect(r.minutes, 5);
    });

    test('what the log drops stays in the year', () async {
      final first = DateTime(2026, 1, 2);
      await _store(
          ListeningStats.logKey,
          _log([
            for (var i = 0; i < ListeningStats.maxRecords; i++)
              (first.add(Duration(minutes: i)), 40000, 's${i % 50}'),
          ]));
      final c = _Clock(DateTime(2026, 5, 3));
      final s = await _open(c);
      _play(s, c, _t('new'), const Duration(minutes: 1));
      _play(s, c, _t('newer'), const Duration(minutes: 1));
      expect(s.records, hasLength(ListeningStats.maxRecords));
      expect(year(s, 2026).plays, ListeningStats.maxRecords + 2);
      // A log this long is written out on another isolate.
      for (var i = 0; i < 200; i++) {
        final raw = await _stored(ReplayArchive.storageKey);
        if (raw!.contains('"p":${ListeningStats.maxRecords + 2},')) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final next = await _open(c);
      expect(year(next, 2026).plays, ListeningStats.maxRecords + 2);
      final r = ReplaySummary.of(next, ReplayPeriod.year, now: c.now);
      expect(r.plays, ListeningStats.maxRecords + 2);
      expect(r.distinctSongs, 52);
    });

    test('clearing the history clears the totals', () async {
      final c = _Clock(DateTime(2026, 5, 3));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      await _written();
      await s.clear();
      expect(s.archive.years, isEmpty);
      expect(s.years, isEmpty);
      expect(await _stored(ReplayArchive.storageKey), isNull);
      final next = await _open(c);
      expect(next.archive.years, isEmpty);
      _play(next, c, _t('b'), const Duration(minutes: 3));
      expect(year(next, 2026).ms, 3 * _min);
    });

    test('damaged totals are set aside and rebuilt from the log', () async {
      final c = _Clock(DateTime(2026, 5, 3));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      await _written();
      await _store(ReplayArchive.storageKey, '{not json');
      final next = await _open(c);
      expect(await _stored(ReplayArchive.asideKey), '{not json');
      expect(year(next, 2026).ms, 3 * _min);
      await _written();
      expect(await _stored(ReplayArchive.storageKey), startsWith('{"v":1'));
    });

    test('a second damaged value is not written over', () async {
      await _store(ReplayArchive.asideKey, 'one');
      await _store(ReplayArchive.storageKey, 'two');
      final c = _Clock(DateTime(2026, 5, 3));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      await _written();
      expect(await _stored(ReplayArchive.storageKey), 'two');
      expect(await _stored(ReplayArchive.asideKey), 'one');
    });

    test('totals that lost their place are not added to again', () async {
      final c = _Clock(DateTime(2026, 5, 3));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      await _written();
      final raw = jsonDecode((await _stored(ReplayArchive.storageKey))!)
          as Map<String, dynamic>;
      for (final mark in [null, 'x']) {
        raw['mark'] = mark;
        await _store(ReplayArchive.storageKey, jsonEncode(raw));
        final next = await _open(c);
        expect(year(next, 2026).ms, 3 * 60000);
        expect(year(next, 2026).plays, 1);
      }
      final after = await _open(c);
      _play(after, c, _t('b'), const Duration(minutes: 2));
      expect(year(after, 2026).plays, 2);
    });

    test('a year that cannot be read is made again from the log', () async {
      final c = _Clock(DateTime(2026, 12, 30));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      c.now = DateTime(2027, 1, 2);
      _play(s, c, _t('b'), const Duration(minutes: 2));
      await _written();
      final raw = jsonDecode((await _stored(ReplayArchive.storageKey))!)
          as Map<String, dynamic>;
      (raw['years'] as Map<String, dynamic>)['2026'] = 'torn';
      await _store(ReplayArchive.storageKey, jsonEncode(raw));
      final next = await _open(c);
      expect(year(next, 2026).ms, 3 * 60000);
      expect(year(next, 2027).ms, 2 * 60000);
    });

    test('the songs kept are bounded, the counts are not', () {
      final a = ReplayArchive();
      final tracks = <String, ListenedTrack>{};
      final records = <PlayRecord>[];
      var at = DateTime(2026, 1, 1, 12).millisecondsSinceEpoch;
      void add(String id, int times) {
        tracks[id] = ListenedTrack.of(_t(id, artist: 'Artist $id'));
        for (var i = 0; i < times; i++) {
          records.add(PlayRecord(startMs: at += 1000, ms: 60000, trackId: id));
        }
      }

      add('favourite', 20);
      for (var i = 0; i < 2000; i++) {
        add('once$i', 1);
        a.fold(records, tracks);
      }
      final y = a.years[2026]!;
      expect(y.songs.length,
          lessThanOrEqualTo(ArchiveLimit.songs.keep + ArchiveLimit.songs.slack));
      expect(y.artists.length, lessThanOrEqualTo(400));
      expect(y.songs['favourite']!.plays, 20);
      expect(y.songs, contains('once1999'), reason: 'the latest survive');
      expect(y.seenSongs, hasLength(2001));
      expect(y.plays, 2020);
      expect(y.encode().length, lessThan(200000));
    });

    test('a finished year is cut further when the next one starts', () {
      final a = ReplayArchive();
      final tracks = <String, ListenedTrack>{};
      final records = <PlayRecord>[];
      var at = DateTime(2026, 6, 1).millisecondsSinceEpoch;
      for (var i = 0; i < 400; i++) {
        tracks['s$i'] = ListenedTrack.of(_t('s$i'));
        records.add(PlayRecord(startMs: at += 1000, ms: 60000, trackId: 's$i'));
      }
      a.fold(records, tracks);
      expect(a.years[2026]!.songs, hasLength(400));
      records.add(PlayRecord(
          startMs: DateTime(2027, 1, 2).millisecondsSinceEpoch,
          ms: 60000,
          trackId: 's0'));
      a.fold(records, tracks);
      expect(a.years[2026]!.songs, hasLength(ArchiveLimit.pastSongs.keep));
      expect(a.years[2026]!.seenSongs, hasLength(400));
      expect(a.years[2027]!.songs, hasLength(1));
    });

    test('everything survives being written and read', () async {
      final c = _Clock(DateTime(2026, 5, 3, 23));
      final s = await _open(c);
      _play(s, c, _t('a', artist: 'X & Y', genre: 'Pop'),
          const Duration(minutes: 3));
      await _written();
      final was = year(s, 2026);
      final next = await _open(c);
      final now = year(next, 2026);
      expect(now.encode(), was.encode());
      expect(now.artists.keys, ['x', 'y']);
      expect(now.genres['pop']!.plays, 1);
      expect(now.hourMs[23], 3 * _min);
      expect(now.weekdayMs[DateTime(2026, 5, 3).weekday - 1], 3 * _min);
    });
  });

  group('New Year and the calendar', () {
    test('a song playing over midnight is split between the years', () async {
      final c = _Clock(DateTime(2026, 12, 31, 23, 58));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 5));
      expect(year(s, 2026).ms, 2 * _min);
      expect(year(s, 2027).ms, 3 * _min);
      expect(year(s, 2026).monthMs[11], 2 * _min);
      expect(year(s, 2027).monthMs[0], 3 * _min);
    });

    test('paused before midnight and resumed after is the new year', () async {
      final c = _Clock(DateTime(2026, 12, 31, 23, 50));
      final s = await _open(c);
      s.onTrackChanged(_t('a'));
      s.onPlayingChanged(true);
      c.advance(const Duration(minutes: 1));
      s.onPlayingChanged(false);
      c.now = DateTime(2027, 1, 1, 0, 10);
      s.onPlayingChanged(true);
      c.advance(const Duration(minutes: 2));
      s.onPlayingChanged(false);
      expect(year(s, 2026).ms, _min);
      expect(year(s, 2027).ms, 2 * _min);
    });

    test('the year is the local one, on both sides of the boundary', () async {
      await _store(
          ListeningStats.logKey,
          _log([
            (DateTime(2026, 12, 31, 23, 59, 59), _min, 'a'),
            (DateTime(2027, 1, 1, 0, 0, 0), 2 * _min, 'b'),
          ]));
      final s = await _open(_Clock(DateTime(2027, 1, 1, 12)));
      expect(year(s, 2026).ms, _min);
      expect(year(s, 2027).ms, 2 * _min);
      expect(year(s, 2026).hourMs[23], _min);
      expect(year(s, 2027).hourMs[0], 2 * _min);
    });

    test('leap day counts, and a run goes through it', () async {
      await _store(
          ListeningStats.logKey,
          _log([
            for (final d in [
              DateTime(2028, 2, 28, 10),
              DateTime(2028, 2, 29, 10),
              DateTime(2028, 3, 1, 10),
              DateTime(2028, 12, 31, 10),
            ])
              (d, 2 * _min, 'a'),
          ]));
      final c = _Clock(DateTime(2029, 1, 5));
      final s = await _open(c);
      expect(year(s, 2028).dayMs.keys, containsAll([58, 59, 60, 365]));
      final recap =
          ReplaySummary.of(s, ReplayPeriod.year, now: c.now, year: 2028).recap!;
      expect(recap.listeningDays, 4);
      expect(recap.longestStreak, 3);
      expect(recap.ongoing, isFalse);
    });

    test('a year begun late says since when; a full one does not', () async {
      await _store(
          ListeningStats.logKey,
          _log([
            (DateTime(2026, 3, 14, 10), 5 * _min, 'a'),
            (DateTime(2027, 1, 1, 10), 5 * _min, 'a'),
          ]));
      final c = _Clock(DateTime(2027, 1, 2));
      final s = await _open(c);
      YearRecap recap(int y) =>
          ReplaySummary.of(s, ReplayPeriod.year, now: c.now, year: y).recap!;
      expect(recap(2026).partialSince, DateTime(2026, 3, 14, 10));
      expect(recap(2027).partialSince, isNull);
    });

    test('a year with nothing is empty and not offered', () async {
      final c = _Clock(DateTime(2026, 5, 3));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(seconds: 20));
      expect(s.years, isEmpty);
      final r = ReplaySummary.of(s, ReplayPeriod.year, now: c.now, year: 2025);
      expect(r.isEmpty, isTrue);
      expect(r.label, '2025');
      expect(r.recap, isNull);
    });
  });

  group('the year summary', () {
    test('ranks, and shows the song still playing', () async {
      final c = _Clock(DateTime(2026, 5, 3, 10));
      final s = await _open(c);
      _play(s, c, _t('a'), const Duration(minutes: 3));
      s.onTrackChanged(_t('b', artist: 'B', album: 'Other'));
      s.onPlayingChanged(true);
      c.advance(const Duration(minutes: 10));
      final r = ReplaySummary.of(s, ReplayPeriod.year, now: c.now);
      expect(r.minutes, 13);
      expect(r.topSongs.map((e) => e.key), ['b', 'a']);
      expect(r.topSongs.first.track!.trackName, 'Song b');
      expect(year(s, 2026).ms, 3 * _min, reason: 'only shown, not kept');
    });

    test('all time adds the years together', () async {
      await _store(
          ListeningStats.logKey,
          _log([
            (DateTime(2025, 6, 1), 2 * _min, 'a'),
            (DateTime(2026, 6, 1), 3 * _min, 'a'),
            (DateTime(2026, 6, 2), 3 * _min, 'b'),
          ]));
      final c = _Clock(DateTime(2026, 7, 1));
      final s = await _open(c);
      final r = ReplaySummary.of(s, ReplayPeriod.allTime, now: c.now);
      expect(r.minutes, 8);
      expect(r.plays, 3);
      expect(r.distinctSongs, 2);
      expect(r.topSongs.first.key, 'a');
      expect(r.topSongs.first.plays, 2);
      expect(r.recap, isNull);
    });
  });

  group('the habit', () {
    /// A year of [plays] plays of five minutes, one a day.
    ArchiveYear made({
      int plays = 100,
      int Function(int i)? hour,
      String Function(int i)? artist,
      String Function(int i)? song,
      DateTime Function(int i)? day,
    }) {
      final y = ArchiveYear(2026);
      for (var i = 0; i < plays; i++) {
        final at = day?.call(i) ??
            // Weekdays only, spread over the year.
            DateTime(2026, 1, 5 + (i ~/ 5) * 7 + i % 5);
        final id = song?.call(i) ?? 's$i';
        y.add(
          PlayRecord(
              startMs: DateTime(at.year, at.month, at.day,
                      hour?.call(i) ?? 12 + i % 8)
                  .millisecondsSinceEpoch,
              ms: 5 * _min,
              trackId: id),
          ListenedTrack.of(
              _t(id, artist: artist?.call(i) ?? 'artist ${i % 20}')),
        );
      }
      return y;
    }

    ListeningHabit? habit(ArchiveYear y) => ListeningPersonality.of(y,
            listeningDays: y.dayMs.length)
        ?.habit;

    test('too little says nothing', () {
      expect(habit(made(plays: 40)), isNull, reason: 'plays');
      expect(habit(made(day: (_) => DateTime(2026, 3, 3))), isNull,
          reason: 'one day');
    });

    test('night', () {
      expect(habit(made(hour: (i) => i < 45 ? 23 : 14)), ListeningHabit.night);
      expect(habit(made(hour: (i) => i < 39 ? 2 : 14)),
          ListeningHabit.allRounder);
    });

    test('morning', () {
      expect(habit(made(hour: (i) => i < 60 ? 7 : 14)), ListeningHabit.morning);
    });

    test('weekend', () {
      // 3 January 2026 is a Saturday.
      expect(
          habit(made(
              day: (i) => i < 60
                  ? DateTime(2026, 1, 3 + 7 * (i % 26))
                  : DateTime(2026, 1, 5 + 7 * (i % 26)))),
          ListeningHabit.weekend);
    });

    test('loyal to a few', () {
      final y = made(artist: (i) => i < 80 ? 'fav ${i % 5}' : 'other $i');
      expect(habit(y), ListeningHabit.loyal);
      expect(
          ListeningPersonality.of(y, listeningDays: 100)!.reason,
          'Five artists made up 80% of your listening.');
    });

    test('on repeat', () {
      expect(habit(made(song: (i) => i < 60 ? 'fav${i % 10}' : 's$i')),
          ListeningHabit.repeat);
    });

    test('explorer', () {
      expect(habit(made(artist: (i) => 'artist $i')), ListeningHabit.explorer);
    });

    test('the strongest habit is the one named', () {
      // Night at 45% is a little over; loyal at 100% is far over.
      expect(
          habit(made(
              hour: (i) => i < 45 ? 23 : 14,
              artist: (i) => 'fav ${i % 12 == 0 ? i % 5 + 5 : i % 5}')),
          ListeningHabit.loyal);
    });
  });
}
