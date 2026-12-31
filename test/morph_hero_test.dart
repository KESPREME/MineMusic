import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show shortHash;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/widgets/player/morph_hero.dart';
import 'package:music_streaming_app/widgets/player_dock.dart';

/// The hero artwork of the lyrics morph, laid out once and flown by a transform
/// (MorphFixedLayout), against the way it used to be drawn: a box whose size is
/// lerped every frame, with the picture laid out in it.
///
/// The old widget is copied in here as the reference, so the comparison is
/// pixels against pixels and not an assertion about how either is built.

const _ts = [0.0, 0.25, 0.5, 0.75, 1.0];

// The resting hero on real phones, measured from the real screen
// (360x800, 412x915, 393x852). Not square: the window is narrower than tall.
const _starts = [Size(360, 406), Size(412, 521), Size(393, 458)];

const _endSide = 46.0;
const _startRadius = 20.0;
const _endRadius = 8.0;
const _endLeft = 20.0;
const _endTop = 80.0;

const _opaque = LinearGradient(colors: [Colors.white, Colors.white]);
const _bottomFade = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [Colors.white, Colors.white, Colors.transparent],
  stops: [0.0, 0.58, 1.0],
);

Shader _opaqueMask(Rect b) => _opaque.createShader(b);
Shader _bottomMask(Rect b) => _bottomFade.createShader(b);

Rect _windowAt(Size start, double t) => Rect.fromLTWH(
      ui.lerpDouble(0, _endLeft, t)!,
      ui.lerpDouble(0, _endTop, t)!,
      ui.lerpDouble(start.width, _endSide, t)!,
      ui.lerpDouble(start.height, _endSide, t)!,
    );

double _radiusAt(double t) => ui.lerpDouble(_startRadius, _endRadius, t)!;

/// A square picture with structure at every scale, so a crop that is off by a
/// pixel or two shows.
Future<ui.Image> _art() async {
  const n = 480;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 480, 480),
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047)],
      ).createShader(const Rect.fromLTWH(0, 0, 480, 480)),
  );
  final line = Paint()
    ..color = Colors.white
    ..strokeWidth = 3
    ..style = PaintingStyle.stroke;
  for (var i = 0; i <= n; i += 40) {
    canvas.drawLine(Offset(i.toDouble(), 0), Offset(i.toDouble(), n.toDouble()), line);
    canvas.drawLine(Offset(0, i.toDouble()), Offset(n.toDouble(), i.toDouble()), line);
  }
  canvas.drawCircle(const Offset(240, 240), 150, line..strokeWidth = 8);
  canvas.drawCircle(const Offset(240, 240), 40, Paint()..color = Colors.black);
  return recorder.endRecording().toImage(n, n);
}

/// Counts how many times its box is laid out.
class _Probe extends SingleChildRenderObjectWidget {
  const _Probe(this.counter);
  final List<int> counter;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderProbe(counter);
}

class _RenderProbe extends RenderProxyBox {
  _RenderProbe(this.counter);
  final List<int> counter;

  @override
  void performLayout() {
    counter[0]++;
    super.performLayout();
  }
}

Widget _content(ui.Image art, List<int> layouts) => Stack(
      fit: StackFit.expand,
      children: [
        SizedBox.expand(child: RawImage(image: art, fit: BoxFit.cover)),
        _Probe(layouts),
      ],
    );

/// What the player drew before: the window is the layout, the picture is laid out
/// in it and the boundary repaints with it.
Widget _legacy(Size start, double t, Widget content) => Positioned.fromRect(
      rect: _windowAt(start, t),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_radiusAt(t)),
        child: RepaintBoundary(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (b) => (t >= 0.05 ? _opaque : _bottomFade).createShader(b),
            child: content,
          ),
        ),
      ),
    );

Widget _fixed(Size start, double t, Widget content) => Positioned.fromRect(
      rect: _windowAt(start, t),
      child: MorphFixedLayout(
        t: t,
        startSize: start,
        endSide: _endSide,
        cornerRadius: _radiusAt(t),
        child: RepaintBoundary(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: t >= 0.05 ? _opaqueMask : _bottomMask,
            child: content,
          ),
        ),
      ),
    );

Widget _page(GlobalKey key, Widget hero) => Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: ColoredBox(
          color: const Color(0xFF202020),
          child: Stack(clipBehavior: Clip.none, children: [hero]),
        ),
      ),
    );

