// What each card says, and what its button looks for.

import 'moment.dart';

class MomentCopy {
  const MomentCopy(this.title, this.action, [this.query]);

  final String title;
  final String action;

  /// The songs searched for. Null: the card opens something instead.
  final String? query;

  static MomentCopy of(Moment m) => switch (m.kind) {
        MomentKind.newYear => m.eve
            ? const MomentCopy(
                "New Year's Eve", 'Play party songs', 'new year party songs')
            : const MomentCopy(
                'Happy New Year', 'Play upbeat songs', 'feel good hits'),
        MomentKind.valentines => const MomentCopy(
            "Happy Valentine's Day", 'Play love songs', 'romantic love songs'),
        MomentKind.holi => MomentCopy(m.eve ? 'Holi is tomorrow' : 'Happy Holi',
            'Play Holi songs', 'holi songs'),
        MomentKind.worldMusicDay => const MomentCopy(
            'Happy World Music\u00a0Day', 'Play a world mix', 'world music mix'),
        MomentKind.independenceDay => const MomentCopy('Happy Independence\u00a0Day',
            'Play patriotic songs', 'desh bhakti songs'),
        MomentKind.diwali => MomentCopy(
            m.eve ? 'Diwali is tomorrow' : 'Happy Diwali',
            'Play festive songs',
            'diwali songs'),
        MomentKind.christmas => MomentCopy(
            m.eve ? "It's Christmas Eve" : 'Merry Christmas',
            'Play Christmas songs',
            'christmas songs'),
        MomentKind.republicDay => const MomentCopy(
            'Happy Republic\u00a0Day', 'Play patriotic songs', 'desh bhakti songs'),
        MomentKind.yearInReview =>
          MomentCopy('Your ${m.year} in music', 'See your year'),
      };
}
