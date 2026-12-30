import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/presentation/detail/detail_hero_photo.dart';
import 'package:music_streaming_app/presentation/detail/detail_page_loader.dart';
import 'package:music_streaming_app/presentation/detail/detail_palette.dart';
import 'package:music_streaming_app/screens/album_detail_screen.dart';
import 'package:music_streaming_app/screens/artist_detail_screen.dart';
import 'package:music_streaming_app/utils/app_image_cache.dart';
import 'package:music_streaming_app/utils/artwork_palette_resolver.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/bitchord_detail.dart';
import 'package:music_streaming_app/widgets/fallback_network_image.dart';

import 'detail_fakes.dart';

/// Arrival: nothing jumps, and what is pressed early is not lost.

ArtistDetailData _artist() => ArtistDetailData(
      name: 'Artist',
      heroImageUrl: '',
      monthlyListenerCount: '12M monthly audience',
      topSongs: [for (var i = 0; i < 8; i++) detailTrack('s$i')],
    );

void main() {
  late DetailProvider p;

  setUpAll(() async => p = await startDetailProvider());
  setUp(() => p.reset());

  const artistPage = ArtistDetailScreen(artistId: 'UCx', artistName: 'Artist');
  const albumPage = AlbumDetailScreen(albumId: 'MPREb_x', albumName: 'Record');

  testWidgets('the artist\'s name is where it will be, from the first frame', (tester) async {
    await pumpDetailApp(tester, p, artistPage);
    await tester.pump(const Duration(milliseconds: 100));
    final name = find.byKey(const ValueKey('artist_name'));
    final before = tester.getRect(name);
    expect(find.bySemanticsLabel('Shuffle'), findsOneWidget);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    p.artists.single.complete(_artist());
    await arrive(tester);
    expect(find.byKey(const ValueKey('artist_listeners')), findsOneWidget);
    expect(tester.getRect(name), before);
  });

  testWidgets('the album title is where it will be, artist known or not', (tester) async {
    await pumpDetailApp(tester, p, albumPage);
    await tester.pump(const Duration(milliseconds: 100));
    final title = find.text('Record').first;
    final before = tester.getRect(title);
    final play = tester.getRect(find.bySemanticsLabel('Play'));
    p.albums['MPREb_x']!.complete(albumData([detailTrack('a'), detailTrack('b')]));
    await arrive(tester);
    expect(find.byKey(const ValueKey('album_meta')), findsOneWidget);
    expect(tester.getRect(title), before);
    expect(tester.getRect(find.bySemanticsLabel('Play')), play);
  });

  testWidgets('album: Play pressed early starts the songs when they land', (tester) async {
    await pumpDetailApp(tester, p, albumPage);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    expect(find.bySemanticsLabel('Starting…'), findsOneWidget);
    expect(p.played, isEmpty);
    p.albums['MPREb_x']!.complete(albumData([detailTrack('a'), detailTrack('b')]));
    await arrive(tester);
    expect(p.played, [['a', 'b']]);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
  });

  testWidgets('artist: Shuffle pressed early starts the songs when they land', (tester) async {
    await pumpDetailApp(tester, p, artistPage);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.bySemanticsLabel('Shuffle'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    p.artists.single.complete(_artist());
    await arrive(tester);
    expect(p.played.single, hasLength(8));
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('the colours ease from those on screen to the new ones', (tester) async {
    final entrance = RouteEntrance();
    final palette = DetailPalette(entrance);
    final next = ArtworkPaletteResolver.fromColors(Colors.green);
    ArtworkPaletteResolver.putCached('https://img.test/next.jpg', next);
    final fade = DetailPaletteFade(palette, tester);
    final first = fade.value;
    palette.show('https://img.test/next.jpg');
    expect(fade.value.wash, first.wash, reason: 'nothing jumps');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pump(Motion.colour ~/ 3);
    expect(fade.value.wash, isNot(anyOf(first.wash, next.wash)), reason: 'on its way');
    await tester.pump(Motion.colour);
    expect(fade.value.wash, next.wash);

    // Reduced motion: at once.
    final third = ArtworkPaletteResolver.fromColors(Colors.red);
    ArtworkPaletteResolver.putCached('https://img.test/third.jpg', third);
    fade.still = true;
    palette.show('https://img.test/third.jpg');
    expect(fade.value.wash, third.wash);
    fade.dispose();
    palette.dispose();
    entrance.dispose();
  });

  testWidgets('the tapped picture stands until the large one is decoded', (tester) async {
    const small = 'https://img.test/card.jpg';
    const large = 'https://img.test/page.jpg';
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '.',
    );
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.library == 'image resource service') return;
      previous?.call(details);
    };
    addTearDown(() => FlutterError.onError = previous);
    Widget page(String url) => Directionality(
          textDirection: TextDirection.ltr,
          child: DetailHeroPhoto(tapped: small, url: url, box: const Size(400, 434)),
        );
    // With no decoded copy, the card's picture is read small from the disk.
    bool under() => tester.widgetList<Image>(find.byType(Image)).map((i) => i.image).any((i) =>
        i is ResizeImage &&
        i.width == AppImageCache.cardMemCache &&
        (i.imageProvider as CachedNetworkImageProvider).url == small);

    // The large one is already decoded: what stands under it goes after the fade.
    final provider = FallbackNetworkImage.providerFor(large, memCacheWidth: 1200);
    final image = (await tester.runAsync(() => createTestImage(width: 4, height: 4)))!;
    final key = await provider.obtainKey(ImageConfiguration.empty);
    await tester.pumpWidget(page('https://img.test/slow.jpg'));
    expect(under(), isTrue, reason: 'the large one has not arrived');
    imageCache.putIfAbsent(
      key,
      () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: image))),
    );
    await tester.pumpWidget(page(large));
    expect(under(), isTrue, reason: 'still under the fade');
    await tester.pump(Motion.emphasized * 2);
    await tester.pump();
    expect(under(), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 15));
    imageCache.clear();
  });

  double opacityOf(WidgetTester tester, String text) => tester
      .widget<FadeTransition>(find.ancestor(of: find.text(text), matching: find.byType(FadeTransition)).first)
      .opacity
      .value;

  testWidgets('the rows arrive over the skeleton once, not again', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await pumpDetailApp(tester, p, albumPage, navigator: navigator);
    await tester.pump(const Duration(milliseconds: 100));
    p.albums['MPREb_x']!.complete(albumData([detailTrack('a', name: 'Alpha')]));
    // The rows are laid out, then the clock starts.
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(opacityOf(tester, 'Alpha'), inExclusiveRange(0, 1), reason: 'arriving');
    await arrive(tester);
    expect(opacityOf(tester, 'Alpha'), 1);
    navigator.currentState!.push(MaterialPageRoute(builder: (_) => const SizedBox()));
    await arrive(tester);
    navigator.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(opacityOf(tester, 'Alpha'), 1, reason: 'not on the way back');
    await arrive(tester);
  });

  testWidgets('songs handed over are simply there', (tester) async {
    await pumpDetailApp(tester, p,
        AlbumDetailScreen(albumId: 'x', albumName: 'Record', cachedTracks: [detailTrack('a', name: 'Alpha')]));
    expect(opacityOf(tester, 'Alpha'), 1);
    await arrive(tester);
  });

  testWidgets('a header scrolled off is left alone', (tester) async {
    await pumpDetailApp(tester, p,
        AlbumDetailScreen(albumId: 'x', albumName: 'Record', cachedTracks: [for (var i = 0; i < 40; i++) detailTrack('$i')]));
    await arrive(tester);
    final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    List<Transform> moved() => tester
        .widgetList<Transform>(find.descendant(
            of: find.byType(ImmersiveHeader, skipOffstage: false),
            matching: find.byType(Transform, skipOffstage: false),
            skipOffstage: false))
        .toList();
    scroll.jumpTo(100);
    await tester.pump();
    final near = moved();
    scroll.jumpTo(140);
    await tester.pump();
    expect(identical(moved().first, near.first), isFalse, reason: 'it follows while in view');
    scroll.jumpTo(500);
    await tester.pump();
    final gone = moved();
    scroll.jumpTo(560);
    await tester.pump();
    final after = moved();
    expect(after, hasLength(gone.length));
    for (var i = 0; i < after.length; i++) {
      expect(identical(after[i], gone[i]), isTrue);
    }
  });

  testWidgets('play and pause rebuild the current row only', (tester) async {
    await pumpDetailApp(tester, p,
        AlbumDetailScreen(albumId: 'x', albumName: 'Record', cachedTracks: [detailTrack('a'), detailTrack('b')]));
    await arrive(tester);
    InkWell row(String id) => tester.widget<InkWell>(
        find.ancestor(of: find.text('Song $id'), matching: find.byType(InkWell)).first);
    p.setPlayback(detailTrack('a'), isPlaying: true);
    await tester.pump();
    final a = row('a');
    final b = row('b');
    p.setPlayback(detailTrack('a'));
    await tester.pump();
    expect(identical(row('a'), a), isFalse);
    expect(identical(row('b'), b), isTrue);
  });

  testWidgets('a song listed twice keeps both its numbers', (tester) async {
    final twice = detailTrack('a', name: 'Refrain');
    await pumpDetailApp(tester, p,
        AlbumDetailScreen(albumId: 'x', albumName: 'Record', cachedTracks: [twice, detailTrack('b'), twice]));
    await arrive(tester);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    await tester.tap(find.text('Refrain').last);
    await tester.pump();
    expect(p.played.single, ['a', 'b', 'a']);
    expect(p.startedAt, 2);
  });

  testWidgets('shelves are built as they are reached, and keep their place', (tester) async {
    DetailShelf shelf(int n) => DetailShelf(title: 'Shelf $n', items: [
          for (var i = 0; i < 12; i++)
            DetailShelfItem(title: 'S$n item $i', subtitle: '', browseId: 'MPREb_$n$i', imageUrl: ''),
        ]);
    await pumpDetailApp(tester, p, artistPage);
    p.artists.single.complete(ArtistDetailData(
        name: 'Artist', heroImageUrl: '', shelves: [for (var n = 0; n < 8; n++) shelf(n)]));
    await arrive(tester);
    expect(find.text('Shelf 7', skipOffstage: false), findsNothing, reason: 'not built yet');
    expect(tester.widgetList(find.byType(ShelfCarousel, skipOffstage: false)).length, lessThan(8));

    await tester.drag(find.text('S0 item 0'), const Offset(-600, 0));
    await arrive(tester);
    expect(find.text('S0 item 0'), findsNothing);
    final scroll = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await arrive(tester);
    expect(find.text('Shelf 0', skipOffstage: false), findsNothing, reason: 'let go');
    scroll.jumpTo(0);
    await arrive(tester);
    expect(find.text('Shelf 0'), findsOneWidget);
    expect(find.text('S0 item 0'), findsNothing, reason: 'still where it was left');
  });

  testWidgets('another song started meanwhile wins over the early press', (tester) async {
    await pumpDetailApp(tester, p, artistPage);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    p.setPlayback(detailTrack('elsewhere'), isPlaying: true);
    p.artists.single.complete(_artist());
    await arrive(tester);
    expect(p.played, isEmpty);
  });
}
