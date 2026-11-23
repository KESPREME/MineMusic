import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/ambient_backdrop.dart';
import 'package:music_streaming_app/widgets/blurred_backdrop.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// THE AMBIENT WASH WITHOUT AN OPACITY LAYER.
///
/// The ambient backdrop drew its blurred art at 85%, with an `Opacity` around
/// [BlurredBackdrop]. While two artworks cross-fade (900 ms, on every track
/// change) that Opacity is a full-screen offscreen layer re-rendered every frame
/// - behind every screen and under the glass that samples it. [BlurredBackdrop]
/// now takes the 85% as its own `opacity` and paints each picture at an alpha
/// that makes the stack composite exactly as the group did.
///
/// The arithmetic is pinned first, on numbers; then the widget is compared with
/// the old tree, pixel for pixel, at five points of a cross-fade.

const Size _box = Size(200, 400);
const Duration _fade = Duration(milliseconds: 1000);

// ── The arithmetic ──────────────────────────────────────────────────────────

/// What `Opacity(m)` over a Stack of opaque pictures composites to, for one
/// colour channel: the pictures are drawn into a group (src-over), and the group
/// is then drawn over [bg] at [m].
double _asGroup(double m, List<double> fades, List<double> colours, double bg) {
  var colour = 0.0, cover = 0.0; // the group, premultiplied
  for (var i = 0; i < fades.length; i++) {
    colour = fades[i] * colours[i] + (1 - fades[i]) * colour;
    cover = fades[i] + (1 - fades[i]) * cover;
  }
  return m * colour + (1 - m * cover) * bg;
}

/// The same, picture by picture straight onto [bg], each at its own alpha.
double _picByPic(List<double> alphas, List<double> colours, double bg) {
  var out = bg;
  for (var i = 0; i < alphas.length; i++) {
    out = alphas[i] * colours[i] + (1 - alphas[i]) * out;
  }
  return out;
}

// ── The pixels ──────────────────────────────────────────────────────────────

Future<Uint8List> _png(void Function(Canvas c) draw) async {
  final recorder = ui.PictureRecorder();
  final c = Canvas(recorder);
  draw(c);
  final image = await recorder.endRecording().toImage(64, 64);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// Two dark, structured pictures: far from the white behind them and from each
/// other, so a wrong alpha shows as many levels, not one.
Future<(Uint8List, Uint8List)> _pictures() async {
  final a = await _png((c) {
    c.drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = const Color(0xFF301018));
    c.drawRect(const Rect.fromLTWH(32, 0, 32, 64), Paint()..color = const Color(0xFF102060));
    c.drawCircle(const Offset(20, 44), 14, Paint()..color = const Color(0xFF60A030));
  });
  final b = await _png((c) {
    c.drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = const Color(0xFF184020));
    c.drawRect(const Rect.fromLTWH(0, 32, 64, 32), Paint()..color = const Color(0xFF703010));
    c.drawCircle(const Offset(44, 18), 12, Paint()..color = const Color(0xFF302070));
  });
  return (a, b);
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

/// Real async work (decode, bake) finishing under the fake clock.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const double _sigma = 48;
const double _scale = 1.2;

/// The least alpha of any pixel of [image] (0-255).
Future<int> _minAlpha(ui.Image image) async {
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  var least = 255;
  for (var i = 3; i < data.lengthInBytes; i += 4) {
    final a = data.getUint8(i);
    if (a < least) least = a;
  }
  return least;
}

/// The tree before this change, from the baked picture on: an AnimatedSwitcher
/// of full-opacity-by-default RawImages, optionally inside `Opacity`.
Widget _before(ui.Image baked, int id, {double? opacity}) {
  Widget w = AnimatedSwitcher(
    duration: _fade,
    switchInCurve: Curves.easeOut,
    switchOutCurve: Curves.easeIn,
    layoutBuilder: (current, previous) => Stack(
      fit: StackFit.expand,
      children: <Widget>[...previous, if (current != null) current],
    ),
    child: RawImage(
      key: ValueKey<int>(id),
      image: baked,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
    ),
  );
  if (opacity != null) w = Opacity(opacity: opacity, child: w);
  return w;
}

