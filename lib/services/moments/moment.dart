import 'package:flutter/foundation.dart' show immutable;

/// What the one card on Home can be about.
enum MomentKind {
  newYear,
  valentines,
  holi,
  worldMusicDay,
  independenceDay,
  diwali,
  christmas,
  republicDay,
  yearInReview,
}

@immutable
class Moment {
  const Moment(this.kind, this.year, {this.eve = false});

  final MomentKind kind;

  /// The year of the event: the one being welcomed for New Year, the one
  /// looked back on for the year in review.
  final int year;

  /// The evening before.
  final bool eve;

  /// What a dismissal remembers: this event, this year.
  String get id => '${kind.name}:$year';

  @override
  bool operator ==(Object other) =>
      other is Moment &&
      other.kind == kind &&
      other.year == year &&
      other.eve == eve;

  @override
  int get hashCode => Object.hash(kind, year, eve);

  @override
  String toString() => eve ? '$id (eve)' : id;
}
