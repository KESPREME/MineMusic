import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/screens/album_detail_screen.dart';
import 'package:music_streaming_app/screens/artist_detail_screen.dart';
import 'package:music_streaming_app/screens/login_screen.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/detail_search_field.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/widgets/jelly_press.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:provider/provider.dart';

import 'detail_fakes.dart';

/// The album and artist pages under the finger.
void main() {
  late DetailProvider p;
  setUpAll(() async => p = await startDetailProvider());
  setUp(() => p.reset());

  AlbumDetailScreen album({int songs = 30}) => AlbumDetailScreen(
        albumId: 'x',
        albumName: 'Record',
        artistName: 'Artist',
        cachedTracks: [
          for (var i = 1; i <= songs; i++) detailTrack('t$i', name: 'Song ${i.toString().padLeft(2, '0')}'),
        ],
      );

  double offset(WidgetTester tester) =>
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

  Future<void> scrollDown(WidgetTester tester, double by) async {
    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(by);
    await tester.pump();
  }

  Future<void> openSearch(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Search in album'));
    await arrive(tester);
  }

  /// The field's top edge, on the screen.
  double fieldTop(WidgetTester tester) => tester.getTopLeft(find.byType(DetailSearchField)).dy;

  group('album search', () {
    testWidgets('from far down the page the field comes under the bar, ready to type', (tester) async {
      await pumpDetailApp(tester, p, album());
      await arrive(tester);
      await scrollDown(tester, 1600);

      await openSearch(tester);

      // Under the 44dp buttons (which end at 52), with room for results below.
      expect(fieldTop(tester), closeTo(60, 2));
      expect(tester.testTextInput.isVisible, isTrue);
    });

    testWidgets('from the top of the page too', (tester) async {
      await pumpDetailApp(tester, p, album());
      await arrive(tester);

      await openSearch(tester);

      expect(fieldTop(tester), closeTo(60, 2));
    });

    testWidgets('stays there however few songs match', (tester) async {
      await pumpDetailApp(tester, p, album());
      await arrive(tester);
      await openSearch(tester);

      await tester.enterText(find.byType(TextField), 'Song 07');
      await arrive(tester);
      expect(find.text('Song 08'), findsNothing);
      expect(fieldTop(tester), closeTo(60, 2));

      await tester.enterText(find.byType(TextField), 'nothing like it');
      await arrive(tester);
      expect(fieldTop(tester), closeTo(60, 2));
    });

    testWidgets('back closes the search first, then the page', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await pumpDetailApp(tester, p, const Scaffold(body: Text('below')), navigator: navigator);
      navigator.currentState!.push(MaterialPageRoute(builder: (_) => album()));
      await arrive(tester);
      await openSearch(tester);

      await navigator.currentState!.maybePop();
      await arrive(tester);
      expect(find.byType(DetailSearchField), findsNothing);
      expect(find.byType(AlbumDetailScreen), findsOneWidget);

      await navigator.currentState!.maybePop();
      await arrive(tester);
      expect(find.byType(AlbumDetailScreen), findsNothing);
    });

    testWidgets('dragging the list drops the keyboard', (tester) async {
      await pumpDetailApp(tester, p, album());
      await arrive(tester);
      await openSearch(tester);
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
      await arrive(tester);

      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byType(DetailSearchField, skipOffstage: false), findsOneWidget,
          reason: 'the search itself stays');
    });

    testWidgets('its close button is a full-sized target', (tester) async {
      await pumpDetailApp(tester, p, album());
      await arrive(tester);
      await openSearch(tester);

      final size = tester.getSize(find.bySemanticsLabel('Hide search field'));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });
  });

  group('sort', () {
    Future<void> sortByTitle(WidgetTester tester) async {
      await tester.tap(find.bySemanticsLabel('Sort'));
      await arrive(tester);
      await tester.tap(find.text('Longest first'));
      await tester.pump();
    }

    /// How see-through the rows are.
    double rows(WidgetTester tester) =>
        tester.widget<SliverFadeTransition>(find.byType(SliverFadeTransition)).opacity.value;

    testWidgets('the new order fades in, from its start', (tester) async {
      await pumpDetailApp(tester, p, album());
      await arrive(tester);
      await scrollDown(tester, 1600);
      expect(rows(tester), 1);

      await sortByTitle(tester);

      expect(offset(tester), closeTo(400 / 0.92 - 60, 1));
      expect(rows(tester), lessThan(0.1));
      await arrive(tester);
      expect(rows(tester), 1);
    });

    testWidgets('a reader above the list stays where they are', (tester) async {
      await pumpDetailApp(tester, p, album());
      await arrive(tester);
      await scrollDown(tester, 100);

      await sortByTitle(tester);
      await arrive(tester);

      expect(offset(tester), 100);
    });

    testWidgets('with reduced motion the new order is simply there', (tester) async {
      await pumpDetailApp(
        tester,
        p,
        album(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
      );
      await arrive(tester);

      await sortByTitle(tester);

      expect(rows(tester), 1);
    });
  });

  group('large text (1.3)', () {
    const long = 'A Very Long Title That Has To Run Onto A Second Line';

    void largeText(WidgetTester tester) {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    testWidgets('the album page and its search do not overflow', (tester) async {
      largeText(tester);
      await pumpDetailApp(
        tester,
        p,
        AlbumDetailScreen(
          albumId: 'x',
          albumName: long,
          artistName: long,
          cachedTracks: [for (var i = 1; i <= 120; i++) detailTrack('t$i', name: long)],
        ),
      );
      await arrive(tester);
      await openSearch(tester);
      await scrollDown(tester, 6000);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the artist page does not overflow', (tester) async {
      largeText(tester);
      await pumpDetailApp(tester, p, const ArtistDetailScreen(artistId: 'UC1', artistName: long));
      await tester.pump();
      p.artists.single.complete(ArtistDetailData(
        name: long,
        heroImageUrl: '',
        monthlyListenerCount: '239M monthly audience',
        topSongs: [for (var i = 1; i <= 8; i++) detailTrack('t$i', name: long)],
        description: List.filled(30, long).join(' '),
        shelves: [
          DetailShelf(title: long, items: [
            for (var i = 0; i < 7; i++)
              DetailShelfItem(browseId: 'MPREb_$i', title: long, subtitle: long, imageUrl: '', type: 'album'),
          ]),
        ],
      ));
      await arrive(tester);
      for (var y = 300.0; y <= 1500; y += 300) {
        await scrollDown(tester, y);
      }
      await arrive(tester);
      expect(tester.takeException(), isNull);
    });
  });

  group('targets', () {
    testWidgets('the artist link is 48dp and gives under the finger', (tester) async {
      await pumpDetailApp(tester, p, album(songs: 3));
      await arrive(tester);

      final link = find.ancestor(of: find.text('Artist').first, matching: find.byType(JellyPress)).first;
      final size = tester.getSize(link);
      expect(size.height, greaterThanOrEqualTo(48));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(tester.widget<JellyPress>(link).onTap, isNotNull);
    });

    testWidgets('holding a row opens the sheet the dots open', (tester) async {
      await pumpDetailApp(
        tester,
        p,
        album(songs: 3),
        builder: (context, child) => ChangeNotifierProvider(create: (_) => ThemeProvider(), child: child),
      );
      await arrive(tester);
      expect(find.text('Play next'), findsNothing);

      await tester.longPress(find.text('Song 02'));
      await arrive(tester);

      expect(find.text('Play next'), findsOneWidget);
      expect(p.played, isEmpty, reason: 'holding is not tapping');
    });

    testWidgets('signed out, the account button goes straight to sign-in', (tester) async {
      final pushed = _Pushed();
      await tester.pumpWidget(const SizedBox());
      tester.view.physicalSize = const Size(1200, 2700);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
        value: p,
        child: MaterialApp(
          navigatorObservers: [pushed],
          home: const ArtistDetailScreen(artistId: 'UC1', artistName: 'Artist'),
        ),
      ));
      await tester.pump();
      p.artists.single.completeError(Exception('no page'));
      await arrive(tester);
      pushed.routes.clear();

      await tester.tap(find.bySemanticsLabel('Sign in'));

      // Read without building it: the sign-in page is a web view.
      final route = pushed.routes.single as MaterialPageRoute<dynamic>;
      expect(route.builder(tester.element(find.byType(ArtistDetailScreen))), isA<LoginScreen>());
      route.navigator!.removeRoute(route);
      await arrive(tester);
    });
  });
}

class _Pushed extends NavigatorObserver {
  final routes = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => routes.add(route);
}