/// The obvious fold: each picture at its own fade times [m], no group. Not the
/// same composite - kept to show the test can tell.
Widget _naive(ui.Image baked, int id, double m) => AnimatedSwitcher(
      duration: _fade,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        key: ValueKey<Key?>(child.key),
        opacity: animation.drive(Tween<double>(begin: 0, end: m)),
        child: child,
      ),
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.expand,
        children: <Widget>[...previous, if (current != null) current],
      ),
      child: RawImage(
        key: ValueKey<int>(id),
        image: baked,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
      ),
    );

Widget _framed(GlobalKey key, Widget child) => RepaintBoundary(
      key: key,
      child: SizedBox(
        width: _box.width,
        height: _box.height,
        child: ColoredBox(color: Colors.white, child: child),
      ),
    );

class _Playing extends MusicProvider {
  _Playing(this.track);
  final Track track;
  @override
  Track? get currentTrack => track;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('crossFadeAlphas', () {
    test('at full opacity every picture keeps its own fade, exactly', () {
      expect(crossFadeAlphas(1.0, const [0.2, 0.7]), [0.2, 0.7]);
      expect(crossFadeAlphas(1.0, const [0.9, 0.3, 0.5]), [0.9, 0.3, 0.5]);
      expect(crossFadeAlphas(1.0, const []), isEmpty);
    });

    test('one picture is simply scaled', () {
      expect(crossFadeAlphas(0.85, const [1.0]), [0.85]);
      expect(crossFadeAlphas(0.85, const [0.5]), [0.425]);
    });

    test('a picture that is fully covered is not drawn', () {
      expect(crossFadeAlphas(1.0, const [0.6, 1.0]), [0.0, 1.0]);
    });

    test('stacking the pictures at these alphas is the group at that opacity',
        () {
      final random = math.Random(120);
      for (var run = 0; run < 3000; run++) {
        final count = 1 + random.nextInt(4);
        final m = 0.2 + random.nextDouble() * 0.8;
        final fades = [for (var i = 0; i < count; i++) random.nextDouble()];
        final colours = [for (var i = 0; i < count; i++) random.nextDouble()];
        final bg = random.nextDouble();

        final alphas = crossFadeAlphas(m, fades);
        expect(alphas, hasLength(count));
        for (final a in alphas) {
          expect(a, inInclusiveRange(0.0, 1.0));
        }
        expect(
          _picByPic(alphas, colours, bg),
          closeTo(_asGroup(m, fades, colours, bg), 1e-12),
          reason: 'm=$m fades=$fades',
        );
      }
    });

    test('the obvious per-picture alpha is NOT the group (what this fixes)', () {
      // Two pictures mid-fade over a light background: the group composites
      // differently from each picture simply drawn at m times its fade.
      const m = 0.85;
      const fades = [0.31, 0.8];
      const colours = [0.1, 0.2];
      const bg = 1.0;
      final naive = _picByPic([for (final f in fades) f * m], colours, bg);
      final group = _asGroup(m, fades, colours, bg);
      expect((naive - group).abs() * 255, greaterThan(5),
          reason: 'more than 5 of 255 levels apart');
    });
  });

  group('cross-fade, pixel for pixel', () {
    late Uint8List pngA;
    late Uint8List pngB;

    Future<({double mean, int max})> run(
      WidgetTester tester, {
      required double opacity,
      required bool oldHasOpacityWrap,
      double sigma = _sigma,
      bool naive = false,
    }) async {
      final pair = (await tester.runAsync(_pictures))!;
      pngA = pair.$1;
      pngB = pair.$2;
      final imgA = MemoryImage(pngA);
      final imgB = MemoryImage(pngB);

      Widget made(ImageProvider image) => Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: _box.width,
                height: _box.height,
                child: BlurredBackdrop(
                  image: image,
                  sigma: sigma,
                  scale: _scale,
                  fade: _fade,
                  opacity: opacity,
                ),
              ),
            ),
          );

