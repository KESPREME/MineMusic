// The reviewed table of dates. Nothing here is worked out from a calendar
// rule: a festival that moves is listed year by year, and a year that is not
// listed shows nothing. Add a year only when two sources agree on it.

import 'moment.dart';

/// The one country with dates of its own so far.
const String kIndia = 'IN';

class MomentDate {
  const MomentDate(
    this.kind,
    this.month,
    this.day, {
    this.year,
    this.country,
    this.eve = false,
    required this.source,
  });

  final MomentKind kind;
  final int month;
  final int day;

  /// Null: the same day every year.
  final int? year;

  /// Null: everywhere. Else only where the phone is set to this country.
  final String? country;

  /// The card also shows the evening before.
  final bool eve;

  final String source;

  bool falls(DateTime date, String? where) =>
      date.month == month &&
      date.day == day &&
      (year == null || date.year == year) &&
      (country == null || country == where?.toUpperCase());
}

// Checked on 2027-01-01.
const String _holiSources =
    'timeanddate.com/holidays/india/holi and publicholidays.in/holi; '
    'the national day, some states mark the day after in 2027';
const String _diwaliSources =
    'timeanddate.com/holidays/india/diwali and en.wikipedia.org/wiki/Diwali';

const List<MomentDate> kMomentDates = [
  MomentDate(MomentKind.newYear, 1, 1,
      eve: true, source: 'Gregorian calendar'),
  MomentDate(MomentKind.valentines, 2, 14, source: 'Fixed date'),
  MomentDate(MomentKind.worldMusicDay, 6, 21,
      source: 'Fete de la Musique, every 21 June since 1982'),
  MomentDate(MomentKind.christmas, 12, 25, eve: true, source: 'Fixed date'),
  MomentDate(MomentKind.republicDay, 1, 26,
      country: kIndia, source: 'Constitution in force 26 January 1950'),
  MomentDate(MomentKind.independenceDay, 8, 15,
      country: kIndia, source: 'Independence on 15 August 1947'),
  MomentDate(MomentKind.holi, 3, 22,
      year: 2027, country: kIndia, eve: true, source: _holiSources),
  MomentDate(MomentKind.holi, 3, 11,
      year: 2028, country: kIndia, eve: true, source: _holiSources),
  MomentDate(MomentKind.diwali, 10, 29,
      year: 2027, country: kIndia, eve: true, source: _diwaliSources),
  MomentDate(MomentKind.diwali, 10, 17,
      year: 2028, country: kIndia, eve: true, source: _diwaliSources),
];
