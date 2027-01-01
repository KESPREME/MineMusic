import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/glass_picture_flight.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/models/bitchord_page_models.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/home/home_view_mode.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/album_detail_screen.dart';
import 'package:music_streaming_app/screens/artist_detail_screen.dart';
import 'package:music_streaming_app/screens/home_screen.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/home/home_models.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/picture_flight.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_collections_test.dart' show AlbumProvider, album;

/// The picture: a colour nothing else on either screen comes near.
const _paint = Color(0xFFFF00FF);
const _size = Size(412, 915);
const _tile = Rect.fromLTWH(24, 640, 120, 120);
final _screen = GlobalKey();
final _there = ValueNotifier(true);

class _Albums extends AlbumProvider {
  // The real load fails in a test, which is not what Home is shown for.
  @override
  bool get isHomeLoadExhausted => false;
  @override
  bool get isHomeLoading => false;

  /// Held back until a test lets the songs arrive.
  final List<Track> late = [];
  bool slow = false;

  @override
  Future<AlbumDetailData> fetchAlbumPageData(String browseId) async {
    if (slow) await Future<void>.delayed(const Duration(milliseconds: 150));
    return AlbumDetailData(
      title: 'Fresh album',
      artistName: 'Artist A',
      coverUrl: '',
      tracks: [
        for (var i = 0; i < 30; i++)
          Track(
            id: 'song${i.toString().padLeft(7, '0')}',
            trackName: 'Song $i',
            artistName: 'Artist A',
            albumName: 'Fresh album',
            albumArtUrl: '',
            previewUrl: '',
          ),
      ],
    );
  }
}

Widget _app(_Albums music,
        {required Widget home, bool rtl = false, bool reduced = false}) =>
    RepaintBoundary(
      key: _screen,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: music),
          ChangeNotifierProvider<AuthService>.value(value: AuthService()),
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
          ChangeNotifierProvider<HomeViewModeStore>.value(
              value: HomeViewModeStore()),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: GlassTheme.build(AccentColors.peach),
          builder: (context, child) => MediaQuery(
            data:
                MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: Directionality(
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              child: child!,
            ),
          ),
          home: home,
        ),
      ),
    );

/// Made in [setUp], outside the test's clock: its own timers are not the
/// page's.
late _Albums _music;

