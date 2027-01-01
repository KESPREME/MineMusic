import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_chip.dart';
import 'package:music_streaming_app/m3/components/m3_shaped_art.dart';
import 'package:music_streaming_app/m3/components/m3_track_row.dart';
import 'package:music_streaming_app/m3/pages/home/m3_cards.dart' show m3OpenOnce;
import 'package:music_streaming_app/m3/pages/home/m3_home_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pages_fake.dart';

PagesMusic _full() => PagesMusic()
  ..setTestRecommendedTracks([song(30), song(31), song(32)])
  ..setTestQuickPicks([for (var i = 40; i < 48; i++) song(i)])
  ..setTestRecentlyPlayed([song(10), song(11)])
  ..setTestHomeFeed(feedOf([
    shelf('Old favourites', [feedSong(1), feedSong(2), feedSong(3)]),
  ]));

Future<void> _pump(WidgetTester tester, PagesMusic music,
    {Size size = const Size(400, 2600),
    double textScale = 1,
    bool rtl = false,
    bool reduced = false}) async {
  await pumpPage(tester, music, const M3HomePage(loadMoods: loadMoods),
      size: size, textScale: textScale, rtl: rtl, reduced: reduced);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  for (final personal in [false, true]) {
    testWidgets('For you follows the chart only on a cold start (picks $personal)',
        (tester) async {
      final music = PagesMusic()
        ..setTestTrendingTracks([song(60), song(61)])
        ..setTestRecommendedTracks([if (!personal) song(62), song(60), song(61)])
        ..setTestQuickPicks([if (personal) song(63)]);
      await _pump(tester, music);
      final hero = find.byKey(const ValueKey('hero'));
      expect(find.descendant(of: hero, matching: find.text(personal ? 'Title 63' : 'Title 60')),
          findsOneWidget);
      expect(find.descendant(of: hero, matching: find.text(personal ? 'Title 60' : 'Title 62')),
          findsNothing);
    });
  }

  testWidgets('shelves stand in the order the provider gives them',
      (tester) async {
    await _pump(tester, _full());
    final tops = [
      for (final title in [
        'For you',
        'Jump back in',
        'Quick picks',
        'Old favourites'
      ])
        tester.getTopLeft(find.text(title)).dy
    ];
    expect(tops, [...tops]..sort());
  });

  testWidgets('quick picks are rows in pages of four and a tap plays in order',
      (tester) async {
    final music = _full();
    await _pump(tester, music);
    expect(find.text('Title 40'), findsOneWidget);
    // The fifth is on the next page.
    expect(tester.getTopLeft(find.text('Title 44')).dx,
        greaterThan(tester.getTopLeft(find.text('Title 40')).dx + 200));
    await tester.tap(find.text('Title 41'));
    await tester.pumpAndSettle();
    expect(music.log.last, 'play Title 41');
    expect(music.lastContext!.length, 8);
  });

  testWidgets('quick picks can be seen as cards, and it is remembered',
      (tester) async {
    await _pump(tester, _full());
    // Jump back in starts as cards, quick picks as rows.
    await tester.tap(find.text('As cards'));
    await tester.pumpAndSettle();
    expect(find.byType(M3TrackRow), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('m3_quick_picks_cards'), isTrue);
  });

  testWidgets('a mood chip shows its songs in place of the feed', (tester) async {
    final music = _full()..moodSongs = {'chill': [song(70), song(71)]};
    await _pump(tester, music);
    await tester.tap(find.widgetWithText(M3Chip, 'Chill'));
    await tester.pumpAndSettle();
    expect(music.log, contains('mood chill'));
    expect(find.text('Title 70'), findsOneWidget);
    expect(find.text('For you'), findsNothing);
    await tester.tap(find.text('Title 71'));
    await tester.pumpAndSettle();
    expect(music.log.last, 'play Title 71');
    expect(music.lastContext!.length, 2);

    await tester.tap(find.widgetWithText(M3Chip, 'Chill'));
    await tester.pumpAndSettle();
    expect(find.text('For you'), findsOneWidget);
  });

  testWidgets('a mood with no songs says so', (tester) async {
    final music = _full();
    await _pump(tester, music);
    await tester.tap(find.widgetWithText(M3Chip, 'Focus'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing for Focus'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a failed load offers to try again', (tester) async {
    final music = PagesMusic()..exhausted = true;
    await _pump(tester, music, size: const Size(360, 640));
    expect(find.text('Couldn\'t load your Home'), findsOneWidget);
    await tester.ensureVisible(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(music.log, contains('refresh home'));
  });

  testWidgets('offline with nothing saved points to the Library',
      (tester) async {
    final music = PagesMusic()..offline = true;
    await _pump(tester, music, size: const Size(360, 640));
    expect(find.text('You\'re offline'), findsOneWidget);
    await tester.ensureVisible(find.text('Go to Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go to Library'));
    expect(music.requestedTab, 2);
  });

  testWidgets('a load that never ends gives up', (tester) async {
    final music = PagesMusic()..loading = true;
    await pumpPage(tester, music, const M3HomePage(loadMoods: loadMoods));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Couldn\'t load your Home'), findsNothing);
    await tester.pump(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Couldn\'t load your Home'), findsOneWidget);
  });

  testWidgets('an artist\'s portrait changes shape while their song plays',
      (tester) async {
    final music = PagesMusic()..setTestRecentlyPlayed([song(1, artist: 'Ada')]);
    // No feed: the artists shelf is the app's own.
    await _pump(tester, music);
    M3ShapedArt art() => tester.widget<M3ShapedArt>(find.byType(M3ShapedArt));
    expect(art().active, isFalse);
    music.set(() {
      music.now = song(9, artist: 'Ada & Bea');
      music.sounding = true;
    });
    music.setTestTrendingTracks([]);
    await tester.pumpAndSettle();
    expect(art().active, isTrue);
  });

  for (final (name, rtl, reduced) in [
    ('large text', false, false),
    ('right to left', true, false),
    ('reduced motion', false, true),
  ]) {
    testWidgets('fits a small phone: $name', (tester) async {
      await _pump(tester, _full(),
          size: const Size(360, 640),
          textScale: 1.3,
          rtl: rtl,
          reduced: reduced);
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 8; i++) {
        await tester.drag(
            find.byType(CustomScrollView).first, const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets(
      'm3OpenOnce debounces one navigator and lets a fresh navigator open',
      (tester) async {
    late BuildContext navA;
    late BuildContext navB;
    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            Expanded(
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (ctx) {
                    navA = ctx;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
            Expanded(
              child: Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (ctx) {
                    navB = ctx;
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
    var opensA = 0;
    var opensB = 0;
    m3OpenOnce(navA, () => opensA++);
    m3OpenOnce(navA, () => opensA++);
    m3OpenOnce(navB, () => opensB++);
    expect(opensA, 1);
    expect(opensB, 1);
  });
}