Future<Uint8List> _pixels(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage();
  final data = await image.toByteData();
  return data!.buffer.asUint8List();
}

int _distinctColors(Uint8List px) {
  final seen = <int>{};
  for (var i = 0; i + 3 < px.length; i += 4) {
    seen.add(px[i] << 16 | px[i + 1] << 8 | px[i + 2]);
  }
  return seen.length;
}

class _Diff {
  _Diff(this.mean, this.max);
  final double mean;
  final int max;
}

_Diff _diff(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var sum = 0;
  var worst = 0;
  for (var i = 0; i < a.length; i++) {
    final int d = (a[i] - b[i]).abs();
    sum += d;
    worst = math.max(worst, d);
  }
  return _Diff(sum / a.length, worst);
}

class _Provider extends MusicProvider {
  @override
  Track? get currentTrack => Track(
        id: 'track1234567',
        trackName: 'Borderline',
        artistName: 'Tame Impala',
        albumName: 'Currents',
        previewUrl: '',
      );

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

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('the window moves, the picture is flown by a transform', () {
    for (final start in _starts) {
      testWidgets('pixels at $start match the box that is laid out every frame',
          (tester) async {
        tester.view.physicalSize = const Size(480, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final art = (await tester.runAsync(_art))!;

        final report = StringBuffer('hero $start:');
        for (final t in _ts) {
          final legacyKey = GlobalKey();
          await tester.pumpWidget(
              _page(legacyKey, _legacy(start, t, _content(art, [0]))));
          final legacy = await tester.runAsync(() => _pixels(tester, legacyKey));

          final fixedKey = GlobalKey();
          await tester.pumpWidget(
              _page(fixedKey, _fixed(start, t, _content(art, [0]))));
          final fixed = await tester.runAsync(() => _pixels(tester, fixedKey));

          expect(_distinctColors(legacy!), greaterThan(200),
              reason: 'the reference frame has a picture in it (t=$t)');
          final d = _diff(legacy, fixed!);
          report.write('\n  t=$t mean=${d.mean.toStringAsFixed(4)}/255 '
              'max=${d.max}/255');
          if (t == 0.0 || t == 1.0) {
            expect(d.max, lessThanOrEqualTo(1),
                reason: 'the resting frames must be the same pixels (t=$t)');
          } else {
            expect(d.mean, lessThanOrEqualTo(2.0),
                reason: 'mid-flight mean per-channel difference (t=$t)');
          }
        }
        // ignore: avoid_print
        print(report);
      });
    }

    testWidgets('the picture is laid out 0 times while the window moves, '
        'and every frame by the box that is resized', (tester) async {
      tester.view.physicalSize = const Size(480, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final art = (await tester.runAsync(_art))!;
      const start = Size(360, 406);

      final fixedLayouts = [0];
      final legacyLayouts = [0];
      final fixedT = ValueNotifier<double>(0);
      final legacyT = ValueNotifier<double>(0);

      final fixedContent = _content(art, fixedLayouts);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(children: [
          ValueListenableBuilder<double>(
            valueListenable: fixedT,
            builder: (_, t, __) => _fixed(start, t, fixedContent),
          ),
        ]),
      ));
      final legacyContent = _content(art, legacyLayouts);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(children: [
          ValueListenableBuilder<double>(
            valueListenable: legacyT,
            builder: (_, t, __) => _legacy(start, t, legacyContent),
          ),
        ]),
      ));
      final fixedBase = fixedLayouts[0];
      final legacyBase = legacyLayouts[0];
      expect(fixedBase, 1);

      for (var i = 1; i < 20; i++) {
        legacyT.value = i / 20;
        await tester.pump();
      }
      // ignore: avoid_print
      print('probe layouts over 19 frames: old box ${legacyLayouts[0] - legacyBase}');
      expect(legacyLayouts[0] - legacyBase, greaterThanOrEqualTo(19),
          reason: 'the probe sees the old layout: once per frame');

      // Back on the new one.
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(children: [
          ValueListenableBuilder<double>(
            valueListenable: fixedT,
            builder: (_, t, __) => _fixed(start, t, fixedContent),
          ),
        ]),
      ));
      final before = fixedLayouts[0];
      for (var i = 1; i < 20; i++) {
        fixedT.value = i / 20;
        await tester.pump();
      }
      // ignore: avoid_print
      print('probe layouts over 19 frames: transform ${fixedLayouts[0] - before}');
      expect(fixedLayouts[0] - before, 0,
          reason: 'the picture is laid out once, at its resting size');
    });
  });

  group('MorphFixedLayout geometry', () {
    test('is the window\'s longer side over the square\'s, 1 at rest', () {
      const start = Size(360, 406);
      expect(MorphFixedLayout.sideOf(start), 406);
      expect(MorphFixedLayout.scaleAt(start, 46, 0), 1.0);
      expect(MorphFixedLayout.scaleAt(start, 46, 1), closeTo(46 / 406, 1e-9));
    });

    test('only a window taller than wide can be reproduced', () {
      expect(MorphFixedLayout.canReproduce(const Size(360, 406)), isTrue);
      expect(MorphFixedLayout.canReproduce(const Size(400, 400)), isTrue);
      expect(MorphFixedLayout.canReproduce(const Size(800, 300)), isFalse);
      expect(MorphFixedLayout.canReproduce(Size.zero), isFalse);
    });
  });

  group('on the real screen', () {
    Widget screen(_Provider provider, {VoidCallback? onMinimize}) =>
        ChangeNotifierProvider<MusicProvider>.value(
          value: provider,
          child: MaterialApp(
            home: NowPlayingScreen(
              track: provider.currentTrack!,
              onMinimize: onMinimize,
            ),
          ),
        );

    for (final size in const [Size(360, 800), Size(412, 915), Size(393, 852)]) {
      testWidgets('the dock reads the right rect at rest and landed ($size)',
          (tester) async {
        tester.view.physicalSize = size * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        addTearDown(PlayerDock.instance.debugReset);

        final provider = _Provider();
        await tester.pumpWidget(screen(provider, onMinimize: () {}));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(MorphFixedLayout), findsOneWidget,
            reason: 'a still picture on a tall hero is flown by the transform');

        final hero = find.byKey(const ValueKey('now_playing_album_art'));
        final resting = tester.getRect(hero);
        expect(resting.left, 0);
        expect(resting.top, 0);
        expect(resting.width, size.width);
        expect(PlayerDock.instance.artRect(), resting,
            reason: 'the dock flies from the hero');

        await tester.tap(hero);
        await tester.pump();
        // Mid-flight, the window is the lerped box and nothing else.
        await tester.pump(const Duration(milliseconds: 150));
        final mid = tester.getRect(hero);
        expect(mid.width, lessThan(resting.width));
        expect(mid.width, greaterThan(46.0));
        expect(PlayerDock.instance.artRect(), isNull,
            reason: 'not a resting place mid-flight');

        await tester.pump(const Duration(milliseconds: 600));
        final landed = tester.getRect(hero);
        expect(landed.size, const Size(46, 46));
        expect(landed.left, 20);
        expect(PlayerDock.instance.artRect(), landed,
            reason: 'the dock flies from the landed header');
      });
    }

    testWidgets('the hero\'s picture is not laid out while the real screen morphs',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final provider = _Provider();
      await tester.pumpWidget(screen(provider));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final content = tester.renderObject(find
          .descendant(
              of: find.byType(MorphFixedLayout), matching: find.byType(Stack))
          .first);
      final window = tester.renderObject(find.byType(MorphFixedLayout));
      final id = shortHash(content);
      final windowId = shortHash(window);

      final log = <String>[];
      final oldPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) log.add(message);
      };
      try {
        debugPrintLayouts = true;
        await tester.tap(find.byKey(const ValueKey('now_playing_album_art')));
        // The frame the tap's setState builds still has t = 0; the flight is
        // what follows it.
        await tester.pump();
        log.clear();
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 30));
        }
      } finally {
        debugPrintLayouts = false;
        debugPrint = oldPrint;
      }

      int laidOut(String hash) => log
          .where((l) => l.startsWith('Laying out') && l.contains('#$hash'))
          .length;
      // The box it is seen through is resized on every frame of the flight...
      expect(laidOut(windowId), greaterThan(5), reason: 'the window moves');
      // ...and the picture inside it is not.
      expect(laidOut(id), 0, reason: 'the picture is laid out once, at rest');
    });

    testWidgets('a canvas video keeps the layout that crops it in its box',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final provider = _CanvasProvider();
      await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
        value: provider,
        child: MaterialApp(
          home: NowPlayingScreen(track: provider.currentTrack!),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(MorphFixedLayout), findsNothing);
    });
  });
}

class _CanvasProvider extends _Provider {
  @override
  bool get animatedCanvasEnabled => true;
}
