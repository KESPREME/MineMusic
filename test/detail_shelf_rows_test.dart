// The artist page's two sideways lists: top songs (rows that follow the player
// for themselves, columns that snap) and the shelves of covers, with the
// latest-release card that shares their cover.

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart' show MusicProvider;
import 'package:music_streaming_app/utils/app_image_cache.dart';
import 'package:music_streaming_app/utils/artwork_palette_resolver.dart';
import 'package:music_streaming_app/widgets/animated_equalizer_icon.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/release_header.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/shelf_carousel.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/top_songs_pager_grid.dart';
import 'package:music_streaming_app/widgets/fallback_network_image.dart';
import 'package:provider/provider.dart';

class _Player extends ChangeNotifier implements MusicProvider {
  Track? track;
  bool playing = false;

  @override
  Track? get currentTrack => track;

  @override
  bool get isPlaying => playing;

  void play(Track? next, {bool isPlaying = true}) {
    track = next;
    playing = isPlaying;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track _song(int n) => Track(
      id: 'song$n',
      trackName: 'Title $n',
      artistName: 'Artist $n',
      albumName: 'Album',
      albumArtUrl: '',
      previewUrl: '',
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
}

/// The grid as the artist page holds it: under a selector of the whole player.
Widget _page(_Player player, List<Track> songs, {void Function(List<Track>, int)? onTap}) =>
    ChangeNotifierProvider<MusicProvider>.value(
      value: player,
      child: MaterialApp(
        home: Scaffold(
          body: Selector<MusicProvider, ({Track? track, bool playing})>(
            selector: (_, mp) => (track: mp.currentTrack, playing: mp.isPlaying),
            builder: (context, state, _) => TopSongsPagerGrid(
              songs: songs.sublist(0),
              currentTrack: state.track,
              isPlaying: state.playing,
              accentColor: Colors.orange,
              onSongTap: onTap ?? (_, __) {},
            ),
          ),
        ),
      ),
    );

/// The titles of the rows built again by [change].
Future<List<String>> _rebuiltRows(WidgetTester tester, VoidCallback change) async {
  final rebuilt = <String>[];
  debugOnRebuildDirtyWidget = (element, _) {
    final widget = element.widget;
    if (widget is Text && (widget.data?.startsWith('Title') ?? false)) rebuilt.add(widget.data!);
  };
  change();
  await tester.pump();
  debugOnRebuildDirtyWidget = null;
  return rebuilt..sort();
}

/// Puts a picture for [url] in memory, under the key the shelf cards read.
Future<void> _warm(WidgetTester tester, String url) async {
  final key = await FallbackNetworkImage.providerFor(url, memCacheWidth: AppImageCache.cardMemCache)
      .obtainKey(ImageConfiguration.empty);
  final image = (await tester.runAsync(() => createTestImage(width: 4, height: 4)))!;
  imageCache.putIfAbsent(key, () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: image))));
  addTearDown(imageCache.clear);
}

Color _titleColor(WidgetTester tester, String title) => tester.widget<Text>(find.text(title)).style!.color!;

