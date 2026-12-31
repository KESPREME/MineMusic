import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/widgets/player/morph_hero.dart';

/// The lyrics-morph hero is flown by a transform (MorphFixedLayout) only when the
/// ARTWORK is square or wider than tall. A portrait cover crops differently in
/// the square the transform lays it out in, and at rest that is a visible zoom
/// (about 11% on a 360x406 hero), so it keeps the layout that crops it in the
/// window itself.

Future<Uint8List> _png(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final rect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  canvas.drawRect(
    rect,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047)],
      ).createShader(rect),
  );
  final line = Paint()
    ..color = Colors.white
    ..strokeWidth = 3
    ..style = PaintingStyle.stroke;
  for (var x = 0; x <= w; x += 50) {
    canvas.drawLine(Offset(x.toDouble(), 0), Offset(x.toDouble(), h.toDouble()), line);
  }
  for (var y = 0; y <= h; y += 50) {
    canvas.drawLine(Offset(0, y.toDouble()), Offset(w.toDouble(), y.toDouble()), line);
  }
  canvas.drawCircle(rect.center, math.min(w, h) * 0.3, line..strokeWidth = 8);
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

class _Provider extends MusicProvider {
  _Provider(this._track);

  Track _track;

  void setTrack(Track t) {
    _track = t;
    notifyListeners();
  }

  @override
  Track? get currentTrack => _track;

  @override
  bool get isPlaying => true;

  @override
  Duration get duration => const Duration(minutes: 4);

  @override
  Duration get position => const Duration(seconds: 10);

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  bool get isLoadingLyrics => false;

  @override
  List<LyricsEntry>? get currentLyrics => null;

  @override
  bool get isMiniPlayerVisible => false;
}

Track _trackWith(String id, String art) => Track(
      id: id,
      trackName: 'Borderline',
      artistName: 'Tame Impala',
      albumName: 'Currents',
      previewUrl: '',
      albumArtUrl: art,
    );

Widget _screen(_Provider p, {GlobalKey? boundary}) {
  final app = ChangeNotifierProvider<MusicProvider>.value(
    value: p,
    child: MaterialApp(home: NowPlayingScreen(track: p.currentTrack!)),
  );
  return boundary == null ? app : RepaintBoundary(key: boundary, child: app);
}

