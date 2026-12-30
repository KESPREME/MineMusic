import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_carousel.dart';
import 'package:music_streaming_app/m3/pages/home/m3_artists_page.dart';
import 'package:music_streaming_app/m3/pages/home/m3_explore_page.dart';
import 'package:music_streaming_app/m3/pages/home/m3_genres_page.dart';
import 'package:music_streaming_app/m3/pages/home/m3_shelf_grid_page.dart';
import 'package:music_streaming_app/m3/pages/home/m3_trending_page.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pages_fake.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
  }

  Finder page() => find.byType(CustomScrollView).first;

  group('Explore', () {
    PagesMusic charted() => PagesMusic()
      ..releases = [song(90), song(91)]
      ..fullTrending = [for (var i = 1; i <= 8; i++) song(i)];

    testWidgets('asks for nothing until the tab is first looked at',
        (tester) async {
      final music = charted();
      await pumpPage(tester, music,
          const M3ExplorePage(isActive: false, loadMoods: loadMoods));
      await settle(tester);
      expect(music.log, isEmpty);

      await pumpPage(
          tester, music, const M3ExplorePage(loadMoods: loadMoods));
      await settle(tester);
      expect(music.log, contains('releases false'));
      // Already there, so not asked again.
      expect(music.log, isNot(contains('trending false')));
    });

    testWidgets('releases, five chart rows and moods; a row plays the chart',
        (tester) async {
      final music = charted();
      await pumpPage(tester, music, const M3ExplorePage(loadMoods: loadMoods),
          size: const Size(400, 1600));
      await settle(tester);
      expect(find.text('New releases'), findsOneWidget);
      expect(find.byType(M3Carousel), findsOneWidget);
      expect(find.text('Charts'), findsOneWidget);
      expect(find.text('Title 5'), findsOneWidget);
      expect(find.text('Title 6'), findsNothing);
      expect(find.text('Chill'), findsOneWidget);

      await tester.tap(find.text('Title 2'));
      await settle(tester);
      expect(music.log, contains('play Title 2'));
      expect(music.lastContext, hasLength(8));
    });

    testWidgets('nothing loaded: says so and tries again', (tester) async {
      final music = PagesMusic();
      await pumpPage(tester, music,
          M3ExplorePage(loadMoods: () async => const []));
      await settle(tester);
      expect(find.text('Couldn\'t load Explore'), findsOneWidget);
      await tester.ensureVisible(find.text('Try again'));
      await settle(tester);
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(music.log, containsAll(['releases true', 'trending true']));
    });

    testWidgets('offline with nothing sends to the Library', (tester) async {
      final music = PagesMusic()..offline = true;
      await pumpPage(tester, music,
          M3ExplorePage(loadMoods: () async => const []));
      await settle(tester);
      expect(find.text('You\'re offline'), findsOneWidget);
      await tester.ensureVisible(find.text('Go to Library'));
      await settle(tester);
      await tester.tap(find.text('Go to Library'));
      expect(music.requestedTab, 2);
    });

    testWidgets('fits a small phone, larger text, right to left, still',
        (tester) async {
      await pumpPage(
          tester, charted(), const M3ExplorePage(loadMoods: loadMoods),
          textScale: 1.3, rtl: true, reduced: true);
      await settle(tester);
      for (var i = 0; i < 6; i++) {
        await tester.drag(page(), const Offset(0, -400));
        await settle(tester);
      }
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('trending asks when empty, then plays from the whole chart',
      (tester) async {
    final music = PagesMusic();
    await pumpPage(tester, music, const M3TrendingPage());
    await settle(tester);
    expect(music.log, contains('trending false'));
    expect(find.text('No trending songs right now'), findsOneWidget);

    music.set(() => music.fullTrending = [song(1), song(2)]);
    await settle(tester);
    await tester.tap(find.text('Title 2'));
    await settle(tester);
    expect(music.log, contains('play Title 2'));
    expect(music.lastContext, hasLength(2));
  });

  testWidgets('a genre that failed can be tried again', (tester) async {
    final music = PagesMusic()..error = 'Failed for Pop.';
    await pumpPage(tester, music, const M3GenreSongsPage(genre: 'Pop'));
    await settle(tester);
    expect(find.text('Couldn\'t load Pop'), findsOneWidget);
    await tester.ensureVisible(find.text('Try again'));
    await settle(tester);
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(music.log, containsAllInOrder(['genre Pop false', 'genre Pop true']));
  });

  testWidgets('a mood tile opens the mood\'s songs', (tester) async {
    final music = PagesMusic()
      ..moodSongs = {
        'chill': [song(3)]
      };
    await pumpPage(tester, music, const M3GenresPage(loadMoods: loadMoods));
    await settle(tester);
    expect(find.text('Genres'), findsOneWidget);
    await tester.tap(find.text('Chill'));
    await settle(tester);
    expect(find.text('Title 3'), findsOneWidget);
    expect(music.log, contains('mood chill'));
    await tester.tap(find.text('Title 3'));
    await settle(tester);
    expect(music.log, contains('play Title 3'));
  });

  testWidgets('artists: a failed load offers another go', (tester) async {
    var calls = 0;
    Future<List<Track>> load() async {
      if (++calls == 1) throw Exception('no network');
      return [song(1, artist: 'x').copyWith(trackName: 'Ada')];
    }

    await pumpPage(tester, PagesMusic(), M3ArtistsPage(load: load));
    await settle(tester);
    expect(find.text('Couldn\'t load artists'), findsOneWidget);
    await tester.ensureVisible(find.text('Try again'));
    await settle(tester);
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Ada'), findsOneWidget);
  });

  testWidgets('a shelf shows every item, and says when there is none',
      (tester) async {
    final shelf = DetailShelf(title: 'Albums', items: [
      for (var i = 1; i <= 5; i++)
        DetailShelfItem(
            browseId: 'MPRE$i',
            title: 'Album $i',
            subtitle: '2025',
            imageUrl: '',
            type: 'album'),
    ]);
    await pumpPage(tester, PagesMusic(), M3ShelfGridPage(shelf: shelf),
        size: const Size(360, 900), textScale: 1.3);
    await settle(tester);
    expect(find.text('Album 5'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await pumpPage(
        tester,
        PagesMusic(),
        const M3ShelfGridPage(
            key: ValueKey('none'),
            shelf: DetailShelf(title: 'Singles', items: [])));
    await settle(tester);
    expect(find.text('Nothing to show here'), findsOneWidget);
  });
}
