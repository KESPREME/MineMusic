import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/presentation/detail/detail_hero_photo.dart';
import 'package:music_streaming_app/presentation/detail/detail_palette.dart';
import 'package:music_streaming_app/screens/album_detail_screen.dart';
import 'package:music_streaming_app/utils/artwork_palette_resolver.dart';
import 'package:music_streaming_app/widgets/bitchord_detail/bitchord_detail.dart';
import 'package:music_streaming_app/widgets/fallback_network_image.dart';

import 'detail_fakes.dart';

/// Opening a page: what is there in the first frame, what colour it is before the
/// picture has been read, and how the wait hands over to the list.
void main() {
  late DetailProvider p;
  setUpAll(() async => p = await startDetailProvider());
  setUp(() {
    p.reset();
    imageCache.clear();
    imageCache.clearLiveImages();
    DetailPalette.debugResolve = null;
  });
  tearDown(() => DetailPalette.debugResolve = null);

  group('the header picture', () {
    /// Nothing answers the network or the disk in a test.
    void quietImages(WidgetTester tester) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => '.',
      );
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.library == 'image resource service') return;
        previous?.call(details);
      };
      addTearDown(() => FlutterError.onError = previous);
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 15));
    }

    /// Puts a decoded picture in the cache under [provider], as a card would.
    Future<void> decode(WidgetTester tester, ImageProvider provider) async {
      final image = (await tester.runAsync(() => createTestImage(width: 4, height: 4)))!;
      final key = await provider.obtainKey(ImageConfiguration.empty);
      imageCache.putIfAbsent(
        key,
        () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: image))),
      );
    }

    const url = 'https://img.test/card.jpg';
    const page = Directionality(
      textDirection: TextDirection.ltr,
      child: DetailHeroPhoto(tapped: url, url: 'https://img.test/page.jpg', box: Size(400, 434)),
    );

    // The test view is at 3x.
    final drawnBy = <String, ImageProvider>{
      'a shelf card (400 square)': const ResizeImage(CachedNetworkImageProvider(url), width: 400, height: 400),
      'a top song (160 square)': const ResizeImage(CachedNetworkImageProvider(url), width: 160, height: 160),
      'the latest release (300 wide)': const ResizeImage(CachedNetworkImageProvider(url), width: 300),
      'the search artist grid (Image.network)': const NetworkImage(url),
      'a search row (64dp Image.network)': const ResizeImage(NetworkImage(url), width: 192, height: 192),
    };

    for (final entry in drawnBy.entries) {
      testWidgets('is there in the first frame after ${entry.key}', (tester) async {
        quietImages(tester);
        await decode(tester, entry.value);

        await tester.pumpWidget(page);

        expect(
          tester.widgetList<RawImage>(find.byType(RawImage)).any((i) => i.image != null),
          isTrue,
        );
        await settle(tester);
      });
    }

    test('a portrait is asked for in the header\'s own shape', () {
      const host = 'https://lh3.googleusercontent.com/abc';
      expect(croppedLink('$host=w226-h226-l90-rj', 1080, 1320), '$host=w1080-h1320-p-l90-rj');
      expect(croppedLink('$host=s88-c-k', 1080, 1320), '$host=w1080-h1320-p-l90-rj');
      expect(croppedLink(host, 1080, 1320), '$host=w1080-h1320-p-l90-rj');
      expect(croppedLink('https://i.ytimg.com/vi/x/hqdefault.jpg', 1080, 1320), isNull);
    });

    testWidgets('portraits are cut and decoded at the header\'s pixels, covers stay square', (tester) async {
      quietImages(tester);
      const source = 'https://lh3.googleusercontent.com/abc=w226-h226-l90-rj';
      Widget photo({required bool crop}) => Directionality(
            textDirection: TextDirection.ltr,
            child: DetailHeroPhoto(url: source, box: const Size(360, 413), crop: crop),
          );
      FallbackNetworkImage drawn() => tester.widget<FallbackNetworkImage>(find.byType(FallbackNetworkImage));

      await tester.pumpWidget(photo(crop: true));
      // 1080 x 1239 pixels, up to the next step of 120.
      expect(drawn().urls.first, 'https://lh3.googleusercontent.com/abc=w1080-h1320-p-l90-rj');
      expect(drawn().urls, contains('https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj'));
      expect(drawn().memCacheWidth, 1080);

      await tester.pumpWidget(photo(crop: false));
      expect(drawn().urls.first, 'https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj');
      expect(drawn().memCacheWidth, 1080);
      await settle(tester);
    });
  });

  group('before the picture has been read', () {
    testWidgets('the page is neutral, then takes the colours', (tester) async {
      const red = Color(0xFFE02020);
      const answer = ArtworkPalette(
        background: Color(0xFF100000),
        wash: Color(0xFF200000),
        elevated: Color(0xFF300000),
        accent: red,
        onBackground: Colors.white,
        onBackgroundVariant: Colors.white,
        divider: Colors.white,
      );
      var asked = false;
      DetailPalette.debugResolve = (url) async {
        asked = true;
        // Not until the songs are in.
        await Future<void>.delayed(const Duration(seconds: 2));
        return answer;
      };
      await pumpDetailApp(
        tester,
        p,
        const AlbumDetailScreen(
          albumId: 'MPREb_a',
          albumName: 'Record',
          artistName: 'Someone',
          albumImage: 'local-cover',
        ),
      );
      await arrive(tester);
      expect(asked, isTrue);

      Color artist() => tester.widget<Text>(find.text('Someone')).style!.color!;
      double glow() => tester.widget<ArtworkWash>(find.byType(ArtworkWash)).tint!();
      final boxes = tester
          .widgetList<Container>(
              find.descendant(of: find.byType(BitchordTracklistSkeleton), matching: find.byType(Container)))
          .map((c) => (c.decoration! as BoxDecoration).color!);

      expect(artist(), Colors.white);
      expect(glow(), 0);
      expect(boxes, isNotEmpty);
      for (final c in boxes) {
        expect((c.r, c.g, c.b), (1.0, 1.0, 1.0), reason: 'white');
        expect(c.a, lessThan(0.2));
      }

      await tester.pump(const Duration(seconds: 2));
      await tester.pump(Motion.colour ~/ 2);
      await tester.pump(Motion.colour ~/ 4);
      expect(glow(), inExclusiveRange(0, 1));
      await tester.pump(Motion.colour);
      expect(glow(), 1);
      expect(artist(), isNot(Colors.white));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 15));
    });
  });

  group('the hand-over', () {
    /// How solid the waiting rows are; 0 once they are gone.
    double skeleton(WidgetTester tester) {
      if (find.byType(BitchordTracklistSkeleton).evaluate().isEmpty) return 0;
      final fade = find.ancestor(of: find.byType(BitchordTracklistSkeleton), matching: find.byType(Opacity));
      return fade.evaluate().isEmpty ? 1 : tester.widget<Opacity>(fade.first).opacity;
    }

    /// How solid the first song is; 0 while there is none.
    double song(WidgetTester tester) {
      if (find.text('Song a').evaluate().isEmpty) return 0;
      final fade = find.ancestor(of: find.text('Song a'), matching: find.byType(FadeTransition));
      return tester.widget<FadeTransition>(fade.first).opacity.value;
    }

    testWidgets('the waiting rows stay until the songs can be seen, however slow they are to build',
        (tester) async {
      await pumpDetailApp(tester, p, const AlbumDetailScreen(albumId: 'MPREb_a', albumName: 'Record'));
      await arrive(tester);
      expect(skeleton(tester), 1);

      p.albums['MPREb_a']!.complete(albumData([detailTrack('a'), detailTrack('b')]));
      // The frame that first builds the rows, and then a very late one.
      await tester.pump();
      expect(skeleton(tester), 1);
      await tester.pump(const Duration(milliseconds: 600));
      expect(skeleton(tester), 1, reason: 'the fade starts after the rows are laid out');

      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(skeleton(tester) + song(tester), greaterThan(0.6), reason: 'frame $i is not blank');
      }
      expect(song(tester), 1);
      expect(find.byType(BitchordTracklistSkeleton), findsNothing);
    });
  });

  group('rows', () {
    testWidgets('name an artist only where it is not the album\'s', (tester) async {
      await pumpDetailApp(
        tester,
        p,
        AlbumDetailScreen(
          albumId: 'x',
          albumName: 'Record',
          artistName: 'Artist',
          cachedTracks: [
            detailTrack('a'),
            detailTrack('b').copyWith(artistName: 'Artist & Guest'),
          ],
        ),
      );
      await arrive(tester);

      expect(find.text('Artist'), findsOneWidget, reason: 'the header only');
      expect(find.text('Artist & Guest'), findsOneWidget);
      final row = find.ancestor(of: find.text('Song a'), matching: find.byType(InkWell)).first;
      expect(tester.getSize(row).height, greaterThanOrEqualTo(56));
    });
  });
}