/// Lets the real file IO and decode of the pictures finish. A decoded picture is
/// handed to its listeners on a frame, so this pumps between the waits.
Future<void> _settle(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('MorphFixedLayout.canReproduceArt', () {
    test('square and wider pictures can be flown, taller ones cannot', () {
      expect(MorphFixedLayout.canReproduceArt(1.0), isTrue);
      expect(MorphFixedLayout.canReproduceArt(16 / 9), isTrue);
      expect(MorphFixedLayout.canReproduceArt(0.98), isTrue);
      expect(MorphFixedLayout.canReproduceArt(0.9), isFalse);
      expect(MorphFixedLayout.canReproduceArt(600 / 900), isFalse);
    });

    test('an unknown size is not reproducible (the safe path)', () {
      expect(MorphFixedLayout.canReproduceArt(null), isFalse);
    });
  });

  group('ArtAspectProbe', () {
    testWidgets('reads the decoded size, and says so once it lands',
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('art_aspect');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/portrait.png');
      await tester.runAsync(() async => file.writeAsBytes(await _png(600, 900)));

      var changes = 0;
      final probe = ArtAspectProbe(() => changes++);
      addTearDown(probe.dispose);

      probe.watch('portrait', () => FileImage(file));
      expect(probe.aspect, isNull, reason: 'not decoded yet: unknown');

      await _settle(tester);
      expect(probe.aspect, closeTo(600 / 900, 1e-9));
      expect(changes, 1);
    });

    testWidgets('a picture that is already decoded is known at once, silently',
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('art_aspect');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/wide.png');
      await tester.runAsync(() async => file.writeAsBytes(await _png(640, 360)));

      var changes = 0;
      final first = ArtAspectProbe(() {});
      addTearDown(first.dispose);
      first.watch('wide', () => FileImage(file));
      await _settle(tester);
      expect(first.aspect, closeTo(16 / 9, 1e-9));

      final probe = ArtAspectProbe(() => changes++);
      addTearDown(probe.dispose);
      probe.watch('wide', () => FileImage(file));
      expect(probe.aspect, closeTo(16 / 9, 1e-9),
          reason: 'cached: answered inside watch(), so a build can use it');
      expect(changes, 0, reason: 'nothing to rebuild for');
    });

    testWidgets('no provider means no picture to crop: square', (tester) async {
      final probe = ArtAspectProbe(() {});
      addTearDown(probe.dispose);
      probe.watch('none', () => null);
      expect(probe.aspect, 1.0);
    });

    testWidgets('a picture that fails to load stays unknown', (tester) async {
      var changes = 0;
      final probe = ArtAspectProbe(() => changes++);
      addTearDown(probe.dispose);
      probe.watch('missing', () => FileImage(File('${Directory.systemTemp.path}/nope.png')));
      await _settle(tester);
      expect(probe.aspect, isNull);
      expect(changes, 0);
    });

    testWidgets('a new key forgets the old answer', (tester) async {
      final dir = Directory.systemTemp.createTempSync('art_aspect');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/sq.png');
      await tester.runAsync(() async => file.writeAsBytes(await _png(300, 300)));

      final probe = ArtAspectProbe(() {});
      addTearDown(probe.dispose);
      probe.watch('a', () => FileImage(file));
      await _settle(tester);
      expect(probe.aspect, 1.0);
      probe.watch('b', () => FileImage(File('${dir.path}/other.png')));
      expect(probe.aspect, isNull);
    });
  });

  group('why the portrait picture keeps the old layout', () {
    testWidgets('flown by the transform it is zoomed at rest; square it is not',
        (tester) async {
      tester.view.physicalSize = const Size(480, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const start = Size(360, 406);

      Future<int> worstDiff(int w, int h) async {
        final image = (await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          final rect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
          final canvas = Canvas(recorder);
          canvas.drawRect(
              rect,
              Paint()
                ..shader = const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047)],
                ).createShader(rect));
          canvas.drawCircle(rect.center, math.min(w, h) * 0.3,
              Paint()..color = Colors.white);
          return recorder.endRecording().toImage(w, h);
        }))!;
        Widget art() => RawImage(image: image, fit: BoxFit.cover);
        Widget page(GlobalKey k, Widget hero) => Directionality(
              textDirection: TextDirection.ltr,
              child: RepaintBoundary(
                key: k,
                child: ColoredBox(
                  color: const Color(0xFF202020),
                  child: Stack(children: [hero]),
                ),
              ),
            );
        final legacyKey = GlobalKey();
        await tester.pumpWidget(page(
            legacyKey,
            Positioned.fromRect(
              rect: Offset.zero & start,
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(20), child: art()),
            )));
        final legacy = await tester.runAsync(() => _pixels(legacyKey));
        final fixedKey = GlobalKey();
        await tester.pumpWidget(page(
            fixedKey,
            Positioned.fromRect(
              rect: Offset.zero & start,
              child: MorphFixedLayout(
                t: 0,
                startSize: start,
                endSide: 46,
                cornerRadius: 20,
                child: art(),
              ),
            )));
        final fixed = await tester.runAsync(() => _pixels(fixedKey));
        var worst = 0;
        for (var i = 0; i < legacy!.length; i++) {
          worst = math.max(worst, (legacy[i] - fixed![i]).abs());
        }
        return worst;
      }

      expect(await worstDiff(600, 600), lessThanOrEqualTo(1));
      expect(await worstDiff(960, 540), lessThanOrEqualTo(1));
      expect(await worstDiff(600, 900), greaterThan(40),
          reason: 'a portrait cover is visibly zoomed by the transform');
    });
  });
  group('on the real screen', () {
    late Directory dir;
    late File portrait;
    late File square;
    late File wide;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('art_aspect_screen');
      // The provider's start-up reaches the platform on the real clock; its
      // status stream would throw, unhandled, so that one gets an answer (as in
      // hero_artwork_cache_test.dart).
      SharedPreferences.setMockInitialValues(<String, Object>{});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        (call) async => null,
      );
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
              null);
      PaintingBinding.instance.imageCache.clear();
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold a decoded file for a moment; the temp dir is disposable.
      }
    });

    /// Writes the pictures, then decodes them into the ImageCache the way the
    /// player warms its hero ahead of a track. Done BEFORE a MusicProvider exists:
    /// it starts real async work of its own, which a real-time wait would let loose
    /// on the test. The screen then finds every picture already decoded.
    Future<void> makeFiles(WidgetTester tester) async {
      portrait = File('${dir.path}/portrait.png');
      square = File('${dir.path}/square.png');
      wide = File('${dir.path}/wide.png');
      await tester.runAsync(() async {
        await portrait.writeAsBytes(await _png(600, 900));
        await square.writeAsBytes(await _png(600, 600));
        await wide.writeAsBytes(await _png(960, 540));
      });
      for (final f in [portrait, square, wide]) {
        final done = Completer<void>();
        final stream = ResizeImage.resizeIfNeeded(800, null, FileImage(f))
            .resolve(ImageConfiguration.empty);
        final l = ImageStreamListener((_, __) => done.complete(),
            onError: (e, _) => done.completeError(e));
        stream.addListener(l);
        while (!done.isCompleted) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
        }
        stream.removeListener(l);
      }
    }

    final live = <_Provider>[];

    /// A provider that [finish] disposes with the tree: its start-up keeps timers.
    Future<_Provider> provide(WidgetTester tester, String id, String art) async {
      // On the real clock: its start-up keeps a retry loop going, which as
      // fake-clock timers would be left pending when a test ends.
      final p = (await tester.runAsync(() async => _Provider(_trackWith(id, art))))!;
      live.add(p);
      return p;
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      for (final p in live) {
        p.dispose();
      }
      live.clear();
    }

    void screenTest(String name, Future<void> Function(WidgetTester) body) =>
        testWidgets(name, (tester) async {
          await body(tester);
          await finish(tester);
        });

    void phone(WidgetTester tester, Size size) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    for (final size in const [Size(360, 800), Size(412, 915)]) {
      screenTest(
          'a portrait picture at rest is the old layout, pixel for pixel ($size)',
          (tester) async {
        phone(tester, size);
        await makeFiles(tester);
        final key = GlobalKey();
        final provider = await provide(tester, 'portrait01', portrait.path);
        await tester.pumpWidget(_screen(provider, boundary: key));
        await tester.pump();

        expect(find.byType(MorphFixedLayout), findsNothing,
            reason: 'a portrait cover is laid out in the window it is cropped to');

        final hero = tester.getRect(find.byKey(const ValueKey('now_playing_album_art')));
        final screenPx = await tester.runAsync(() => _pixels(key));

        // What the hero was before the transform: the picture laid out in the
        // window itself, through the same Image widget.
        final legacyKey = GlobalKey();
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(
            key: legacyKey,
            child: ColoredBox(
              color: const Color(0xFF08080A),
              child: Stack(children: [
                Positioned.fromRect(
                  rect: hero,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.file(portrait,
                        fit: BoxFit.cover, cacheWidth: 800, gaplessPlayback: true),
                  ),
                ),
              ]),
            ),
          ),
        ));
        await tester.pump();
        final legacyPx = await tester.runAsync(() => _pixels(legacyKey));

        // The opaque top of the hero, clear of its rounded corners and of the
        // soft fade at its foot.
        final region = Rect.fromLTRB(
            hero.left + 24, hero.top + 150, hero.right - 24, hero.top + hero.height * 0.55);
        final d = _diffIn(screenPx!, legacyPx!, size, region);
        expect(d, lessThanOrEqualTo(1),
            reason: 'the portrait cover must not be zoomed at rest (worst channel diff)');

      });
    }

    screenTest('a square picture takes the transform path', (tester) async {
      phone(tester, const Size(360, 800));
      await makeFiles(tester);
      await tester.pumpWidget(
          _screen(await provide(tester, 'square0001', square.path)));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);
    });

    screenTest('a landscape picture takes the transform path', (tester) async {
      phone(tester, const Size(360, 800));
      await makeFiles(tester);
      await tester.pumpWidget(
          _screen(await provide(tester, 'wide000001', wide.path)));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);
    });

    screenTest('a track with no artwork keeps the transform path',
        (tester) async {
      phone(tester, const Size(360, 800));
      await tester.pumpWidget(_screen(await provide(tester, 'noart00001', '')));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);
    });

    screenTest('changing artwork at rest picks the path for the new aspect',
        (tester) async {
      phone(tester, const Size(360, 800));
      await makeFiles(tester);
      final p = await provide(tester, 'square0001', square.path);
      await tester.pumpWidget(_screen(p));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);

      p.setTrack(_trackWith('portrait01', portrait.path));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsNothing);

      p.setTrack(_trackWith('wide000001', wide.path));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);
    });

    // The picture of the next track is not decoded yet (skip spam, a slow CDN):
    // the screen cannot know its shape for a moment. That moment must not drag
    // the hero off the path it is on and back (two remounts of the artwork, the
    // mix dissolve and the canvas).
    Future<File> coldPicture(WidgetTester tester, String name, int w, int h) async {
      final f = File('${dir.path}/$name.png');
      await tester.runAsync(() async => f.writeAsBytes(await _png(w, h)));
      return f;
    }

    screenTest('a square cover after a square cover, not decoded yet: the hero '
        'path never moves', (tester) async {
      phone(tester, const Size(360, 800));
      await makeFiles(tester);
      final next = await coldPicture(tester, 'next_square', 600, 600);
      final p = await provide(tester, 'square0001', square.path);
      await tester.pumpWidget(_screen(p));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);
      final before = tester.element(find.byType(MorphFixedLayout));

      p.setTrack(_trackWith('square0002', next.path));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget,
          reason: 'shape unknown: keep the path it is on');
      expect(tester.element(find.byType(MorphFixedLayout)), same(before),
          reason: 'the hero subtree must not be remounted');

      await _settle(tester);
      expect(find.byType(MorphFixedLayout), findsOneWidget);
      expect(tester.element(find.byType(MorphFixedLayout)), same(before),
          reason: 'known and still square: nothing to switch');
    });

    screenTest('a portrait cover after a square one switches once its shape is '
        'known, at rest', (tester) async {
      phone(tester, const Size(360, 800));
      await makeFiles(tester);
      final next = await coldPicture(tester, 'next_portrait', 600, 900);
      final p = await provide(tester, 'square0001', square.path);
      await tester.pumpWidget(_screen(p));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);

      p.setTrack(_trackWith('portrait02', next.path));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget,
          reason: 'shape unknown: still the path it was on');

      await _settle(tester);
      expect(find.byType(MorphFixedLayout), findsNothing,
          reason: 'the portrait is known now: back to the layout that crops it');
    });

    screenTest('the first cover ever, not decoded yet, starts on the safe layout '
        'path and moves to the transform once it is known', (tester) async {
      phone(tester, const Size(360, 800));
      final first = await coldPicture(tester, 'first_square', 600, 600);
      final p = await provide(tester, 'square0001', first.path);
      await tester.pumpWidget(_screen(p));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsNothing,
          reason: 'nothing decided yet: the layout that is right for any picture');

      await _settle(tester);
      expect(find.byType(MorphFixedLayout), findsOneWidget);
    });

    screenTest('the path does not switch during a flight', (tester) async {
      phone(tester, const Size(360, 800));
      await makeFiles(tester);
      final p = await provide(tester, 'square0001', square.path);
      await tester.pumpWidget(_screen(p));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);

      // Open the lyrics: the artwork flies for 420ms.
      await tester.tap(find.byKey(const ValueKey('now_playing_album_art')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(MorphFixedLayout), findsOneWidget);

      // The song changes to a portrait cover half way through.
      p.setTrack(_trackWith('portrait01', portrait.path));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(find.byType(MorphFixedLayout), findsOneWidget,
            reason: 'in flight the path stays put (frame $i)');
      }

      // Landed: the path follows the artwork.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsNothing);
    });

    screenTest('and the other way: an old-layout flight stays old until it lands',
        (tester) async {
      phone(tester, const Size(360, 800));
      await makeFiles(tester);
      final p = await provide(tester, 'portrait01', portrait.path);
      await tester.pumpWidget(_screen(p));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsNothing);

      await tester.tap(find.byKey(const ValueKey('now_playing_album_art')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      p.setTrack(_trackWith('square0001', square.path));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        expect(find.byType(MorphFixedLayout), findsNothing,
            reason: 'in flight the path stays put (frame $i)');
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(MorphFixedLayout), findsOneWidget);
    });
  });
}

Future<Uint8List> _pixels(GlobalKey key) async {
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage();
  final data = await image.toByteData();
  return data!.buffer.asUint8List();
}

/// The worst per-channel difference inside [region] of two same-sized captures
/// of a [size] screen at devicePixelRatio 1.
int _diffIn(Uint8List a, Uint8List b, Size size, Rect region) {
  expect(a.length, b.length);
  final w = size.width.toInt();
  var worst = 0;
  for (var y = region.top.floor(); y < region.bottom.ceil(); y++) {
    for (var x = region.left.floor(); x < region.right.ceil(); x++) {
      final i = (y * w + x) * 4;
      for (var c = 0; c < 4; c++) {
        worst = math.max(worst, (a[i + c] - b[i + c]).abs());
      }
    }
  }
  return worst;
}
