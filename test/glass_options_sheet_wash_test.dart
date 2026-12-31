import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/blurred_backdrop.dart';
import 'package:music_streaming_app/widgets/glass_options_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// THE SONG SHEET'S ARTWORK WASH.
///
/// The sheet's header wash used to be `ImageFiltered(blur 45)` over an 800 px
/// decode, scaled 1.4x: re-blurred on the GPU every frame of the 320 ms slide,
/// the 520 ms entrance and every press inside. It is now baked once by
/// [BlurredBackdrop] and drawn as one image.
///
/// Also pinned here: the sheet does not rebuild for provider changes it does
/// not show, and still follows the ones it does.

class _P extends MusicProvider {
  /// A notify that changes nothing the sheet shows.
  void ping() => notifyListeners();
}

/// A picture with hard edges and colour contrast, [px] square: the same drawing
/// at any size, so a small decode and a large one differ only in resolution.
Future<ui.Image> _art(int px) {
  final recorder = ui.PictureRecorder();
  final c = Canvas(recorder)..scale(px / 128);
  c.drawRect(const Rect.fromLTWH(0, 0, 128, 128), Paint()..color = const Color(0xFF204080));
  c.drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = const Color(0xFFE04040));
  c.drawRect(const Rect.fromLTWH(64, 0, 64, 40), Paint()..color = const Color(0xFF30C060));
  c.drawCircle(const Offset(96, 96), 30, Paint()..color = const Color(0xFFF0E060));
  c.drawRect(const Rect.fromLTWH(10, 90, 30, 30), Paint()..color = const Color(0xFFFFFFFF));
  return recorder.endRecording().toImage(px, px);
}

