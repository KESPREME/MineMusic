// Glass that sits in a page is painted, glass that floats over moving content
// is live. These pin which is which: a live surface in Home's feed or in the
// Library's header is a GPU pass on every frame, for a blur of a backdrop that
// does not change when blurred.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:provider/provider.dart';

import 'package:music_streaming_app/design/glass/glass_surface.dart' as design;
import 'package:music_streaming_app/design/glass/painted_glass.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/home/home_view_mode.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/album_detail_screen.dart';
import 'package:music_streaming_app/screens/artist_detail_screen.dart';
import 'package:music_streaming_app/screens/home_screen.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/detail_glass.dart';
import 'package:music_streaming_app/widgets/glass_circle_button.dart';
import 'package:music_streaming_app/widgets/library/library_filter_bar.dart';
import 'package:music_streaming_app/widgets/library/library_header.dart';
import 'package:music_streaming_app/widgets/section_view_toggle.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

class _PageProvider extends MockMusicProvider {
  _PageProvider() : super(loggedIn: true, playing: false);

  @override
  Future<ArtistDetailData> fetchArtistPageData(String browseId) async => ArtistDetailData(
        name: 'Artist',
        heroImageUrl: '',
        topSongs: [_song(1), _song(2)],
      );
}

Track _song(int n) => Track(
      id: 'vid${n.toString().padLeft(8, '0')}',
      trackName: 'Title $n',
      artistName: 'Artist',
      albumName: 'Album',
      albumArtUrl: '',
      previewUrl: '',
    );

/// Every widget that makes the GPU read what is behind it.
final Finder _liveGlass = find.byWidgetPredicate(
  (w) => w is BackdropFilter || w is lgw.GlassContainer,
  description: 'live glass',
);

Widget _app(Widget body) => MaterialApp(
      theme: GlassTheme.build(AccentColors.peach),
      home: Scaffold(body: Center(child: body)),
    );

