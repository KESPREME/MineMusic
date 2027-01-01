import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/components/m3_chip.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_share_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_story_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/replay/replay_share_card.dart';
import 'package:music_streaming_app/presentation/replay/year_replay.dart';
import 'package:music_streaming_app/presentation/share_card/share_card.dart';
import 'package:music_streaming_app/presentation/share_card/share_card_renderer.dart';
import 'package:music_streaming_app/presentation/share_card/share_png.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/replay_screen.dart';
import 'package:music_streaming_app/screens/replay_share_screen.dart';
import 'package:music_streaming_app/screens/replay_story_screen.dart';
import 'package:music_streaming_app/services/listening_stats.dart';
import 'package:music_streaming_app/services/replay/replay_summary.dart';
import 'package:music_streaming_app/widgets/replay/recap_charts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'replay_year_fixture.dart';

/// THE YEAR IN REVIEW: choosing a year, the year's own story pages in both
/// themes, the picture to share, and the entry points for the Home card.

class _Player extends ChangeNotifier implements MusicProvider {
  _Player(this.listeningStats);

  @override
  final ListeningStats listeningStats;
  @override
  bool get isPlayerExpanded => false;
  @override
  final playerNavigatorKey = GlobalKey<NavigatorState>();
  @override
  Track? get currentTrack => null;
  @override
  bool get isPlaying => false;

  @override
  bool hideMiniPlayer = false;
  @override
  void setHideMiniPlayer(bool hide) => hideMiniPlayer = hide;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _now = DateTime(2027, 1, 5, 12);

const _yearPages = [
  'intro', 'minutes', 'months', 'song', 'artists', 'albums', 'genres', 'days',
  'pattern', 'personality', 'outro', //
];

Future<ListeningStats> _fullYear(WidgetTester tester,
    {bool withThisYear = false, int fromMonth = 1}) async {
  final stats = await tester.runAsync(() async {
    await seedYear(2026, fromMonth: fromMonth);
    if (withThisYear) await seedYear(2027, untilMonth: 1);
    return yearListener(_now);
  });
  return stats!;
}

ReplaySummary _summary(ListeningStats s, [int year = 2026]) =>
    ReplaySummary.of(s, ReplayPeriod.year, now: _now, year: year);

enum _Theme { glass, m3 }

Future<_Player> _pump(
  WidgetTester tester,
  _Theme theme,
  Widget home,
  ListeningStats stats, {
  Size size = const Size(360, 640),
  double textScale = 1,
  bool reduced = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final player = _Player(stats);
  await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: player,
    child: MaterialApp(
      theme: theme == _Theme.m3
          ? M3Theme.build(
              scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
              black: false)
          : ThemeData.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduced),
        child: child!,
      ),
      home: home,
    ),
  ));
  await tester.pump(const Duration(milliseconds: 600));
  return player;
}

Widget _story(_Theme theme, ReplaySummary s) => theme == _Theme.m3
    ? M3ReplayStoryPage(summary: s, pageDuration: const Duration(seconds: 60))
    : ReplayStoryScreen(summary: s, pageDuration: const Duration(seconds: 60));

