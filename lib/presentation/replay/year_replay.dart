// THE YEAR IN REVIEW, for whoever wants to offer it (the Home card):
//
//   final year = await yearReadyToReview(DateTime.now());
//   if (year != null) { ... openYearReplay(context, year) ... }

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/music_provider.dart';
import '../../services/replay/replay_archive.dart';
import '../../services/replay/replay_recap.dart';
import '../../services/replay/replay_summary.dart';
import '../../widgets/themed_extra_screens.dart';

/// "Enough listening" to be told a year is ready: two hours, thirty counted
/// plays and five different days.
abstract final class YearReady {
  static const int minutes = 120;
  static const int plays = 30;
  static const int days = 5;

  static bool isEnough(ArchiveYear y) =>
      y.ms >= minutes * Duration.millisecondsPerMinute &&
      y.plays >= plays &&
      YearRecap.of(y, now: DateTime(y.year), since: null).listeningDays >= days;
}

/// The year to offer on [now]: this one through December, last year through
/// January. Null in other months, or when there is not enough (see [YearReady]).
/// Reads what is stored, so it needs no player; it does not throw. A year once
/// ready stays so, and its totals are not read again.
Future<int?> yearReadyToReview(DateTime now) async {
  final year = yearToReview(now);
  if (year == null) return null;
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getInt(ReplayArchive.readyKey) == year) return year;
  final kept = (await ReplayArchive.storedYears())[year];
  if (kept == null || !YearReady.isEnough(kept)) return null;
  await prefs.setInt(ReplayArchive.readyKey, year);
  return year;
}

/// Opens Replay at [year] in the theme in use, with its story playing over it.
/// A year with nothing to tell opens the page alone.
Future<void> openYearReplay(BuildContext context, int year) async {
  final stats = context.read<MusicProvider>().listeningStats;
  if (!stats.isLoaded) await stats.load();
  if (!context.mounted) return;
  final summary =
      ReplaySummary.of(stats, ReplayPeriod.year, year: year);
  await ThemedReplayScreen.open(context,
      year: year, story: summary.isEmpty ? null : summary);
}