void main() {
  group('top songs', () {
    testWidgets('a change of track rebuilds the row it leaves and the row it reaches', (tester) async {
      _phone(tester);
      final player = _Player()..track = _song(0);
      final songs = [for (var i = 0; i < 20; i++) _song(i)];
      await tester.pumpWidget(_page(player, songs));
      expect(_titleColor(tester, 'Title 0'), Colors.orange);

      expect(await _rebuiltRows(tester, () => player.play(songs[1], isPlaying: false)), ['Title 0', 'Title 1']);
      expect(_titleColor(tester, 'Title 0'), Colors.white);
      expect(_titleColor(tester, 'Title 1'), Colors.orange);

      expect(await _rebuiltRows(tester, () => player.play(songs[1])), ['Title 1'], reason: 'play: one row');
      expect(find.byType(AnimatedEqualizerIcon), findsOneWidget);
    });

    testWidgets('a song listed twice taps as the row that was tapped', (tester) async {
      _phone(tester);
      final twice = _song(0);
      int? index;
      List<Track>? queue;
      await tester.pumpWidget(_page(_Player(), [twice, _song(1), twice], onTap: (q, i) {
        queue = q;
        index = i;
      }));
      await tester.tap(find.text('Title 0').last);
      await tester.pump();
      expect(index, 2);
      expect(queue!.map((t) => t.id), ['song0', 'song1', 'song0']);
    });

    testWidgets('new songs are shown', (tester) async {
      _phone(tester);
      final player = _Player();
      await tester.pumpWidget(_page(player, [_song(0)]));
      await tester.pumpWidget(_page(player, [_song(7), _song(8)]));
      expect(find.text('Title 0'), findsNothing);
      expect(find.text('Title 8'), findsOneWidget);
    });

    testWidgets('without a player above, the parameters light the row', (tester) async {
      _phone(tester);
      final songs = [_song(0), _song(1)];
      Widget grid(Track current) => MaterialApp(
            home: Scaffold(
              body: TopSongsPagerGrid(
                songs: songs,
                currentTrack: current,
                accentColor: Colors.orange,
                onSongTap: (_, __) {},
              ),
            ),
          );
      await tester.pumpWidget(grid(songs[0]));
      expect(_titleColor(tester, 'Title 0'), Colors.orange);
      await tester.pumpWidget(grid(songs[1]));
      expect(_titleColor(tester, 'Title 0'), Colors.white);
      expect(_titleColor(tester, 'Title 1'), Colors.orange);
    });

    testWidgets('a swipe settles on a column and never passes it', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_page(_Player(), [for (var i = 0; i < 20; i++) _song(i)]));
      const column = 400 * 0.88 + 12;
      final list = find.byType(ListView);
      final position = tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable))).position;

      Future<List<double>> settle() async {
        final seen = <double>[position.pixels];
        while (tester.binding.hasScheduledFrame) {
          await tester.pump(const Duration(milliseconds: 8));
          seen.add(position.pixels);
        }
        return seen;
      }

      for (final speed in [400.0, 9000.0]) {
        position.jumpTo(0);
        await tester.pump();
        await tester.fling(list, const Offset(-60, 0), speed);
        final seen = await settle();
        expect(position.pixels, closeTo(column, 0.5), reason: 'one column on at $speed');
        expect(seen.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(column + 0.5), reason: 'no overshoot at $speed');
      }

      // Let go slowly, less than half way: back where it was.
      position.jumpTo(0);
      await tester.pump();
      await tester.timedDrag(list, const Offset(-100, 0), const Duration(seconds: 1));
      final seen = await settle();
      expect(position.pixels, closeTo(0, 0.5));
      expect(seen.reduce((a, b) => a < b ? a : b), greaterThanOrEqualTo(-0.5));

      // The last column is reachable.
      for (var i = 0; i < 6; i++) {
        await tester.fling(list, const Offset(-200, 0), 2000);
        await settle();
      }
      expect(position.pixels, position.maxScrollExtent);
    });

    testWidgets('a row\'s ink is on its own surface, with its corners', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_page(_Player(), [_song(0)]));
      final surface = tester.widget<Material>(
          find.ancestor(of: find.text('Title 0'), matching: find.byType(Material)).first);
      expect(surface.borderRadius, BorderRadius.circular(10));
      final ink = tester.widget<InkWell>(
          find.ancestor(of: find.text('Title 0'), matching: find.byType(InkWell)).first);
      expect(ink.borderRadius, BorderRadius.circular(10));
    });
  });

  group('a shelf', () {
    DetailShelf shelf(String url) => DetailShelf(title: 'Albums', items: [
          for (var i = 0; i < 30; i++)
            DetailShelfItem(title: 'Card $i', subtitle: 'Album', browseId: 'MPREb_$i', imageUrl: url),
        ]);

    Widget host(DetailShelf shelf) => MaterialApp(home: Scaffold(body: ShelfCarousel(shelf: shelf)));

    testWidgets('builds only the cards near the screen, at a fixed extent', (tester) async {
      _phone(tester);
      await tester.pumpWidget(host(shelf('')));
      expect(tester.widget<ListView>(find.byType(ListView)).itemExtent, 168);
      expect(tester.getTopLeft(find.text('Card 1')).dx - tester.getTopLeft(find.text('Card 0')).dx, 168);
      expect(find.text('Card 8', skipOffstage: false), findsNothing);
    });

    testWidgets('a picture in memory is simply there; a late one fades in', (tester) async {
      _phone(tester);
      const warm = 'https://example.com/warm.jpg';
      await _warm(tester, warm);

      await tester.pumpWidget(host(shelf(warm)));
      expect(find.byType(RawImage), findsWidgets);
      expect(find.byType(AnimatedOpacity), findsNothing);

      await tester.pumpWidget(host(shelf('https://example.com/cold.jpg')));
      expect(find.byType(AnimatedOpacity), findsWidgets);
    });
  });

  group('the latest release', () {
    Widget card(String url) => LatestReleaseCard(
          title: 'Newest',
          imageUrl: url,
          eyebrow: 'Single',
          caption: 'Latest release',
          palette: ArtworkPalette.defaultDark,
          onTap: () {},
        );

    testWidgets('its cover is there at once when the shelf has loaded it', (tester) async {
      _phone(tester);
      const url = 'https://example.com/release.jpg';
      await _warm(tester, url);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: card(url))));
      expect(find.byType(RawImage), findsOneWidget);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      expect(find.byType(AnimatedOpacity), findsNothing);
    });

    testWidgets('it rests in the shelf cards\' box and shares their picture', (tester) async {
      _phone(tester);
      const url = 'https://example.com/shared.jpg';
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: [
            card(url),
            const ShelfCarousel(shelf: DetailShelf(title: 'Albums', items: [
              DetailShelfItem(title: 'Newest', subtitle: 'Single', browseId: 'MPREb_n', imageUrl: url),
            ])),
          ]),
        ),
      ));

      final box = find.descendant(of: find.byType(LatestReleaseCard), matching: find.byType(ShelfCover));
      expect(tester.getSize(box), const Size(100, 100));
      final fill = find.descendant(of: box, matching: find.byType(ColoredBox));
      expect(tester.widget<ColoredBox>(fill).color, Colors.white.withValues(alpha: 0.08));

      final keys = <Object>[
        for (final image in tester.widgetList<Image>(find.byType(Image)))
          await image.image.obtainKey(ImageConfiguration.empty),
      ];
      expect(keys, hasLength(2));
      expect(keys.first, keys.last, reason: 'one request, one decode');
    });
  });
}
