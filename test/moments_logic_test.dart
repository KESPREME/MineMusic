import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/moments/moment.dart';
import 'package:music_streaming_app/services/moments/moment_copy.dart';
import 'package:music_streaming_app/services/moments/moment_dates.dart';
import 'package:music_streaming_app/services/moments/moment_picker.dart';
import 'package:music_streaming_app/services/moments/moments_controller.dart';
import 'package:music_streaming_app/services/moments/year_in_review_hook.dart';
import 'package:shared_preferences/shared_preferences.dart';

Moment? _pick(DateTime now,
        {String? country = 'IN', int? year, Set<String> gone = const {}}) =>
    pickMoment(
        now: now,
        country: country,
        readyYear: year,
        dismissed: (m) => gone.contains(m.id));

YearInReviewHook _year(Future<int?> Function(DateTime) ready) =>
    YearInReviewHook(yearReady: ready, openYear: (_, __) {});

void main() {
  group('the table', () {
    test('fixed days show everywhere', () {
      for (final country in ['IN', 'US', null]) {
        expect(_pick(DateTime(2031, 1, 1), country: country),
            const Moment(MomentKind.newYear, 2031));
        expect(_pick(DateTime(2031, 12, 31), country: country),
            const Moment(MomentKind.newYear, 2032, eve: true));
        expect(_pick(DateTime(2031, 2, 14), country: country)?.kind,
            MomentKind.valentines);
        expect(_pick(DateTime(2031, 6, 21), country: country)?.kind,
            MomentKind.worldMusicDay);
        expect(_pick(DateTime(2031, 12, 24), country: country),
            const Moment(MomentKind.christmas, 2031, eve: true));
        expect(_pick(DateTime(2031, 12, 25), country: country),
            const Moment(MomentKind.christmas, 2031));
      }
    });

    test('ordinary days have no card', () {
      for (final day in [
        DateTime(2027, 1, 2),
        DateTime(2027, 2, 13),
        DateTime(2027, 6, 22),
        DateTime(2027, 12, 26),
        DateTime(2027, 12, 30),
      ]) {
        expect(_pick(day), isNull, reason: '$day');
      }
    });

    test('the moving festivals: on the day and the eve only', () {
      for (final (kind, date) in [
        (MomentKind.holi, DateTime(2027, 3, 22)),
        (MomentKind.holi, DateTime(2028, 3, 11)),
        (MomentKind.diwali, DateTime(2027, 10, 29)),
        (MomentKind.diwali, DateTime(2028, 10, 17)),
      ]) {
        final eve = DateTime(date.year, date.month, date.day - 1);
        expect(_pick(date), Moment(kind, date.year));
        expect(_pick(eve), Moment(kind, date.year, eve: true));
        expect(_pick(DateTime(date.year, date.month, date.day - 2)), isNull);
        expect(_pick(DateTime(date.year, date.month, date.day + 1)), isNull);
      }
    });

    test('India\'s days only for India', () {
      for (final date in [
        DateTime(2027, 1, 26),
        DateTime(2027, 3, 22),
        DateTime(2027, 8, 15),
        DateTime(2027, 10, 29),
      ]) {
        expect(_pick(date, country: 'IN'), isNotNull);
        expect(_pick(date, country: 'in'), isNotNull);
        expect(_pick(date, country: 'US'), isNull);
        expect(_pick(date, country: null), isNull);
      }
    });

    test('an unlisted year shows nothing', () {
      for (final date in [
        DateTime(2026, 11, 8),
        DateTime(2029, 3, 1),
        DateTime(2029, 11, 5),
        DateTime(2030, 10, 26),
        // The same day of another year is not a festival.
        DateTime(2029, 10, 29),
      ]) {
        expect(_pick(date), isNull, reason: '$date');
      }
    });

    test('every moving date is listed once, with a source', () {
      final seen = <String>{};
      for (final d in kMomentDates) {
        expect(d.source, isNotEmpty);
        expect(seen.add('${d.kind.name}:${d.year}'), isTrue, reason: '$d');
      }
    });

    test('the clock of the day does not matter', () {
      expect(_pick(DateTime(2027, 10, 29, 0, 0))?.eve, isFalse);
      expect(_pick(DateTime(2027, 10, 28, 23, 59, 59))?.eve, isTrue);
    });
  });

  group('priority', () {
    const review = Moment(MomentKind.yearInReview, 2027);

    test('a ready year comes on an ordinary day', () {
      expect(_pick(DateTime(2027, 12, 10), year: 2027), review);
    });

    test('a festival wins only on its own day', () {
      expect(_pick(DateTime(2027, 12, 24), year: 2027), review);
      expect(_pick(DateTime(2027, 12, 25), year: 2027)?.kind,
          MomentKind.christmas);
      expect(_pick(DateTime(2027, 12, 31), year: 2027), review);
      expect(_pick(DateTime(2028, 1, 1), year: 2027)?.kind, MomentKind.newYear);
    });

    test('one card: a dismissed one lets the next through, never both', () {
      expect(
          _pick(DateTime(2027, 12, 24), year: 2027, gone: {'yearInReview:2027'})
              ?.kind,
          MomentKind.christmas);
      expect(
          _pick(DateTime(2027, 12, 24),
              year: 2027, gone: {'yearInReview:2027', 'christmas:2027'}),
          isNull);
    });

    test('a dismissal is for that event and year', () {
      const gone = {'christmas:2027'};
      expect(_pick(DateTime(2027, 12, 24), gone: gone), isNull);
      expect(_pick(DateTime(2027, 12, 25), gone: gone), isNull);
      expect(_pick(DateTime(2028, 12, 25), gone: gone), isNotNull);
      // New Year's Eve and New Year's Day are one event.
      expect(_pick(DateTime(2028, 1, 1), gone: {'newYear:2028'}), isNull);
      expect(_pick(DateTime(2027, 12, 31), gone: {'newYear:2028'}), isNull);
    });
  });

  test('every moment has words and, but for the year, songs to look for', () {
    for (final kind in MomentKind.values) {
      for (final eve in [false, true]) {
        final copy = MomentCopy.of(Moment(kind, 2027, eve: eve));
        expect(copy.title, isNot(contains('!')));
        expect(copy.action, isNotEmpty);
        expect(copy.query == null, kind == MomentKind.yearInReview);
      }
    }
  });

  group('controller', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    MomentsController make(DateTime Function() clock,
            {YearInReviewHook year = kYearInReview,
            String Function()? country,
            String preview = ''}) =>
        MomentsController(
            clock: clock,
            country: country ?? () => 'IN',
            year: year,
            preview: preview);

    test('says nothing before it has read the dismissals', () async {
      SharedPreferences.setMockInitialValues({
        MomentsController.dismissedKey: ['diwali:2027'],
      });
      final c = make(() => DateTime(2027, 10, 29));
      expect(c.current, isNull);
      expect(c.evaluate(), isNull);
      await c.load();
      expect(c.current, isNull);
    });

    test('a dismissal is kept for good', () async {
      final c = make(() => DateTime(2027, 10, 29));
      await c.load();
      await c.dismiss(c.current!);
      expect(c.current, isNull);
      final again = make(() => DateTime(2027, 10, 29));
      await again.load();
      expect(again.current, isNull);
      final next = make(() => DateTime(2028, 10, 17));
      await next.load();
      expect(next.current?.kind, MomentKind.diwali);
    });

    test('the switch turns all of them off, the year too, and is kept',
        () async {
      var asked = 0;
      final hook = _year((_) async {
        asked++;
        return 2027;
      });
      final c = make(() => DateTime(2027, 10, 29), year: hook);
      await c.load();
      expect(c.current?.kind, MomentKind.diwali);
      await c.setEnabled(false);
      expect(c.current, isNull);
      expect(c.evaluate(), isNull);
      asked = 0;
      final off = make(() => DateTime(2027, 12, 10), year: hook);
      await off.load();
      expect(off.current, isNull);
      expect(asked, 0);
      await off.setEnabled(true);
      expect(off.current?.kind, MomentKind.yearInReview);
    });

    test('no year card with the hook as it ships', () async {
      final c = make(() => DateTime(2027, 12, 10));
      await c.load();
      expect(c.current, isNull);
    });

    test('a year that cannot be asked for costs nothing else', () async {
      final c = make(() => DateTime(2027, 10, 29),
          year: _year((_) async => throw StateError('no stats')));
      await c.load();
      expect(c.current?.kind, MomentKind.diwali);
    });

    testWidgets('a slow year follows the certain answer', (tester) async {
      final answer = Completer<int?>();
      final c = make(() => DateTime(2027, 12, 24),
          year: _year((_) => answer.future));
      unawaited(c.load());
      await tester.pump(const Duration(milliseconds: 300));
      expect(c.current?.kind, MomentKind.christmas);
      answer.complete(2027);
      await tester.pump();
      expect(c.current?.kind, MomentKind.yearInReview);
    });

    testWidgets('midnight, while open', (tester) async {
      var now = DateTime(2027, 10, 27, 23, 59);
      final c = make(() => now);
      await tester.runAsync(c.load);
      c.start();
      // start() arms the timer in the test's clock.
      expect(c.current, isNull);
      now = DateTime(2027, 10, 28, 0, 0, 1);
      await tester.pump(const Duration(minutes: 1, seconds: 2));
      expect(c.current, const Moment(MomentKind.diwali, 2027, eve: true));
      now = DateTime(2027, 10, 29, 0, 0, 1);
      await tester.pump(const Duration(days: 1, seconds: 2));
      expect(c.current, const Moment(MomentKind.diwali, 2027));
      c.dispose();
    });

    testWidgets('holds no timer in the background, looks again on return',
        (tester) async {
      var now = DateTime(2027, 10, 27, 12);
      var country = 'IN';
      final c = make(() => now, country: () => country);
      await tester.runAsync(c.load);
      c.start();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = DateTime(2027, 10, 29, 9);
      await tester.pump(const Duration(days: 3));
      expect(c.current, isNull);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(c.current?.kind, MomentKind.diwali);
      country = 'US';
      c.didChangeLocales(null);
      await tester.pump();
      expect(c.current, isNull);
      c.dispose();
    });

    test('preview shows a card whatever the date', () async {
      expect(previewMoment('diwali_eve', DateTime(2027, 5, 5)),
          const Moment(MomentKind.diwali, 2027, eve: true));
      expect(previewMoment('worldMusicDay', DateTime(2027, 5, 5))?.kind,
          MomentKind.worldMusicDay);
      expect(previewMoment('year', DateTime(2027, 5, 5))?.kind,
          MomentKind.yearInReview);
      expect(previewMoment('nope', DateTime(2027, 5, 5)), isNull);
      final c = make(() => DateTime(2027, 5, 5), preview: 'holi');
      await c.load();
      expect(c.current?.kind, MomentKind.holi);
    });
  });
}
