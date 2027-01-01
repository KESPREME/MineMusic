// What a whole year adds to Replay: the month arc, days and streak, and one
// habit worth naming. Pure, and only from this phone's own totals: never a
// comparison with anybody else, and never skips.

import 'package:flutter/foundation.dart';

import 'replay_archive.dart';
import 'replay_summary.dart';

/// A year needs this much before the story says more about it than its totals.
abstract final class RecapThresholds {
  /// The month arc needs this many months with a minute or more.
  static const int months = 3;

  /// The days page needs this many listening days.
  static const int days = 7;

  /// A habit is only named from this much listening.
  static const int habitMinutes = 300;
  static const int habitPlays = 50;
  static const int habitDays = 14;

  /// Night is 22:00 to 04:59: 7 hours, 29% of the clock.
  static const double night = .40;

  /// Morning is 05:00 to 09:59: 5 hours, 21% of the clock.
  static const double morning = .40;

  /// Saturday and Sunday: 2 days, 29% of the week.
  static const double weekend = .45;

  /// The five most heard artists, of at least [loyalArtists] heard.
  static const double loyal = .60;
  static const int loyalArtists = 10;

  /// The ten most heard songs, of at least [repeatSongs] heard.
  static const double repeat = .40;
  static const int repeatSongs = 40;

  /// Many artists and no few of them in charge.
  static const double explorerTopFive = .30;
  static const int explorerArtists = 60;
}

enum ListeningHabit {
  night('Night listener'),
  morning('Early listener'),
  weekend('Weekend listener'),
  loyal('Loyal to a few'),
  repeat('On repeat'),
  explorer('Explorer'),
  allRounder('All-rounder');

  const ListeningHabit(this.title);
  final String title;
}

/// The habit of a year and the number it rests on.
@immutable
class ListeningPersonality {
  const ListeningPersonality(this.habit, this.reason);

  final ListeningHabit habit;
  final String reason;

  String get title => habit.title;

  /// Null when the year is too small to say. With several habits true, the one
  /// furthest past its threshold (as a part of the room above it) is named;
  /// with none, "All-rounder".
  static ListeningPersonality? of(ArchiveYear y, {required int listeningDays}) {
    if (y.ms < RecapThresholds.habitMinutes * Duration.millisecondsPerMinute ||
        y.plays < RecapThresholds.habitPlays ||
        listeningDays < RecapThresholds.habitDays) {
      return null;
    }

    double share(int part) => part >= y.ms ? 1 : part / y.ms;
    int top(Map<String, ArchiveItem> items, int n) =>
        (items.values.map((e) => e.ms).toList()..sort((a, b) => b - a))
            .take(n)
            .fold(0, (a, b) => a + b);
    var night = 0, morning = 0;
    for (var h = 0; h < 24; h++) {
      if (h >= 22 || h < 5) night += y.hourMs[h];
      if (h >= 5 && h < 10) morning += y.hourMs[h];
    }
    final weekend = y.weekdayMs[5] + y.weekdayMs[6];
    final artists = y.seenArtists.length;
    final songs = y.seenSongs.length;
    final topFive = share(top(y.artists, 5));
    final topTen = share(top(y.songs, 10));
    String pct(double v) => '${(v * 100).floor()}%';

    final found = <(double, ListeningPersonality)>[];
    void over(double value, double floor, ListeningHabit habit, String why) {
      if (value >= floor) {
        found.add(
            ((value - floor) / (1 - floor), ListeningPersonality(habit, why)));
      }
    }

    over(share(night), RecapThresholds.night, ListeningHabit.night,
        '${pct(share(night))} of your listening was between 10\u00A0PM and 5\u00A0AM.');
    over(share(morning), RecapThresholds.morning, ListeningHabit.morning,
        '${pct(share(morning))} of your listening was between 5 and 10\u00A0AM.');
    over(
        share(weekend),
        RecapThresholds.weekend,
        ListeningHabit.weekend,
        '${pct(share(weekend))} of your listening was on Saturdays and '
        'Sundays.');
    if (artists >= RecapThresholds.loyalArtists) {
      over(topFive, RecapThresholds.loyal, ListeningHabit.loyal,
          'Five artists made up ${pct(topFive)} of your listening.');
    }
    if (songs >= RecapThresholds.repeatSongs) {
      over(topTen, RecapThresholds.repeat, ListeningHabit.repeat,
          'Ten songs made up ${pct(topTen)} of your listening.');
    }
    if (artists >= RecapThresholds.explorerArtists &&
        topFive <= RecapThresholds.explorerTopFive) {
      found.add((
        (RecapThresholds.explorerTopFive - topFive) /
            RecapThresholds.explorerTopFive,
        ListeningPersonality(
            ListeningHabit.explorer,
            'You heard $artists artists, and the five biggest were only '
            '${pct(topFive)} of your time.'),
      ));
    }
    if (found.isEmpty) {
      return const ListeningPersonality(ListeningHabit.allRounder,
          'No one hour, artist or song took over your year.');
    }
    found.sort((a, b) => b.$1.compareTo(a.$1));
    return found.first.$2;
  }
}

@immutable
class YearRecap {
  const YearRecap({
    required this.year,
    required this.ongoing,
    required this.monthMs,
    required this.days,
    required this.longestStreak,
    this.partialSince,
    this.personality,
  });

  final int year;

  /// The year is still running.
  final bool ongoing;

  /// January first.
  final List<int> monthMs;

  /// Days of the year (0 = 1 January) with a minute or more of listening.
  final Set<int> days;

  /// Days in a row, within the year.
  final int longestStreak;

  /// When the record of this year began, if that was after New Year's Day.
  final DateTime? partialSince;
  final ListeningPersonality? personality;

  int get listeningDays => days.length;

  /// Said wherever a year that was not recorded whole is shown.
  String? get sinceLine {
    final s = partialSince;
    return s == null
        ? null
        : 'Recorded on this phone since ${s.day} '
            '${ReplaySummary.monthName(s.month)} ${s.year}.';
  }

  int get monthsWithListening =>
      monthMs.where((ms) => ms >= Duration.millisecondsPerMinute).length;

  /// 1 to 12; the earliest of equals.
  int get bestMonth {
    var best = 0;
    for (var i = 1; i < 12; i++) {
      if (monthMs[i] > monthMs[best]) best = i;
    }
    return best + 1;
  }

  bool get hasMonthArc => monthsWithListening >= RecapThresholds.months;
  bool get hasDays => listeningDays >= RecapThresholds.days;

  static int longestRun(Set<int> days) {
    var longest = 0;
    for (final d in days) {
      if (days.contains(d - 1)) continue;
      var n = 1;
      while (days.contains(d + n)) {
        n++;
      }
      if (n > longest) longest = n;
    }
    return longest;
  }

  static YearRecap of(ArchiveYear y,
      {required DateTime now, required DateTime? since}) {
    final days = {
      for (final e in y.dayMs.entries)
        if (e.value >= Duration.millisecondsPerMinute) e.key,
    };
    return YearRecap(
      year: y.year,
      ongoing: y.year == now.year,
      monthMs: List.unmodifiable(y.monthMs),
      days: days,
      longestStreak: longestRun(days),
      partialSince: since != null &&
              since.year == y.year &&
              (since.month > 1 || since.day > 1)
          ? since
          : null,
      personality: ListeningPersonality.of(y, listeningDays: days.length),
    );
  }
}