Future<void> _turn(WidgetTester tester, Size size) async {
  await tester.tapAt(Offset(size.width - 20, size.height / 2));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a full year has every page; a sparse one leaves them out',
      (tester) async {
    final full = await _fullYear(tester);
    expect(ReplayStoryScreen.pagesFor(_summary(full)), _yearPages);

    SharedPreferences.setMockInitialValues({});
    // Ten days of one month: days, but no month arc and no habit.
    final sparse = await tester.runAsync(() async {
      await seedYear(2026, fromMonth: 12, fromDay: 22);
      return yearListener(_now);
    });
    final pages = ReplayStoryScreen.pagesFor(_summary(sparse!));
    expect(pages, contains('days'));
    expect(pages, isNot(contains('months')));
    expect(pages, isNot(contains('personality')));
  });

  for (final theme in _Theme.values) {
    group('${theme.name}:', () {
      for (final scale in const [1.0, 1.5]) {
        testWidgets('every year page fits 360x640 at ${scale}x text',
            (tester) async {
          final stats = await _fullYear(tester, fromMonth: 3);
          const size = Size(360, 640);
          await _pump(tester, theme, _story(theme, _summary(stats)), stats,
              textScale: scale);
          await tester.pump(const Duration(seconds: 2));
          expect(find.textContaining('since 1 March 2026'), findsOneWidget);
          for (var i = 1; i < _yearPages.length; i++) {
            await _turn(tester, size);
            expect(tester.takeException(), isNull, reason: _yearPages[i]);
            if (_yearPages[i] == 'months') {
              expect(find.byType(MonthArc), findsOneWidget);
            }
            if (_yearPages[i] == 'days') {
              expect(find.byType(DayDots), findsOneWidget);
            }
          }
          expect(find.text("That's your 2026."), findsOneWidget);
          expect(find.text('Days with music'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
        });
      }

      testWidgets('a screen reader hears the months and can turn pages',
          (tester) async {
        final handle = tester.ensureSemantics();
        final stats = await _fullYear(tester);
        await _pump(tester, theme, _story(theme, _summary(stats)), stats);
        for (var i = 0; i < 2; i++) {
          tester.semantics.tap(find.semantics.byLabel('Next page'));
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
        }
        expect(find.bySemanticsLabel(RegExp('Listening by month. January')),
            findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        handle.dispose();
      });

      testWidgets('the genres and the hours are said, not only drawn',
          (tester) async {
        final handle = tester.ensureSemantics();
        final stats = await _fullYear(tester);
        const size = Size(360, 640);
        await _pump(tester, theme, _story(theme, _summary(stats)), stats);
        for (var i = 1; i <= _yearPages.indexOf('genres'); i++) {
          await _turn(tester, size);
        }
        expect(find.bySemanticsLabel(RegExp(r'Listening by genre\. \w+ \d+ percent')),
            findsOneWidget);
        await _turn(tester, size);
        await _turn(tester, size); // days, then the hour
        expect(
            find.bySemanticsLabel(
                RegExp(r'Listening by hour of the day\. Most around 11 PM')),
            findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        handle.dispose();
      });

      testWidgets('fits with no covers and a few days of one artist',
          (tester) async {
        final stats = await tester.runAsync(() async {
          await seedYear(2026,
              fromMonth: 12, fromDay: 22, artists: 1, art: (_) => '');
          return yearListener(_now);
        });
        const size = Size(360, 640);
        final s = _summary(stats!);
        await _pump(tester, theme, _story(theme, s), stats, textScale: 1.5);
        final pages = ReplayStoryScreen.pagesFor(s);
        for (var i = 1; i < pages.length; i++) {
          await _turn(tester, size);
          expect(tester.takeException(), isNull, reason: pages[i]);
        }
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('with animations off the pages are stills', (tester) async {
        final stats = await _fullYear(tester);
        const size = Size(360, 640);
        await _pump(tester, theme, _story(theme, _summary(stats)), stats,
            reduced: true);
        await _turn(tester, size);
        await _turn(tester, size); // months
        final chart = find.descendant(
            of: find.byType(MonthArc), matching: find.byType(CustomPaint));
        final dynamic painter = tester.widget<CustomPaint>(chart).painter;
        expect((painter.grow as Animation<double>).value, 1,
            reason: 'whole at once');
        // The clock that turns the pages still runs at its own pace.
        await tester.pump(const Duration(seconds: 10));
        expect(find.byType(MonthArc), findsOneWidget);
        await tester.pump(const Duration(seconds: 55));
        await tester.pump(const Duration(seconds: 2));
        expect(find.byType(MonthArc), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('a year is chosen where the period is', (tester) async {
        final stats = await _fullYear(tester, withThisYear: true);
        await _pump(
            tester,
            theme,
            theme == _Theme.m3
                ? M3ReplayPage(now: _now)
                : ReplayScreen(now: _now),
            stats,
            size: const Size(412, 3200));
        await tester.pump(const Duration(seconds: 2));
        Finder chip(String year) => theme == _Theme.m3
            ? find.widgetWithText(M3Chip, year)
            : find.byWidgetPredicate((w) =>
                w is Semantics &&
                w.properties.button == true &&
                w.properties.label == year);
        expect(chip('2027'), findsOneWidget);
        expect(chip('2026'), findsOneWidget);
        expect(chip('2025'), findsNothing, reason: 'nothing recorded then');
        await tester.tap(chip('2026'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(
            find.textContaining(
                _summary(stats).topSongs.first.title, findRichText: true),
            findsWidgets);
        expect(find.text('2026'), findsWidgets);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('the picture is shown before it is shared', (tester) async {
        final stats = await _fullYear(tester);
        final png = await tester.runAsync(() => renderShareCard(
            const ShareCard(
                blocks: [ShareText('x', ShareType.body)], size: Size(90, 160)),
            load: (_) async => null));
        var renders = 0;
        final s = _summary(stats);
        Future<Uint8List> render() async {
          renders++;
          if (renders == 1) throw StateError('no memory');
          return png!;
        }

        await _pump(
            tester,
            theme,
            theme == _Theme.m3
                ? M3ReplaySharePage(summary: s, render: render)
                : ReplayShareScreen(summary: s, render: render),
            stats,
            textScale: 1.5);
        expect(find.text("Couldn't make the picture."), findsOneWidget);
        await tester.tap(find.text('Try again'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(Image), findsOneWidget);
        expect(find.text('Share picture'), findsOneWidget);
        expect(find.text('Share as text'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('the story and the picture put the mini player away and back',
          (tester) async {
        final stats = await _fullYear(tester);
        late BuildContext page;
        final player = await _pump(tester, theme,
            Builder(builder: (context) {
          page = context;
          return const SizedBox.expand();
        }), stats);
        final story = theme == _Theme.m3
            ? openM3ReplayStory(page, _summary(stats))
            : ReplayStoryScreen.open(page, _summary(stats));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(player.hideMiniPlayer, isTrue);
        tester.state<NavigatorState>(find.byType(Navigator)).pop();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await story;
        expect(player.hideMiniPlayer, isFalse);
      });
    });
  }

  group('the picture', () {
    Future<ui.Image> decode(Uint8List png) async =>
        (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;

    testWidgets('is a 1080x1920 PNG, with covers that fail to load',
        (tester) async {
      final stats = await _fullYear(tester);
      await tester.runAsync(() async {
        final card = replayShareCard(_summary(stats));
        var asked = 0;
        final png = await renderShareCard(card, load: (_) async {
          asked++;
          return null;
        });
        expect(png.take(4), [0x89, 0x50, 0x4e, 0x47]);
        final image = await decode(png);
        expect((image.width, image.height), (1080, 1920));
        image.dispose();
        expect(asked, greaterThan(5));
      });
    });

    testWidgets('says what was listened to and nothing about who',
        (tester) async {
      final stats = await _fullYear(tester, fromMonth: 3);
      final card = replayShareCard(_summary(stats));
      final words = [
        for (final b in card.blocks)
          ...switch (b) {
            ShareText(:final text) => [text],
            ShareStats(:final stats) => [for (final s in stats) '${s.$1} ${s.$2}'],
            ShareRanked(:final items) ||
            ShareCircles(:final items) =>
              [for (final i in items) i.title],
            _ => const <String>[],
          },
      ];
      expect(words, contains('MY 2026 REPLAY'));
      expect(words, contains('Top songs'));
      expect(words, contains('Top artists'));
      expect(words.join(' '), contains('since 1 March 2026'));
      expect(card.blocks.whereType<ShareRanked>().single.items, hasLength(5));
      expect(card.blocks.whereType<ShareCircles>().single.items, hasLength(5));
    });

    test('old shared files are removed at a later share', () async {
      final dir = Directory.systemTemp.createTempSync('share');
      addTearDown(() => dir.deleteSync(recursive: true));
      final now = DateTime(2027, 1, 5, 12);
      final old = File('${dir.path}/replay-1.png')..writeAsBytesSync([1]);
      old.setLastModifiedSync(now.subtract(const Duration(hours: 2)));
      final fresh = File('${dir.path}/replay-2.png')..writeAsBytesSync([1]);
      fresh.setLastModifiedSync(now.subtract(const Duration(minutes: 5)));
      final made = await writeShareFile(Uint8List.fromList([1, 2]),
          name: 'replay', directory: dir, now: now);
      expect(made.readAsBytesSync(), [1, 2]);
      expect(old.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
    });
  });

  group('the year that is ready', () {
    testWidgets('this year in December, last year in January, else none',
        (tester) async {
      await _fullYear(tester);
      await tester.runAsync(() async {
        expect(await yearReadyToReview(DateTime(2026, 12, 1)), 2026);
        expect(await yearReadyToReview(DateTime(2026, 12, 31)), 2026);
        expect(await yearReadyToReview(DateTime(2027, 1, 31)), 2026);
        expect(await yearReadyToReview(DateTime(2027, 2, 1)), isNull);
        expect(await yearReadyToReview(DateTime(2026, 11, 30)), isNull);
        expect(await yearReadyToReview(DateTime(2027, 12, 5)), isNull);
        expect(await yearReadyToReview(DateTime(2028, 1, 5)), isNull);
      });
    });

    testWidgets('not for a few days of listening', (tester) async {
      await tester.runAsync(() async {
        await seedYear(2026, fromMonth: 12, fromDay: 29);
        await yearListener(_now);
        expect(await yearReadyToReview(DateTime(2027, 1, 2)), isNull);
      });
    });

    testWidgets('nothing stored is no year', (tester) async {
      await tester.runAsync(() async {
        expect(await yearReadyToReview(DateTime(2027, 1, 2)), isNull);
      });
    });

    testWidgets('opening it shows the year with its story over it',
        (tester) async {
      final stats = await _fullYear(tester);
      late BuildContext page;
      await _pump(tester, _Theme.glass, Builder(builder: (context) {
        page = context;
        return const Scaffold();
      }), stats, size: const Size(412, 915));
      openYearReplay(page, 2026);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ReplayStoryScreen), findsOneWidget);
      expect(find.byType(ReplayScreen, skipOffstage: false), findsOneWidget);
      expect(
          tester
              .widget<ReplayScreen>(
                  find.byType(ReplayScreen, skipOffstage: false))
              .initialYear,
          2026);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