Future<File> _artFile(Directory dir, String name) async {
  final image = await _art(64);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return File('${dir.path}/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
}

Track _track(String id, String art) => Track(
      id: id,
      trackName: 'Wavin Flag',
      artistName: "K'naan",
      albumName: 'Troubadour',
      albumArtUrl: art,
      previewUrl: '',
      source: 'youtube',
    );

/// Real async work (decode, bake) finishing under the fake clock, however long
/// a busy machine takes over [until].
Future<void> _settle(WidgetTester tester, {Finder? until}) async {
  for (var i = 0;
      i < 12 || (until != null && i < 400 && until.evaluate().isEmpty);
      i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<ByteData> _pixels(RenderRepaintBoundary boundary) async {
  final image = await boundary.toImage(pixelRatio: 1.0);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return data!;
}

({double mean, int max}) _diff(ByteData a, ByteData b) {
  expect(a.lengthInBytes, b.lengthInBytes);
  var sum = 0, max = 0, n = 0;
  for (var i = 0; i < a.lengthInBytes; i += 4) {
    for (var ch = 0; ch < 3; ch++) {
      final d = (a.getUint8(i + ch) - b.getUint8(i + ch)).abs();
      sum += d;
      if (d > max) max = d;
      n++;
    }
  }
  return (mean: sum / n, max: max);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _P p;
  late ThemeProvider themes;
  late Directory dir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final ready = Completer<void>();
    final original = debugPrint;
    debugPrint = (msg, {wrapWidth}) {
      if (msg != null &&
          msg.contains('Initialization complete') &&
          !ready.isCompleted) {
        ready.complete();
      }
    };
    p = _P();
    themes = ThemeProvider();
    await ready.future.timeout(const Duration(seconds: 20), onTimeout: () {});
    debugPrint = original;
    dir = Directory.systemTemp.createTempSync('sheet_wash_');
  });

  tearDownAll(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows still holds a picture that was being read: the temp folder's.
    }
  });

  Future<void> mount(WidgetTester tester, Track track) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: p),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
      ],
      child: MaterialApp(
        theme: GlassTheme.build(AccentColors.peach),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: GlassOptionsSheet(
              track: track,
              accentColor: const Color(0xFFE89838),
              dominantColor: const Color(0xFF5A3A20),
            ),
          ),
        ),
      ),
    ));
  }

  group('the wash', () {
    testWidgets('is baked once, with no live blur in the sheet', (tester) async {
      final art = (await tester.runAsync(() => _artFile(dir, 'live')))!;
      await mount(tester, _track('t1', art.path));
      await tester.pump();

      expect(
        find.descendant(
            of: find.byType(GlassOptionsSheet),
            matching: find.byType(ImageFiltered)),
        findsNothing,
        reason: 'the σ45 blur is baked, not run on the GPU every frame',
      );
      final wash =
          tester.widget<BlurredBackdrop>(find.byType(BlurredBackdrop));
      expect(wash.sigma, 45);
      expect(wash.scale, 1.4);
      expect(wash.alignment, Alignment.topCenter);
    });

    testWidgets('is not there on the first frame, and then is one image',
        (tester) async {
      final art = (await tester.runAsync(() => _artFile(dir, 'first')))!;
      await mount(tester, _track('t2', art.path));
      await tester.pump();
      expect(find.byType(RawImage), findsNothing,
          reason: 'what the old image showed before it decoded: nothing');
      expect(
        find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == Colors.grey.shade900),
        findsNothing,
        reason: 'and no flash of a placeholder colour',
      );

      await _settle(tester, until: find.byType(RawImage));
      expect(find.byType(RawImage), findsOneWidget);
    });

    testWidgets('a second open of the same track has it on the first frame',
        (tester) async {
      final art = (await tester.runAsync(() => _artFile(dir, 'again')))!;
      final track = _track('t3', art.path);
      await mount(tester, track);
      await _settle(tester, until: find.byType(RawImage));
      await tester.pumpWidget(const SizedBox.shrink());

      await mount(tester, track);
      await tester.pump();
      expect(find.byType(RawImage), findsOneWidget,
          reason: 'the sheet opens with the wash already in it');
    });

    testWidgets('a picture that cannot load leaves the sheet as it was',
        (tester) async {
      await mount(tester, _track('t4', '${dir.path}/missing.png'));
      await _settle(tester);
      expect(find.byType(RawImage), findsNothing);
      expect(
        find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == Colors.grey.shade900),
        findsNothing,
        reason: 'the old image showed nothing when it failed',
      );
    });

    testWidgets('a track with no artwork has no wash', (tester) async {
      await mount(tester, _track('t5', ''));
      await tester.pump();
      expect(find.byType(BlurredBackdrop), findsNothing);
    });

    testWidgets('is the same picture the live blur drew', (tester) async {
      // The old wash: an 800 px decode, blurred live, scaled 1.4x from the top
      // centre, in a 260 px band. The new one: a 256 px decode, baked.
      const band = Size(360, 260);
      final big = (await tester.runAsync(() => _art(768)))!;
      final small = (await tester.runAsync(() => _art(256)))!;

      Widget framed(GlobalKey key, Widget child) => Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: band.width,
                  height: band.height,
                  child: ColoredBox(color: const Color(0xFF08080A), child: child),
                ),
              ),
            ),
          );

      final liveKey = GlobalKey();
      await tester.pumpWidget(framed(
        liveKey,
        ClipRect(
          child: Transform.scale(
            scale: 1.4,
            alignment: Alignment.topCenter,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 45, sigmaY: 45),
              child: SizedBox.expand(
                child: RawImage(image: big, fit: BoxFit.cover),
              ),
            ),
          ),
        ),
      ));
      final live = (await tester.runAsync(() => _pixels(liveKey.currentContext!
          .findRenderObject()! as RenderRepaintBoundary)))!;

      final baked = (await tester.runAsync(() => bakeBlurredBackdrop(
            source: small,
            size: band,
            sigma: 45,
            scale: 1.4,
            alignment: Alignment.topCenter,
          )))!;
      final bakedKey = GlobalKey();
      await tester.pumpWidget(framed(
        bakedKey,
        RawImage(
            image: baked, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
      ));
      final bakedPx = (await tester.runAsync(() => _pixels(bakedKey
          .currentContext!.findRenderObject()! as RenderRepaintBoundary)))!;

      final d = _diff(live, bakedPx);
      // ignore: avoid_print
      print('options sheet wash parity: mean=${d.mean.toStringAsFixed(3)} '
          'max=${d.max}');
      expect(d.mean, lessThan(1.0));
      expect(d.max, lessThanOrEqualTo(4));
    });
  });

  group('what the sheet follows', () {
    Future<void> open(WidgetTester tester, Track track) async {
      await mount(tester, track);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
    }

    testWidgets('does not rebuild for a change it does not show',
        (tester) async {
      final track = _track('t6', '');
      await open(tester, track);
      final before = tester.widget(find.byType(SongOptionsContent));

      p.ping();
      await tester.pump();
      p.ping();
      await tester.pump();

      expect(tester.widget(find.byType(SongOptionsContent)), same(before),
          reason: 'a notify that changes nothing it shows is not a rebuild');
    });

    testWidgets('still follows the like', (tester) async {
      final track = _track('t7', '');
      p.unlikeSong(track.id);
      await open(tester, track);
      expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);

      p.toggleLike(track);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byIcon(Icons.star_rounded), findsOneWidget,
          reason: 'liked from anywhere, the open sheet shows it');
      expect(find.byIcon(Icons.star_outline_rounded), findsNothing);

      p.toggleLike(track);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byIcon(Icons.star_outline_rounded), findsOneWidget);
    });
  });
}