void main() {
  testWidgets('a card surface is painted, a floating one is live', (tester) async {
    await tester.pumpWidget(_app(const design.GlassSurface(
      tier: design.GlassTier.card,
      child: Text('card'),
    )));
    expect(find.byType(PaintedGlass), findsOneWidget);
    expect(_liveGlass, findsNothing);

    for (final tier in [design.GlassTier.chrome, design.GlassTier.floating, design.GlassTier.sheet]) {
      await tester.pumpWidget(_app(design.GlassSurface(tier: tier, child: const Text('over'))));
      expect(find.byType(lgw.GlassContainer), findsOneWidget, reason: '$tier floats');
      expect(find.byType(PaintedGlass), findsNothing, reason: '$tier floats');
    }
  });

  testWidgets('a call site can place a surface the other way', (tester) async {
    await tester.pumpWidget(_app(const design.GlassSurface(
      tier: design.GlassTier.floating,
      placement: design.GlassPlacement.content,
      child: Text('in the page'),
    )));
    expect(find.byType(PaintedGlass), findsOneWidget);
    expect(_liveGlass, findsNothing);

    await tester.pumpWidget(_app(GlassCircleButton(
      icon: Icons.close,
      placement: GlassPlacement.floating,
      onTap: () {},
    )));
    expect(find.byType(lgw.GlassContainer), findsOneWidget);
  });

  testWidgets('the header button and the section toggle are painted', (tester) async {
    await tester.pumpWidget(_app(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GlassCircleButton(icon: Icons.add, onTap: () {}),
        SectionViewToggle(mode: HomeSectionViewMode.list, onToggle: () {}),
      ],
    )));
    expect(find.byType(PaintedGlass), findsNWidgets(2));
    expect(_liveGlass, findsNothing);
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
  });

  testWidgets('the Library header and filter bar have no live glass', (tester) async {
    await tester.pumpWidget(_app(Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LibraryHeader(onCreatePlaylist: () {}, onSearchTap: () {}),
        LibraryFilterBar(
          selectedCategory: 'All',
          onCategorySelected: (_) {},
          currentSort: LibrarySortOption.values.first,
          onSortChanged: (_) {},
        ),
      ],
    )));
    expect(find.byType(GlassCircleButton), findsNWidgets(3));
    expect(_liveGlass, findsNothing);
  });

  final pages = <String, Widget>{
    'album': AlbumDetailScreen(
      albumId: 'x',
      albumName: 'Album',
      artistName: 'Artist',
      cachedTracks: [_song(1), _song(2)],
    ),
    'artist': const ArtistDetailScreen(artistId: 'UCartist', artistName: 'Artist'),
  };
  pages.forEach((name, page) {
    testWidgets('the $name header row is painted; only the floating bar is live', (tester) async {
      tester.view.physicalSize = const Size(1200, 2700);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
        value: _PageProvider(),
        child: MaterialApp(home: page),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final live = find.byWidgetPredicate(
        (w) =>
            w is BackdropFilter ||
            w is lgw.GlassContainer ||
            w is lgw.GlassButton ||
            w is lgw.AdaptiveLiquidGlassLayer,
        description: 'live glass',
      );
      final inBar = find.descendant(of: find.byType(DetailTopBar), matching: live);
      expect(inBar, findsWidgets, reason: 'the bar floats over the page');
      expect(live.evaluate().length, inBar.evaluate().length, reason: 'nothing in the page is live');
      for (final label in ['Shuffle', 'Play', 'Download']) {
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
      expect(find.byType(DetailGlassCircle), findsNWidgets(3), reason: 'back, shuffle, download');
    });
  });

  testWidgets('Home content has no live glass', (tester) async {
    Track track(int n) => Track(
          id: 'vid${n.toString().padLeft(8, '0')}',
          trackName: 'Title $n',
          artistName: 'Artist $n',
          albumName: 'Album',
          albumArtUrl: 'https://example.com/$n.jpg',
          previewUrl: '',
        );
    HomeSection shelf(String title, List<int> ns) => HomeSection(
          id: 'id_$title',
          title: title,
          presentation: HomePresentation.artworkRail,
          items: [
            for (final n in ns)
              HomeItem(
                id: track(n).id,
                videoId: track(n).id,
                title: 'Feed $n',
                subtitle: 'Feed Artist $n',
                artworkUrl: 'https://example.com/feed$n.jpg',
                contentType: HomeContentType.song,
              ),
          ],
        );
    final provider = MockMusicProvider(loggedIn: true, playing: true)
      ..initialTrack = track(21)
      ..setTestHomeFeed(HomeFeed(
        sections: [shelf('New releases', [7, 8, 9]), shelf('Trending', [1, 2, 3])],
        fetchedAt: DateTime.now(),
        source: 'ytm_home',
      ))
      ..setTestRecommendedTracks([track(30), track(31), track(32)])
      ..setTestQuickPicks([track(20), track(21), track(22)])
      ..setTestRecentlyPlayed([track(10), track(11)]);

    await tester.binding.setSurfaceSize(const Size(400, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: provider),
        ChangeNotifierProvider<AuthService>.value(value: AuthService()),
        ChangeNotifierProvider<HomeViewModeStore>.value(value: HomeViewModeStore()),
      ],
      child: MaterialApp(theme: GlassTheme.build(AccentColors.peach), home: const HomeScreen()),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(PaintedGlass), findsWidgets, reason: 'Home draws glass in its feed');
    expect(find.byType(SectionViewToggle), findsWidgets);
    expect(_liveGlass, findsNothing);
  });

  group('PaintedGlassPainter', () {
    testWidgets('draws the body and the rim, with no save layer', (tester) async {
      for (final look in PaintedGlassLook.values) {
        await tester.pumpWidget(_app(PaintedGlass(
          borderRadius: 20,
          look: look,
          child: const SizedBox(width: 80, height: 40),
        )));
        final paint = find.byType(CustomPaint).last;
        // Body and rim, and nothing that would cost an offscreen pass.
        expect(paint, paintsExactlyCountTimes(#drawRSuperellipse, 2));
        expect(paint, paintsExactlyCountTimes(#saveLayer, 0));
      }
    });

    testWidgets('over artwork it adds a shadow and a scrim', (tester) async {
      await tester.pumpWidget(_app(const PaintedGlass(
        borderRadius: 28,
        overArtwork: true,
        child: SizedBox(width: 56, height: 56),
      )));
      expect(
        find.byType(CustomPaint).last,
        paints
          ..rrect(color: PaintedGlassPainter.artworkShadow)
          ..rsuperellipse(color: PaintedGlassPainter.artworkScrim),
      );
    });

    test('repaints only when its look changes', () {
      const a = PaintedGlassPainter(borderRadius: 20, look: PaintedGlassLook.card);
      expect(a.shouldRepaint(const PaintedGlassPainter(borderRadius: 20, look: PaintedGlassLook.card)), isFalse);
      expect(a.shouldRepaint(const PaintedGlassPainter(borderRadius: 20, look: PaintedGlassLook.lit)), isTrue);
    });
  });
}
