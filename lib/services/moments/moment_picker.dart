// Which moment is due. Pure: the clock, country and dismissals come in.

import 'moment.dart';
import 'moment_dates.dart';

/// The festival of [now]'s date: on its day, or the evening before it.
/// A day of its own wins over another's eve.
List<Moment> festivalsOn(DateTime now, String? country) {
  final today = DateTime(now.year, now.month, now.day);
  // By the calendar, not by 24 hours: a clock change must not skip a day.
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  return [
    for (final date in kMomentDates)
      if (date.falls(today, country)) Moment(date.kind, today.year),
    for (final date in kMomentDates)
      if (date.eve && date.falls(tomorrow, country))
        Moment(date.kind, tomorrow.year, eve: true),
  ];
}

/// The one card to show, or none. The year in review comes before a festival
/// except on the festival's own day.
Moment? pickMoment({
  required DateTime now,
  String? country,
  int? readyYear,
  required bool Function(Moment) dismissed,
}) {
  final festivals = festivalsOn(now, country);
  final ranked = [
    ...festivals.where((m) => !m.eve),
    if (readyYear != null) Moment(MomentKind.yearInReview, readyYear),
    ...festivals.where((m) => m.eve),
  ];
  for (final moment in ranked) {
    if (!dismissed(moment)) return moment;
  }
  return null;
}
