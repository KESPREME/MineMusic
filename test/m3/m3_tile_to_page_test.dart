import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_detail_art.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_detail_frame.dart';
import 'package:music_streaming_app/m3/pages/m3_open.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/widgets/picture_flight.dart';

/// The picture: a colour nothing else on either screen comes near.
const _paint = Color(0xFFFF00FF);
const _size = Size(412, 915);
final _screen = GlobalKey();

/// The tiles under the page, one of which can be taken away.
final _there = ValueNotifier(true);
final _rows = ValueNotifier(30);

/// A photo cropped as an artist's is: its upper half in the colour.
bool _cropped = false;
const _crop = Alignment(0, -.6);
const _photo = Column(children: [
  Expanded(child: SizedBox.expand(child: ColoredBox(color: _paint))),
  Expanded(child: SizedBox.expand(child: ColoredBox(color: Colors.green))),
]);
int _played = 0;
int _pageBuilds = 0, _tileBuilds = 0;

class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) {
    _pageBuilds++;
    return ValueListenableBuilder<int>(
      valueListenable: _rows,
      builder: (context, rows, _) => M3DetailFrame(
        title: 'Record',
        byline: 'The Artist',
        wideCover: _cropped,
        coverNow: _now,
        coverAlignment: _cropped ? _crop : Alignment.center,
        cover: _cropped
            ? const FittedBox(
                fit: BoxFit.cover,
                alignment: _crop,
                clipBehavior: Clip.hardEdge,
                child: SizedBox.square(dimension: 200, child: _photo),
              )
            : const ColoredBox(color: _paint),
        buttons: [TextButton(onPressed: () => _played++, child: const Text('Play'))],
        slivers: [
          SliverList.builder(
            itemCount: rows,
            itemBuilder: (context, i) =>
                SizedBox(height: 56, child: Text('Song $i')),
          ),
        ],
      ),
    );
  }
}

/// The photo a page has gone over to, decoded.
class _Decoded extends ImageProvider<_Decoded> {
  _Decoded(this.image);
  final ui.Image image;

  @override
  Future<_Decoded> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Decoded key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
          SynchronousFuture(ImageInfo(image: image.clone())));
}

ImageProvider? _now;

const _caption = Key('caption');

/// What lies on the tile's picture, and where it comes from.
WidgetBuilder? _over;
String? _url;

Widget _tile(int i) => M3Open(
      corner: 16,
      caption: _over,
      cover: _url,
      page: (_) => const _Page(),
      picture: (_) => _cropped ? _photo : const ColoredBox(color: _paint),
      builder: (context, open) {
        _tileBuilds++;
        return GestureDetector(
          onTap: open,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PictureTile(
                corner: 16,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: SizedBox.square(
                    key: Key('art$i'),
                    dimension: 120,
                    child: const ColoredBox(color: _paint),
                  ),
                ),
              ),
              Text('Tile $i', key: i == 0 ? _caption : null),
            ],
          ),
        );
      },
    );

Future<void> _pump(WidgetTester tester,
    {bool rtl = false,
    bool reduced = false,
    Brightness brightness = Brightness.dark}) async {
  _there.value = true;
  _rows.value = 30;
  tester.view
    ..physicalSize = _size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepaintBoundary(
    key: _screen,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: M3Theme.build(
          scheme: schemeFromSeed(M3Color.fallbackSeed, brightness),
          black: false),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
        child: Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: child!,
        ),
      ),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(24, 560, 24, 0),
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: ValueListenableBuilder<bool>(
              valueListenable: _there,
              builder: (context, there, _) =>
                  there ? _tile(0) : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    ),
  ));
}