/// A list with one tile in it, which opens the album page as Home does.
Widget _list() => Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fromRect(
            rect: _tile,
            child: ValueListenableBuilder<bool>(
              valueListenable: _there,
              builder: (context, there, _) => !there
                  ? const SizedBox.shrink()
                  : PictureSource(
                      picture: (_) => const ColoredBox(color: _paint),
                      builder: (context, source) => GestureDetector(
                        key: const Key('tile'),
                        onTap: () {
                          if (source.flight != null) return;
                          Navigator.of(context).push(GlassPictureRoute<void>(
                            builder: (_) => const AlbumDetailScreen(
                              albumId: 'MPREb_x',
                              albumName: 'Fresh album',
                              artistName: 'Artist A',
                            ),
                            source: source,
                          ));
                        },
                        child: const PictureTile(
                          corner: 16,
                          child: ClipRRect(
                            borderRadius: BorderRadius.all(Radius.circular(16)),
                            child: ColoredBox(color: _paint),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );

Future<_Albums> _pump(WidgetTester tester,
    {bool rtl = false,
    bool reduced = false,
    Size size = _size,
    double textScale = 1,
    bool slow = false}) async {
  _there.value = true;
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduced);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final music = _music..slow = slow;
  await tester
      .pumpWidget(_app(music, home: _list(), rtl: rtl, reduced: reduced));
  return music;
}

Finder get _page => find.byType(AlbumDetailScreen, skipOffstage: false);

GlassPictureRoute<dynamic> _route(WidgetTester tester) =>
    ModalRoute.of(tester.element(_page))! as GlassPictureRoute<dynamic>;

RenderFlyingPicture _flyer(WidgetTester tester) =>
    tester.allRenderObjects.whereType<RenderFlyingPicture>().toSet().single;

Future<void> _frames(WidgetTester tester, [int count = 90]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('tile')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
}

/// Holds the route at [t].
Future<void> _at(WidgetTester tester, double t) async {
  _route(tester).progress
    ..stop()
    ..value = t;
  await tester.pump();
}

Future<void> _back(WidgetTester tester) async {
  Navigator.of(tester.element(_page)).pop();
  await tester.pump();
}

void _near(Rect a, Rect b, double by, [String? reason]) {
  for (final (x, y) in [
    (a.left, b.left),
    (a.top, b.top),
    (a.right, b.right),
    (a.bottom, b.bottom),
  ]) {
    expect(x, closeTo(y, by), reason: '$reason: $a is not $b');
  }
}

/// The screen's pixels, to be read with [_at] offsets.
Future<(ByteData, int)> _pixels(WidgetTester tester) async {
  late ByteData bytes;
  late int width;
  await tester.runAsync(() async {
    final boundary = _screen.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage();
    width = image.width;
    bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
  });
  return (bytes, width);
}

/// The box round every pixel of the picture's colour, and how many there are.
Future<(Rect, int)> _picture(WidgetTester tester) async {
  final (bytes, w) = await _pixels(tester);
  var left = w, top = 100000, right = 0, bottom = 0, count = 0;
  for (var i = 0; i < bytes.lengthInBytes; i += 4) {
    if (bytes.getUint8(i) > 200 &&
        bytes.getUint8(i + 1) < 60 &&
        bytes.getUint8(i + 2) > 200) {
      final x = (i ~/ 4) % w, y = (i ~/ 4) ~/ w;
      count++;
      if (x < left) left = x;
      if (y < top) top = y;
      if (x + 1 > right) right = x + 1;
      if (y + 1 > bottom) bottom = y + 1;
    }
  }
  return (
    Rect.fromLTRB(left.toDouble(), top.toDouble(), right.toDouble(),
        bottom.toDouble()),
    count
  );
}

/// How far apart the lightest and the darkest pixel in [area] are.
Future<int> _spread(WidgetTester tester, Rect area) async {
  final (bytes, w) = await _pixels(tester);
  var low = 255, high = 0;
  for (var y = area.top.ceil(); y < area.bottom.floor(); y++) {
    for (var x = area.left.ceil(); x < area.right.floor(); x++) {
      final green = bytes.getUint8((y * w + x) * 4 + 1);
      if (green < low) low = green;
      if (green > high) high = green;
    }
  }
  return high - low;
}

Rect _header(WidgetTester tester) =>
    tester.getRect(find.byType(PictureTarget, skipOffstage: false));

Rect _expected(Rect header, double t) => Rect.lerp(_tile, header,
    Motion.drain.transform((t / .6).clamp(0.0, 1.0)))!;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _music = _Albums();
  });

  testWidgets('one picture at every step, both ways', (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    final header = _header(tester);
    await _back(tester);
    await _frames(tester);

    await _open(tester);
    for (final t in [0.0, .25, .5, .75, .999]) {
      await _at(tester, t);
      _near(_flyer(tester).painted!, _expected(header, t), .5, 'opening $t');
      // Later the header's own shade and title lie over it.
      if (t > .5) continue;
      final (seen, count) = await _picture(tester);
      // One patch: its pixels fill its own box, rounded corners apart.
      expect(count / (seen.width * seen.height), greaterThan(.9),
          reason: 'opening $t');
      _near(seen, _expected(header, t), 2, 'seen opening $t');
    }
    await _at(tester, 1);
    await _back(tester);
    for (final t in [.999, .75, .5, .25, .001]) {
      await _at(tester, t);
      _near(_flyer(tester).painted!, _expected(header, t), .5, 'closing $t');
      if (t > .5) continue;
      final (seen, count) = await _picture(tester);
      expect(count / (seen.width * seen.height), greaterThan(.9),
          reason: 'closing $t');
      _near(seen, _expected(header, t), 2, 'seen closing $t');
    }
  });

  testWidgets('it lands on the header photo and the list stands still',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _at(tester, .99999);
    _near(_flyer(tester).painted!, _header(tester), .5, 'landing');
    expect(_header(tester).topLeft, Offset.zero);
    expect(_header(tester).width, 412);
    // Neither page slides.
    expect(tester.getRect(_page), Offset.zero & _size);
    expect(tester.getRect(find.byKey(const Key('tile'), skipOffstage: false)),
        _tile);
    await _at(tester, 1);
    expect(_flyer(tester).painted, isNull, reason: 'the header takes over');
  });

  testWidgets('the ground dims the list, then the details follow',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    final row = tester.getRect(find.text('Song 1')).inflate(2);
    final full = await _spread(tester, row);
    expect(full, greaterThan(100));
    await _back(tester);
    await _frames(tester);

    await _open(tester);
    await _at(tester, .5);
    expect(await _spread(tester, row), lessThan(12),
        reason: 'the ground is there, the songs are not');
    await _at(tester, .85);
    expect(await _spread(tester, row), inExclusiveRange(12, full - 20),
        reason: 'on their way in');
    await _at(tester, 1);
    expect(await _spread(tester, row), greaterThan(full - 10));
  });

  testWidgets('back: the details go first, the tile is whole afterwards',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    final row = tester.getRect(find.text('Song 1')).inflate(2);
    await _back(tester);
    await _at(tester, .66);
    expect(await _spread(tester, row), lessThan(12), reason: 'songs gone');
    _near(_flyer(tester).painted!, _header(tester), .5, 'picture not yet');
    _route(tester).progress.reverse();
    await _frames(tester);
    expect(_page, findsNothing);
    final (seen, _) = await _picture(tester);
    _near(seen, _tile, 1, 'home');
  });

  testWidgets('back half way turns round from where it is', (tester) async {
    await _pump(tester);
    await _open(tester);
    await tester.pump(const Duration(milliseconds: 60));
    final before = _flyer(tester).painted!;
    expect(_route(tester).progress.value, inExclusiveRange(.1, .5));
    await _back(tester);
    _near(_flyer(tester).painted!, before, 2, 'no jump as it turns');
    await _frames(tester);
    expect(_page, findsNothing);
    final (seen, _) = await _picture(tester);
    _near(seen, _tile, 1, 'home again');
    expect(tester.takeException(), isNull);
  });

  testWidgets('scrolled far, the page slides away instead', (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    await tester.drag(find.text('Song 2'), const Offset(0, -900));
    await _frames(tester);
    await _back(tester);
    await tester.pump(const Duration(milliseconds: 150));
    expect(_flyer(tester).painted, isNull, reason: 'no picture from nowhere');
    expect(tester.getRect(_page).left, greaterThan(20));
    await _frames(tester);
    expect(_page, findsNothing);
    final (seen, _) = await _picture(tester);
    _near(seen, _tile, 1, 'the tile');
  });

  testWidgets('a tile gone while the page is open: the page slides away',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    _there.value = false;
    await tester.pump();
    await _back(tester);
    await tester.pump(const Duration(milliseconds: 150));
    expect(_flyer(tester).painted, isNull);
    expect(tester.getRect(_page).left, greaterThan(20));
    await _frames(tester);
    expect(_page, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second tap opens nothing more', (tester) async {
    await _pump(tester);
    final tile = find.byKey(const Key('tile'));
    await tester.tap(tile);
    await tester.tap(tile, warnIfMissed: false);
    await _frames(tester);
    await _back(tester);
    await _frames(tester);
    expect(_page, findsNothing);
    await _open(tester);
    await _frames(tester);
    expect(_page, findsOneWidget, reason: 'and again');
  });

  testWidgets('a tap during the flight reaches the page', (tester) async {
    await _pump(tester);
    await _open(tester);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.byIcon(Icons.arrow_back_rounded),
        warnIfMissed: false);
    await _frames(tester);
    expect(_page, findsNothing);
  });

  testWidgets('songs that arrive late move nothing and restart nothing',
      (tester) async {
    await _pump(tester, slow: true);
    await _open(tester);
    await tester.pump(const Duration(milliseconds: 100));
    final header = _header(tester);
    final at = _route(tester).progress.value;
    expect(find.text('Song 1'), findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    expect(_header(tester), header);
    expect(_route(tester).progress.value, greaterThan(at));
    await _frames(tester);
    expect(find.text('Song 1'), findsOneWidget);
    expect(_header(tester), header);
  });

  testWidgets('nothing of either page is built during the flight',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    await _back(tester);
    await _frames(tester);
    await _open(tester);
    // The songs are asked for once the page is in: nothing changes before.
    final built = <String>[];
    debugOnRebuildDirtyWidget = (element, _) =>
        built.add(element.widget.runtimeType.toString());
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    debugOnRebuildDirtyWidget = null;
    for (final of in [
      'AlbumDetailScreen',
      'ImmersiveHeader',
      'CustomScrollView',
      'DetailHeroPhoto',
      'DetailTopBar',
      'PictureSource',
      'PictureTile',
      'FlyingPicture',
    ]) {
      expect(built, isNot(contains(of)), reason: '$built');
    }
  });

  testWidgets('a back swipe brings the picture with the finger',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    final header = _header(tester);
    final route = _route(tester);
    route.handleStartBackGesture(progress: 1);
    route.handleUpdateBackGestureProgress(progress: .4);
    await tester.pump();
    _near(_flyer(tester).painted!, _expected(header, .4), .5, 'held');

    route.handleCancelBackGesture();
    await _frames(tester);
    expect(_flyer(tester).painted, isNull, reason: 'whole again');
    expect(_header(tester), header);

    route.handleStartBackGesture(progress: 1);
    route.handleUpdateBackGestureProgress(progress: .4);
    await tester.pump();
    Navigator.of(tester.element(_page)).pop();
    await tester.pump();
    _near(_flyer(tester).painted!, _expected(header, .4), .5, 'let go');
    await _frames(tester);
    expect(_page, findsNothing);
  });

  testWidgets('right to left', (tester) async {
    await _pump(tester, rtl: true);
    await _open(tester);
    await _at(tester, .5);
    final (seen, _) = await _picture(tester);
    _near(seen, _expected(_header(tester), .5), 2, 'half way');
  });

  testWidgets('reduced motion: nothing flies, the page fades in shortly',
      (tester) async {
    await _pump(tester, reduced: true);
    await _open(tester);
    await tester.pump(const Duration(milliseconds: 40));
    expect(_flyer(tester).painted, isNull);
    expect(_route(tester).progress.value, inExclusiveRange(0, 1));
    expect(tester.getRect(_page), Offset.zero & _size);
    await tester.pump(Motion.fast);
    expect(_route(tester).progress.value, 1);
    await _frames(tester);
    await _back(tester);
    await tester.pump(Motion.fast);
    await tester.pump(const Duration(milliseconds: 32));
    expect(_page, findsNothing);
  });

  testWidgets('a small phone with larger text', (tester) async {
    await _pump(tester, size: const Size(360, 800), textScale: 1.3);
    await _open(tester);
    await _frames(tester);
    expect(tester.takeException(), isNull);
  });

  group('the real Home screen', () {
    Future<_Albums> home(WidgetTester tester, HomeFeed feed) async {
      tester.view
        ..physicalSize = const Size(1200, 4200)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final music = _music..setTestHomeFeed(feed);
      await tester.pumpWidget(_app(music, home: const HomeScreen()));
      await tester.pumpAndSettle();
      return music;
    }

    HomeFeed rail(HomePresentation as, List<HomeItem> items) => HomeFeed(
          sections: [
            HomeSection(
                id: 'id_shelf',
                title: 'New releases',
                items: items,
                presentation: as),
          ],
          fetchedAt: DateTime.now(),
          source: 'ytm_home',
        );

    List<HomeItem> albums() => [
          for (var i = 0; i < 3; i++)
            album(id: 'MPREb_$i', title: 'Record $i'),
        ];

    for (final as in [HomePresentation.artworkRail, HomePresentation.grid]) {
      testWidgets('${as.name}: an album opens by its picture', (tester) async {
        await home(tester, rail(as, albums()));
        await tester.tap(find.text('Record 0'));
        await _frames(tester, 40);
        expect(ModalRoute.of(tester.element(_page)),
            isA<GlassPictureRoute<dynamic>>());
        await _back(tester);
        await _frames(tester, 40);
        expect(_page, findsNothing);
        expect(tester.takeException(), isNull);
        // The page's wait for its cover's colours runs out.
        await tester.pump(const Duration(seconds: 5));
      });
    }

    testWidgets('an artist opens by the portrait', (tester) async {
      await home(
          tester,
          rail(HomePresentation.artistRail, [
            for (var i = 0; i < 3; i++)
              HomeItem(
                id: 'UC_$i',
                browseId: 'UC_$i',
                title: 'Singer $i',
                subtitle: '',
                artworkUrl: 'https://example.com/$i.jpg',
                contentType: HomeContentType.artist,
              ),
          ]));
      await tester.tap(find.text('Singer 0'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final page = find.byType(ArtistDetailScreen, skipOffstage: false);
      expect(ModalRoute.of(tester.element(page)),
          isA<GlassPictureRoute<dynamic>>());
      // The portrait is on its way, larger than it was.
      expect(_flyer(tester).painted!.width, greaterThan(72));
      await _frames(tester, 60);
      Navigator.of(tester.element(page)).pop();
      await _frames(tester, 60);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('double tap on one navigator opens one page', (tester) async {
      await home(tester, rail(HomePresentation.artworkRail, albums()));
      await tester.tap(find.text('Record 0'));
      await tester.tap(find.text('Record 0'), warnIfMissed: false);
      await _frames(tester, 40);
      expect(_page, findsOneWidget);
      await _back(tester);
      await _frames(tester, 40);
      expect(_page, findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets(
        'a fresh navigator right after a push opens its page immediately',
        (tester) async {
      tester.view
        ..physicalSize = const Size(2400, 4200)
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      // Two independent Navigators mounted side by side so switching between
      // them takes milliseconds (well under the 250ms debounce window).
      final music = _music
        ..setTestHomeFeed(rail(HomePresentation.artworkRail, albums()));
      await tester.pumpWidget(
        _app(
          music,
          home: Row(
            children: [
              Expanded(
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => const HomeScreen(),
                  ),
                ),
              ),
              Expanded(
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => const HomeScreen(),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap in the first navigator, then immediately tap in the second.
      await tester.tap(find.text('Record 0').first);
      await tester.tap(find.text('Record 0').last);
      await _frames(tester, 40);
      expect(_page, findsNWidgets(2));
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
