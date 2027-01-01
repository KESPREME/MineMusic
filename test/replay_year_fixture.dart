// A made-up year of listening, shared by the year-in-review tests.

import 'dart:convert';

import 'package:music_streaming_app/services/listening_stats.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _artists = [
  'Tame Impala', 'Arijit Singh', 'The Weeknd', 'Prateek Kuhad', 'Fred again..',
  'Billie Eilish', 'A. R. Rahman', 'Daft Punk', 'Frank Ocean', 'Anuv Jain', //
  'Justice', 'Bonobo', 'Lorde', 'Khruangbin', 'Mitski',
];

const _titles = [
  'The Less I Know the Better', 'Let It Happen', 'Kesariya', 'Nights', //
  'Starboy', 'cold/mess', 'Delilah', 'Birds of a Feather', 'Kun Faya Kun',
  'Digital Love', 'Kerala', 'Husn', 'Ribs', 'Texas Sun', 'Nobody',
];

/// The track ids of the fixture are `t0`..`t59`; `t0` to `t4` are heard most.
String artOf(int track) => 'https://art.example.com/${track % 12}.jpg';

/// Half at 11 PM, the rest through the day.
int hourOf(int n) => n % 2 == 0 ? 23 : 9 + (n % 11);

/// Writes a log for [year]: listening on most days from [from], mostly at night,
/// a few favourite songs far above the rest.
Future<void> seedYear(int year,
    {int fromMonth = 1,
    int fromDay = 1,
    int untilMonth = 12,
    int artists = 15,
    String Function(int track) art = artOf,
    List<String> genres = const ['Pop', 'Indie', 'Electronic'],
    int Function(int n) hour = hourOf}) async {
  final plays = <List<Object>>[];
  final start = DateTime(year, fromMonth, fromDay);
  final end = DateTime(year, untilMonth + 1);
  var n = 0;
  for (var d = 0;; d++) {
    final day = DateTime(start.year, start.month, start.day + d);
    if (!day.isBefore(end)) break;
    // A day off now and then, and one long unbroken run in spring.
    if (d % 9 == 8 && !(day.month == 3 || day.month == 4)) continue;
    final count = 3 + (day.month * 5 % 7) + (d % 3);
    for (var i = 0; i < count; i++, n++) {
      final track = n % 3 == 0 ? (n ~/ 3) % 5 : (n * 7) % 60;
      plays.add([
        DateTime(day.year, day.month, day.day, hour(n), i % 60)
                .millisecondsSinceEpoch ~/
            1000,
        200000 + (n % 5) * 10000,
        't$track',
      ]);
    }
  }
  final prefs = await SharedPreferences.getInstance();
  final old = prefs.getString(ListeningStats.logKey);
  final before = old == null
      ? const <Object>[]
      : (jsonDecode(old) as Map<String, dynamic>)['plays'] as List<dynamic>;
  await prefs.setString(
      ListeningStats.logKey,
      jsonEncode({
        'v': 1,
        'tracks': {
          for (var t = 0; t < 60; t++)
            't$t': {
              't': t < _titles.length ? _titles[t] : '${_titles[t % 15]} II',
              'a': _artists[t % artists],
              'l': 'Album ${t % 12}',
              'u': art(t),
              if (genres.isNotEmpty) 'g': genres[t % genres.length],
            },
        },
        'plays': [...before, ...plays],
      }));
}

/// A listener whose log is the fixture's.
Future<ListeningStats> yearListener(DateTime now) async {
  final stats = ListeningStats(clock: () => now);
  await stats.load();
  await Future<void>.delayed(const Duration(milliseconds: 20));
  return stats;
}