      // Warm the shared cache with both washes, so the switch below happens in
      // one frame, on the fake clock, instead of whenever a bake lands.
      for (final image in [imgA, imgB]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(made(image));
        await _settle(tester);
      }
      await tester.pumpWidget(const SizedBox.shrink());

      // The old tree needs the same two pictures, baked the same way.
      Future<ui.Image> baked(Uint8List png) async {
        final codec = await ui.instantiateImageCodec(png);
        final source = (await codec.getNextFrame()).image;
        return bakeBlurredBackdrop(
          source: source,
          size: _box,
          sigma: sigma,
          scale: _scale,
        );
      }

      final bakedA = (await tester.runAsync(() => baked(pngA)))!;
      final bakedB = (await tester.runAsync(() => baked(pngB)))!;
      final alpha = (await tester.runAsync(() => _minAlpha(bakedA)))!;

      final beforeKey = GlobalKey();
      final afterKey = GlobalKey();
      Widget both(
        ui.Image beforeImage,
        int id,
        ImageProvider afterImage,
      ) =>
          Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              children: [
                _framed(
                  beforeKey,
                  naive
                      ? _naive(beforeImage, id, opacity)
                      : _before(beforeImage, id,
                          opacity: oldHasOpacityWrap ? opacity : null),
                ),
                _framed(
                  afterKey,
                  BlurredBackdrop(
                    image: afterImage,
                    sigma: sigma,
                    scale: _scale,
                    fade: _fade,
                    opacity: opacity,
                  ),
                ),
              ],
            ),
          );

      Future<({double mean, int max})> compare() async {
        final before = (await tester.runAsync(() => _pixels(beforeKey
            .currentContext!.findRenderObject()! as RenderRepaintBoundary)))!;
        final after = (await tester.runAsync(() => _pixels(afterKey
            .currentContext!.findRenderObject()! as RenderRepaintBoundary)))!;
        return _diff(before, after);
      }

      // Both showing A, at rest.
      await tester.pumpWidget(both(bakedA, 1, imgA));
      await tester.pump();
      var worst = await compare();
      final points = <String, ({double mean, int max})>{'rest A': worst};

      // Both switch to B in the same frame: 0%, then 25, 50, 75, 100 of the fade.
      await tester.pumpWidget(both(bakedB, 2, imgB));
      points['0%'] = await compare();
      for (final pct in [25, 50, 75, 100]) {
        await tester.pump(_fade * 0.25);
        points['$pct%'] = await compare();
      }
      await tester.pump(); // the outgoing picture is removed
      points['rest B'] = await compare();

      for (final p in points.values) {
        if (p.max > worst.max) worst = p;
      }
      // ignore: avoid_print
      print('cross-fade ${naive ? "naive" : "folded"} m=$opacity sigma=$sigma (least alpha of a wash: $alpha): ${{
        for (final e in points.entries)
          e.key: '${e.value.mean.toStringAsFixed(2)}/${e.value.max}'
      }}');
      return worst;
    }

    // The arithmetic assumes opaque pictures, as a wash is wherever its blur does
    // not reach the edge of the layer it was blurred in. A small blur keeps every
    // pixel opaque, so these tests isolate the stacking from that edge.
    const opaqueSigma = 2.0;

    testWidgets('85%: folded into the picture paint = Opacity over the stack',
        (tester) async {
      final worst = await run(tester,
          opacity: 0.85, oldHasOpacityWrap: true, sigma: opaqueSigma);
      expect(worst.max, lessThanOrEqualTo(2),
          reason: 'the folded paint composites as the group did');
      expect(worst.mean, lessThan(0.5));
    });

    testWidgets('100% (Now Playing, queue): the cross-fade is unchanged',
        (tester) async {
      final worst = await run(tester,
          opacity: 1.0, oldHasOpacityWrap: false, sigma: opaqueSigma);
      expect(worst.max, lessThanOrEqualTo(1));
    });

    testWidgets('the plain per-picture alpha would NOT match (test can tell)',
        (tester) async {
      final worst = await run(tester,
          opacity: 0.85,
          oldHasOpacityWrap: true,
          sigma: opaqueSigma,
          naive: true);
      expect(worst.max, greaterThan(3),
          reason: 'if this passes within 3, the pictures cannot tell the two '
              'composites apart and the parity test above proves nothing');
    });

    testWidgets('the ambient blur itself (sigma 48): at 100% unchanged',
        (tester) async {
      final worst =
          await run(tester, opacity: 1.0, oldHasOpacityWrap: false);
      expect(worst.max, lessThanOrEqualTo(1));
    });

    testWidgets(
        'the ambient blur itself (sigma 48): the 85% fold, with its soft edge',
        (tester) async {
      // The bake of a sigma-48 wash is translucent toward its edge in this
      // renderer (alpha 128 in the corner), and for a translucent picture the
      // group and the picture-by-picture stack differ by the picture's own
      // alpha. The measured residual, pinned so it cannot grow: a few levels at
      // the screen edge in the middle of a fade, which the ambient layer's
      // 55-88% black scrim then cuts to a third or less.
      final worst = await run(tester, opacity: 0.85, oldHasOpacityWrap: true);
      expect(worst.max, lessThanOrEqualTo(7));
      expect(worst.mean, lessThan(2.5));
    });
  });

  group('the ambient backdrop', () {
    late _Playing playing;
    late Directory dir;
    late File art;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      dir = Directory.systemTemp.createTempSync('ambient_opacity_');
      art = File('${dir.path}/a.png')
        ..writeAsBytesSync((await _pictures()).$1);
      // Built once, outside the test zone: a MusicProvider starts retry timers.
      playing = _Playing(Track(
        id: 'ambient1234',
        trackName: 'Wavin Flag',
        artistName: "K'naan",
        albumName: 'Troubadour',
        albumArtUrl: art.path,
        previewUrl: '',
        source: 'youtube',
      ));
    });

    tearDownAll(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    Future<void> mount(WidgetTester tester) => tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: ChangeNotifierProvider<MusicProvider>.value(
                value: playing,
                child: Theme(
                  data: GlassTheme.build(AccentColors.peach),
                  child: const SizedBox(
                    width: 200,
                    height: 400,
                    child: AmbientBackdrop(),
                  ),
                ),
              ),
            ),
          ),
        );

    testWidgets('has no Opacity layer, before or after the wash lands',
        (tester) async {
      await mount(tester);
      await tester.pump();
      final noOpacity = find.descendant(
          of: find.byType(AmbientBackdrop), matching: find.byType(Opacity));
      expect(noOpacity, findsNothing, reason: 'a wash still baking');

      await _settle(tester);
      expect(find.byType(RawImage), findsOneWidget);
      expect(noOpacity, findsNothing, reason: 'the wash on screen');
    });

    testWidgets('draws its wash at 85% through the picture paint',
        (tester) async {
      await mount(tester);
      await _settle(tester);
      expect(tester.widget<BlurredBackdrop>(find.byType(BlurredBackdrop)).opacity,
          0.85);
      final raw = tester.widget<RawImage>(find.byType(RawImage));
      expect(raw.opacity!.value, closeTo(0.85, 1e-9));
    });
  });

  group('backdropArtProvider', () {
    test('looks a local file up once, not on every build', () {
      final dir = Directory.systemTemp.createTempSync('art_memo_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/cover.png')..writeAsBytesSync([1, 2, 3]);

      ImageProvider inner(ImageProvider? p) => (p! as ResizeImage).imageProvider;

      expect(inner(backdropArtProvider(file.path)), isA<FileImage>());
      file.deleteSync();
      expect(inner(backdropArtProvider(file.path)), isA<FileImage>(),
          reason: 'a build is no place for a second blocking stat');
    });

    test('a link is never looked up as a file', () {
      final p = backdropArtProvider('https://example.com/a.jpg')!;
      expect((p as ResizeImage).imageProvider, isNot(isA<FileImage>()));
    });
  });
}