/// Where each separate patch of the picture's colour is on screen.
Future<List<Rect>> _pictures(WidgetTester tester) async {
  late List<Rect> found;
  await tester.runAsync(() async {
    final boundary = _screen.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes =
        (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final w = image.width, h = image.height;
    image.dispose();
    bool hit(int i) {
      final at = i * 4;
      return bytes.getUint8(at) > 200 &&
          bytes.getUint8(at + 1) < 60 &&
          bytes.getUint8(at + 2) > 200;
    }

    final seen = List<bool>.filled(w * h, false);
    found = [];
    for (var start = 0; start < w * h; start++) {
      if (seen[start] || !hit(start)) continue;
      var left = w, top = h, right = 0, bottom = 0, count = 0;
      final open = [start];
      seen[start] = true;
      while (open.isNotEmpty) {
        final i = open.removeLast();
        final x = i % w, y = i ~/ w;
        count++;
        if (x < left) left = x;
        if (y < top) top = y;
        if (x + 1 > right) right = x + 1;
        if (y + 1 > bottom) bottom = y + 1;
        for (final n in [
          if (x > 0) i - 1,
          if (x < w - 1) i + 1,
          if (y > 0) i - w,
          if (y < h - 1) i + w,
        ]) {
          if (!seen[n] && hit(n)) {
            seen[n] = true;
            open.add(n);
          }
        }
      }
      if (count > 40) {
        found.add(Rect.fromLTRB(left.toDouble(), top.toDouble(),
            right.toDouble(), bottom.toDouble()));
      }
    }
  });
  return found;
}

/// How far apart the lightest and the darkest pixel in [area] are.
Future<int> _spread(WidgetTester tester, Rect area) async {
  var low = 255, high = 0;
  await tester.runAsync(() async {
    final boundary = _screen.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes =
        (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    for (var y = area.top.ceil(); y < area.bottom.floor(); y++) {
      for (var x = area.left.ceil(); x < area.right.floor(); x++) {
        final green = bytes.getUint8((y * image.width + x) * 4 + 1);
        if (green < low) low = green;
        if (green > high) high = green;
      }
    }
    image.dispose();
  });
  return high - low;
}

M3OpenRoute<dynamic> _route(WidgetTester tester) => ModalRoute.of(
        tester.element(find.byType(M3DetailFrame, skipOffstage: false)))!
    as M3OpenRoute<dynamic>;

RenderFlyingPicture _flyer(WidgetTester tester) =>
    tester.allRenderObjects.whereType<RenderFlyingPicture>().toSet().single;

Future<void> _frames(WidgetTester tester, [int count = 90]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Holds the route at [t].
Future<void> _at(WidgetTester tester, double t) async {
  _route(tester).progress
    ..stop()
    ..value = t;
  await tester.pump();
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('art0')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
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

/// The header's picture at rest.
const _side = 412.0 - 144;
const _header = Rect.fromLTWH((412 - _side) / 2, 8, _side, _side);

void main() {
  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    testWidgets('$theme: one picture at every step, both ways',
        (tester) async {
      await _pump(tester, brightness: brightness);
      final tile = tester.getRect(find.byKey(const Key('art0')));
      await _open(tester);
      for (final t in [0.0, .25, .5, .75, 1.0]) {
        await _at(tester, t);
        final seen = await _pictures(tester);
        expect(seen, hasLength(1), reason: 'opening at $t');
        _near(seen.single, Rect.lerp(tile, _header, t)!, 2, 'opening $t');
      }
      await _frames(tester);
      expect(await _pictures(tester), hasLength(1));

      Navigator.of(tester.element(find.byType(M3DetailFrame))).pop();
      await tester.pump();
      for (final t in [1.0, .75, .5, .25, .001]) {
        await _at(tester, t);
        final seen = await _pictures(tester);
        expect(seen, hasLength(1), reason: 'closing at $t');
        _near(seen.single, Rect.lerp(tile, _header, t)!, 2, 'closing $t');
      }
    });
  }

  testWidgets('it lands on the header art and the header takes over',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _at(tester, .99999);
    final flying = _flyer(tester);
    final art = find.descendant(
        of: find.byType(M3DetailFrame), matching: find.byType(PictureTarget));
    _near(flying.painted!, tester.getRect(art), .5, 'landing');
    _near(flying.painted!, _header, .5, 'the header');
    expect(flying.window!.tlRadiusX, closeTo(28, .1));
    await _at(tester, 1);
    expect(flying.painted, isNull, reason: 'the copy is gone');
    _near((await _pictures(tester)).single, _header, 1, 'the header paints');
  });

  testWidgets('a cropped photo lands on the crop the header shows',
      (tester) async {
    _cropped = true;
    addTearDown(() => _cropped = false);
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    // Wider than high or not, it must be cropped for this to say anything.
    final header = _route(tester).flight.targetRect()!;
    expect((header.width - header.height).abs(), greaterThan(20));
    await _at(tester, .9999);
    expect(_flyer(tester).painted, isNotNull);
    final flying = (await _pictures(tester)).single;
    await _at(tester, 1);
    expect(_flyer(tester).painted, isNull);
    _near((await _pictures(tester)).single, flying, 1.5, 'landed');
  });

  testWidgets('another photo turns into the tile\'s on the way back',
      (tester) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 4, 4),
        Paint()..color = const Color(0xFF00FF00));
    final image =
        await tester.runAsync(() => recorder.endRecording().toImage(4, 4));
    addTearDown(() => _now = null);
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    _now = _Decoded(image!);
    _rows.value = 29;
    await tester.pump();
    Navigator.of(tester.element(find.byType(M3DetailFrame))).pop();
    await tester.pump();
    // It leaves as the header's photo: none of the tile's to be seen.
    await _at(tester, .98);
    expect(_flyer(tester).painted, isNotNull);
    expect(await _pictures(tester), isEmpty);
    // It arrives as the tile's.
    await _at(tester, .05);
    expect(await _pictures(tester), hasLength(1));
  });

  testWidgets('what lies on the picture waits for it to land', (tester) async {
    await _pump(tester);
    await _open(tester);
    await tester.pump(const Duration(milliseconds: 32));
    final button = tester.getRect(find.byIcon(Icons.arrow_back_rounded));
    expect(await _spread(tester, button), lessThan(8), reason: 'not yet there');
    await _frames(tester);
    expect(await _spread(tester, button), greaterThan(40), reason: 'there now');
  });

  testWidgets('a name on a wide picture is there before the buttons',
      (tester) async {
    _cropped = true;
    addTearDown(() => _cropped = false);
    await _pump(tester);
    await _open(tester);
    final flight = _route(tester).flight;
    var seen = false;
    for (var i = 0; i < 90; i++) {
      final over = flight.stage(kStageOverPicture).$1;
      final buttons = flight.stage(kStageButtons).$1;
      if (buttons < .9) expect(over, greaterThanOrEqualTo(buttons));
      if (over > 0 && over < 1) {
        seen = true;
        expect(flight.travel, greaterThan(.95));
      }
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(seen, isTrue);
  });

  testWidgets('what lies on the tile\'s picture fades with it, and is back as '
      'it lands', (tester) async {
    const ink = Key('over');
    _over = (_) => const Align(
          alignment: Alignment.bottomLeft,
          child: SizedBox(
              key: ink,
              width: 60,
              height: 20,
              child: ColoredBox(color: Color(0xFF00FF00))),
        );
    addTearDown(() => _over = null);
    await _pump(tester);
    final tile = tester.getRect(find.byKey(const Key('art0')));
    Future<int> green(Offset at) async {
      late int value;
      await tester.runAsync(() async {
        final image = await (_screen.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage();
        final bytes = (await image.toByteData())!;
        value = bytes.getUint8(
            (at.dy.floor() * image.width + at.dx.floor()) * 4 + 1);
        image.dispose();
      });
      return value;
    }

    // Neither gone nor cut off in the very first frame.
    await tester.tap(find.byKey(const Key('art0')));
    await tester.pump();
    final first = await _pictures(tester);
    expect(first, hasLength(1));
    _near(first.single, tile, 1);
    await tester.pump();
    expect(await green(tile.bottomLeft + const Offset(30, -10)),
        greaterThan(200));

    // From the foot of the picture, wherever that is.
    Future<int> at(double t) async {
      await _at(tester, t);
      return green(
          _flyer(tester).window!.outerRect.bottomLeft + const Offset(30, -10));
    }

    await _at(tester, 0.001);
    expect(_flyer(tester).window!.outerRect.bottomLeft.dy,
        closeTo(tile.bottom, 1));
    expect(await at(.001), greaterThan(240));
    expect(await at(.12), inExclusiveRange(40, 220));
    expect(await at(.3), lessThan(30));
    await _frames(tester);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(await at(.3), lessThan(30));
    expect(await at(.12), inExclusiveRange(40, 220));
    await _frames(tester);
  });

  testWidgets('its colours are read as the finger comes down', (tester) async {
    late File file;
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
          .drawPaint(Paint()..color = const Color(0xFF20A040));
      final image = await recorder.endRecording().toImage(40, 40);
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final dir = await Directory.systemTemp.createTemp('m3warm');
      file = File('${dir.path}/cover.png')
        ..writeAsBytesSync(png.buffer.asUint8List());
    });
    _url = file.path;
    addTearDown(() {
      _url = null;
      try {
        file.parent.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold it: the system's own folder is cleared.
      }
    });
    await _pump(tester);
    expect(M3CoverScope.debugKnows(_url!), isFalse);

    final finger = await tester
        .startGesture(tester.getCenter(find.byKey(const Key('art0'))));
    // Decoding and counting run outside the test's clock.
    for (var i = 0; i < 100 && !M3CoverScope.debugKnows(_url!); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(M3CoverScope.debugKnows(_url!), isTrue);
    await finger.cancel();
  });

  testWidgets('the tile is back in its place afterwards', (tester) async {
    await _pump(tester);
    final tile = tester.getRect(find.byKey(const Key('art0')));
    await _open(tester);
    await _frames(tester);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await _frames(tester);
    expect(find.byType(M3DetailFrame), findsNothing);
    expect(tester.getRect(find.byKey(const Key('art0'))), tile);
    _near((await _pictures(tester)).single, tile, 1, 'the tile');
  });

  testWidgets('the tile keeps its caption while its picture is away',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _at(tester, .1);
    expect(find.byKey(_caption), findsOneWidget);
    expect(await _pictures(tester), hasLength(1));
  });

  testWidgets('back half way turns round from where it is', (tester) async {
    await _pump(tester);
    final tile = tester.getRect(find.byKey(const Key('art0')));
    await _open(tester);
    await tester.pump(const Duration(milliseconds: 64));
    final before = _flyer(tester).painted!;
    final at = _route(tester).animation!.value;
    expect(at, inExclusiveRange(.1, .9));
    Navigator.of(tester.element(find.byType(M3DetailFrame))).pop();
    await tester.pump();
    _near(_flyer(tester).painted!, before, 2, 'no jump as it turns');
    var last = before;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      if (find.byType(M3DetailFrame).evaluate().isEmpty) break;
      final now = _flyer(tester).painted;
      if (now == null) break;
      expect((now.center - last.center).distance, lessThan(40));
      last = now;
    }
    await _frames(tester);
    expect(find.byType(M3DetailFrame), findsNothing);
    _near((await _pictures(tester)).single, tile, 1, 'home again');
  });

  testWidgets('a little scrolled, it flies from where the header is',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    await tester.drag(find.text('Song 2'), const Offset(0, -120));
    await _frames(tester);
    final art = tester.getRect(find.descendant(
        of: find.byType(M3DetailFrame), matching: find.byType(PictureTarget)));
    Navigator.of(tester.element(find.byType(M3DetailFrame))).pop();
    await tester.pump();
    _near(_flyer(tester).painted!, art, 3, 'from the scrolled header');
  });

  testWidgets('scrolled far, the page itself shrinks to the tile',
      (tester) async {
    await _pump(tester);
    final tile = tester.getRect(find.byKey(const Key('art0')));
    await _open(tester);
    await _frames(tester);
    await tester.drag(find.text('Song 2'), const Offset(0, -900));
    await _frames(tester);
    Navigator.of(tester.element(find.byType(M3DetailFrame))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(_flyer(tester).painted, isNull, reason: 'no picture from nowhere');
    final page = tester.getRect(find.byType(M3DetailFrame));
    expect(page.width, inExclusiveRange(tile.width, 412));
    await _frames(tester);
    expect(find.byType(M3DetailFrame), findsNothing);
    _near((await _pictures(tester)).single, tile, 1, 'the tile');
  });

  testWidgets('a tile gone while the page is open: the page fades',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    await _frames(tester);
    _there.value = false;
    await tester.pump();
    Navigator.of(tester.element(find.byType(M3DetailFrame))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(_flyer(tester).painted, isNull);
    expect(tester.getRect(find.byType(M3DetailFrame)), Offset.zero & _size);
    await _frames(tester);
    expect(find.byType(M3DetailFrame), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second tap opens nothing more', (tester) async {
    await _pump(tester);
    final tile = find.byKey(const Key('art0'));
    await tester.tap(tile);
    await tester.tap(tile, warnIfMissed: false);
    await _frames(tester);
    Navigator.of(tester.element(find.byType(M3DetailFrame))).pop();
    await _frames(tester);
    expect(find.byType(M3DetailFrame, skipOffstage: false), findsNothing);
    await _open(tester);
    await _frames(tester);
    expect(find.byType(M3DetailFrame), findsOneWidget, reason: 'and again');
  });

  testWidgets('what cannot be seen yet takes no taps', (tester) async {
    _played = 0;
    await _pump(tester);
    await _open(tester);
    final play = tester.getCenter(find.text('Play'));
    await tester.tapAt(play);
    expect(_played, 0);
    await _frames(tester);
    await tester.tapAt(play);
    expect(_played, 1);
  });

  testWidgets('a page of the other theme on the route asks for its bar',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    expect(_route(tester).flight.stage(kStageBar), (1.0, 0.0));
  });

  testWidgets('a tap during the flight reaches the page', (tester) async {
    await _pump(tester);
    await _open(tester);
    await tester.pump(const Duration(milliseconds: 48));
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await _frames(tester);
    expect(find.byType(M3DetailFrame), findsNothing);
  });

  testWidgets('songs that arrive late move nothing and restart nothing',
      (tester) async {
    await _pump(tester);
    _rows.value = 0;
    await _open(tester);
    await tester.pump(const Duration(milliseconds: 48));
    final art = find.byType(PictureTarget);
    final header = tester.getRect(art);
    final at = _route(tester).animation!.value;
    final picture = _flyer(tester).painted!;
    _rows.value = 30;
    await tester.pump();
    expect(tester.getRect(art), header);
    expect(_route(tester).animation!.value, at);
    expect(_flyer(tester).painted, picture);
  });

  testWidgets('nothing of the page or the tiles is built during the flight',
      (tester) async {
    await _pump(tester);
    await _open(tester);
    final built = <String>[];
    final pages = _pageBuilds, tiles = _tileBuilds;
    debugOnRebuildDirtyWidget = (element, _) =>
        built.add(element.widget.runtimeType.toString());
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 8));
    }
    debugOnRebuildDirtyWidget = null;
    expect(_pageBuilds, pages);
    expect(_tileBuilds, tiles);
    for (final of in [
      '_Page',
      'M3DetailFrame',
      'Scaffold',
      'CustomScrollView',
      'SliverList',
      'Text',
      'PictureTile',
      'PictureSource',
    ]) {
      expect(built, isNot(contains(of)), reason: '$built');
    }
  });

  testWidgets('a back gesture shrinks the page, and lets go from there',
      (tester) async {
    await _pump(tester);
    final tile = tester.getRect(find.byKey(const Key('art0')));
    await _open(tester);
    await _frames(tester);
    final route = _route(tester);
    route.handleStartBackGesture(progress: 1);
    route.handleUpdateBackGestureProgress(progress: .4);
    await tester.pump();
    final held = tester.getRect(find.byType(PictureTarget));
    expect(held.width, lessThan(_side));
    expect(await _pictures(tester), hasLength(1));

    route.handleCancelBackGesture();
    await _frames(tester);
    _near((await _pictures(tester)).single, _header, 1, 'cancelled');

    route.handleStartBackGesture(progress: 1);
    route.handleUpdateBackGestureProgress(progress: .4);
    await tester.pump();
    route.handleCommitBackGesture();
    await tester.pump();
    _near(_flyer(tester).painted!, held, 2, 'from where the finger left it');
    await _frames(tester);
    expect(find.byType(M3DetailFrame), findsNothing);
    _near((await _pictures(tester)).single, tile, 1, 'home');
  });

  testWidgets('right to left', (tester) async {
    await _pump(tester, rtl: true);
    final tile = tester.getRect(find.byKey(const Key('art0')));
    expect(tile.center.dx, greaterThan(206));
    await _open(tester);
    for (final t in [0.0, .5, 1.0]) {
      await _at(tester, t);
      _near((await _pictures(tester)).single, Rect.lerp(tile, _header, t)!,
          2, 'at $t');
    }
  });

  testWidgets('reduced motion: nothing flies, the page only fades',
      (tester) async {
    await _pump(tester, reduced: true);
    await tester.tap(find.byKey(const Key('art0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    expect(_flyer(tester).painted, isNull);
    expect(tester.getRect(find.byType(PictureTarget)), _header);
    expect(find.byType(FadeTransition), findsWidgets);
    await _frames(tester);
    expect(find.byType(M3DetailFrame), findsOneWidget);
  });
}
