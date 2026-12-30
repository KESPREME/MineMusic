import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/album_detail_screen.dart';
import 'package:music_streaming_app/screens/artist_detail_screen.dart';
import 'package:provider/provider.dart';

import 'detail_fakes.dart';

/// Device bug: the More menu of the artist page ran off the side of a phone, so
/// half of each item was cut off and could not be reached.
void main() {
  late DetailProvider p;
  setUpAll(() async => p = await startDetailProvider());
  setUp(() => p.reset());

  const margin = 12.0;
  const statusBar = 24.0;
  const gestureBar = 48.0;

  Future<void> pump(WidgetTester tester, Widget home, Size size, double textScale) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = size * 3.0;
    tester.view.padding = const FakeViewPadding(top: statusBar * 3, bottom: gestureBar * 3);
    tester.view.viewPadding = const FakeViewPadding(top: statusBar * 3, bottom: gestureBar * 3);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
      value: p,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    ));
    await arrive(tester);
  }

  /// Opens [slot]'s menu and checks the body and every item of it: all inside
  /// the screen, clear of the system bars, and hit by a tap at their middle.
  Future<void> expectMenuInside(WidgetTester tester, String slot, List<String> items, Size size) async {
    await tester.tap(find.bySemanticsLabel(slot));
    await arrive(tester);
    final screen = Rect.fromLTRB(
      margin,
      statusBar + margin,
      size.width - margin,
      size.height - gestureBar - margin,
    );
    void inside(Rect rect, String what) {
      const slack = 0.5;
      expect(rect.left, greaterThanOrEqualTo(screen.left - slack), reason: '$what runs off the left');
      expect(rect.right, lessThanOrEqualTo(screen.right + slack), reason: '$what runs off the right');
      expect(rect.top, greaterThanOrEqualTo(screen.top - slack), reason: '$what runs off the top');
      expect(rect.bottom, lessThanOrEqualTo(screen.bottom + slack), reason: '$what runs off the bottom');
    }

    for (final label in items) {
      final item = find.widgetWithText(lgw.GlassMenuItem, label);
      expect(item, findsOneWidget, reason: label);
      inside(tester.getRect(item), label);
      expect(find.text(label).hitTestable(), findsOneWidget, reason: '$label cannot be tapped');
    }
    final body = find
        .ancestor(of: find.widgetWithText(lgw.GlassMenuItem, items.first), matching: find.byType(lgw.GlassContainer))
        .first;
    inside(tester.getRect(body), 'the $slot menu');
    expect(tester.takeException(), isNull, reason: 'a label overflowed');

    // Closed again for the next one.
    await tester.binding.handlePopRoute();
    await arrive(tester);
    expect(find.text(items.first), findsNothing);
  }

  const artistMore = ['Play next', 'Add to queue', 'Save top songs as playlist', 'Download top songs', 'Share'];
  const albumMore = ['Play next', 'Add to queue', 'Save as playlist', 'Download album', 'Share', 'Go to artist'];

  for (final size in const [Size(320, 640), Size(360, 640)]) {
    for (final scale in const [1.0, 1.3]) {
      final shape = '${size.width.toInt()}x${size.height.toInt()} at text $scale';

      testWidgets('the artist menu is on the screen, $shape', (tester) async {
        await pump(tester, const ArtistDetailScreen(artistId: 'UCx', artistName: 'Artist'), size, scale);
        p.artists.last.complete(const ArtistDetailData(name: 'Artist', heroImageUrl: ''));
        await arrive(tester);

        await expectMenuInside(tester, 'More', artistMore, size);
      });

      testWidgets('both album menus are on the screen, $shape', (tester) async {
        await pump(
          tester,
          AlbumDetailScreen(albumId: 'x', albumName: 'Record', artistName: 'Artist', cachedTracks: [
            detailTrack('a'),
            detailTrack('b'),
          ]),
          size,
          scale,
        );

        await expectMenuInside(tester, 'Sort', [for (final s in AlbumSort.values) s.label], size);
        await expectMenuInside(tester, 'More', albumMore, size);
      });
    }
  }

  testWidgets('an item of the artist menu runs', (tester) async {
    await pump(tester, const ArtistDetailScreen(artistId: 'UCx', artistName: 'Artist'), const Size(360, 640), 1.0);
    p.artists.last.complete(const ArtistDetailData(name: 'Artist', heroImageUrl: ''));
    await arrive(tester);
    await tester.tap(find.bySemanticsLabel('More'));
    await arrive(tester);

    await tester.tap(find.text('Add to queue'));
    await arrive(tester);

    expect(find.text('Add to queue'), findsNothing, reason: 'the menu closed: the item was tapped');
  });
}
