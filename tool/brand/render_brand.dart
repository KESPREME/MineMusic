// Draws the app's pictures from the same code as the app, so they can be made
// again, exactly, by anyone:
//
//   flutter test tool/brand/render_brand.dart
//
// * docs/images/banner.png and release/images/banner.png: the same file, the
//   README's picture and the one in the app's update screen.
// * ic_launcher_monochrome.png: the launcher icon's shape for themed icons.
//
// Everything in them is drawn here or in lib/presentation/welcome; the cover on
// the phones belongs to no real song. Fonts: Plus Jakarta Sans and Google Sans
// Flex, both OFL, both bundled.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/presentation/welcome/ribbon.dart';
import 'package:music_streaming_app/presentation/welcome/welcome_phones.dart';
import 'package:music_streaming_app/theme/app_font.dart';

const Size _size = Size(1600, 800);

const RibbonInk _dusk = RibbonInk(
  deep: Color(0xFF10284B),
  body: Color(0xFF6C97DE),
  lit: Color(0xFFE6F1FF),
  rim: Color(0xFFF4F9FF),
);

Future<void> _font(String family, String path) => (FontLoader(family)
      ..addFont(
          Future.value(ByteData.sublistView(File(path).readAsBytesSync()))))
    .load();

Future<List<int>> _png(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();

class _Ground extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(all, Paint()..color = const Color(0xFF05070D));
    void glow(Color c, Offset at, double r, double a) => canvas.drawRect(
        all,
        Paint()
          ..shader = RadialGradient(colors: [
            c.withValues(alpha: a),
            c.withValues(alpha: a * .4),
            c.withValues(alpha: 0),
          ], stops: const [
            0,
            .45,
            1
          ]).createShader(Rect.fromCircle(center: at, radius: r)));
    glow(const Color(0xFF1F4C93), const Offset(820, 120), 760, .75);
    glow(const Color(0xFF9A4B33), const Offset(1560, 720), 620, .62);
    glow(const Color(0xFF16356B), const Offset(60, 820), 520, .45);
  }

  @override
  bool shouldRepaint(_Ground old) => false;
}

/// The ribbon across the picture, behind both phones.
class _Sweep extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final pose = RibbonPose.blank()
      ..trace((t, side) {
        final x = -160 + t * 1960;
        // Low under the words, then up and over behind the phones.
        final up = ((x - 420) / 480).clamp(0.0, 1.0);
        return Offset(
          x + side * 104,
          718 -
              330 * up * up * (3 - 2 * up) +
              math.sin(x / 1960 * 2 * math.pi * 2.1 + 2.7) * (26 + 128 * up) +
              side * 24,
        );
      });
    RibbonBrush().paint(canvas, pose, _dusk, light: .32, rimWidth: 2.2);
  }

  @override
  bool shouldRepaint(_Sweep old) => false;
}

Widget _phone(Offset center, double height, double turn, Widget phone) =>
    Positioned(
      left: center.dx - height * kPhoneSize.width / kPhoneSize.height / 2,
      top: center.dy - height / 2,
      height: height,
      width: height * kPhoneSize.width / kPhoneSize.height,
      child: Transform.rotate(angle: turn, child: phone),
    );

void main() {
  testWidgets('banner', (tester) async {
    tester.view
      ..physicalSize = _size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _font('Google Sans Flex', 'assets/m3_fonts/GoogleSansFlex.ttf');
      final bin = File(Platform.resolvedExecutable).parent.parent.parent.parent;
      await _font('MaterialIcons',
          '${bin.path}/artifacts/material_fonts/MaterialIcons-Regular.otf');
    });
    final scheme = schemeFromSeed(const Color(0xFFE08A5B), Brightness.light,
        variant: DynamicSchemeVariant.tonalSpot);
    final shot = GlobalKey();
    Widget picture() => MaterialApp(
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(
            key: shot,
            child: Material(
                child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: _Ground()),
                CustomPaint(painter: _Sweep()),
                _phone(
                    const Offset(1358, 420),
                    600,
                    .07,
                    WelcomePhone(
                        scheme: scheme, materialYou: true, black: false)),
                _phone(
                    const Offset(1040, 400),
                    668,
                    -.05,
                    WelcomePhone(
                        scheme: scheme, materialYou: false, black: false)),
                const Positioned(
                    left: 84, top: 148, child: RibbonMark(width: 306)),
                Positioned(
                  left: 88,
                  top: 384,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Mine Music',
                          style: AppFont.style(
                              fontSize: 104,
                              height: 1.1,
                              letterSpacing: -2.4,
                              wordSpacing: 4,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFFF7F9FF))),
                      const SizedBox(height: 14),
                      Text('Your music, shaped by you.',
                          style: AppFont.style(
                              fontSize: 36,
                              letterSpacing: -.6,
                              fontWeight: FontWeight.w500,
                              color: const Color(0xFFC2CCE0))),
                    ],
                  ),
                ),
              ],
            )),
          ),
        );
    await tester.pumpWidget(picture());
    await tester.runAsync(() => GoogleFonts.pendingFonts());
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(picture());
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final box =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await _png(await box.toImage());
      for (final path in ['docs/images/banner.png', 'release/images/banner.png']) {
        File(path).writeAsBytesSync(bytes);
      }
    });
  });

  testWidgets('themed icon', (tester) async {
    await tester.runAsync(() async {
      const sides = {'m': 108, 'h': 162, 'xh': 216, 'xxh': 324, 'xxxh': 432};
      for (final MapEntry(key: name, value: side) in sides.entries) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final pose = RibbonPose.blank()
          ..copyFrom(RibbonPose.mark)
          ..place(side * .58, Offset(side * .54, side * .492));
        // The system tints it by its opacity, so the legs behind are a lighter
        // tone of the same colour: a folded ribbon without one cut in it.
        Path leg(int from, int to) {
          final path = Path()..moveTo(pose.ax[from], pose.ay[from]);
          for (var i = from + 1; i <= to; i++) {
            path.lineTo(pose.ax[i], pose.ay[i]);
          }
          for (var i = to; i >= from; i--) {
            path.lineTo(pose.bx[i], pose.by[i]);
          }
          return path..close();
        }

        const k = kRibbonStep;
        // The tip turns forward and runs out to a point: drawn along its middle,
        // as the strip itself twists shut there.
        Offset mid(int i) => Offset((pose.ax[i] + pose.bx[i]) / 2,
            (pose.ay[i] + pose.by[i]) / 2);
        // It leaves the fold along the whole of its edge, as the other legs do.
        const first = 4 * k, last = 5 * k;
        final fold = Offset(pose.ax[first] - pose.bx[first],
                pose.ay[first] - pose.by[first]) /
            2;
        final over = <Offset>[], under = <Offset>[];
        for (var i = first; i <= last; i++) {
          final t = (i - first) / (last - first);
          final along = mid(math.min(i + 1, last)) - mid(math.max(i - 1, first));
          var out = Offset(-along.dy, along.dx) / along.distance;
          if (out.dx * fold.dx + out.dy * fold.dy < 0) out = -out;
          final turned = Curves.easeInOut.transform(math.min(1, t * 2));
          final half = Offset.lerp(fold, out * fold.distance, turned)! *
              math.pow(1 - t, .85).toDouble();
          over.add(mid(i) + half);
          under.add(mid(i) - half);
        }
        final tip = Path()..addPolygon([...over, ...under.reversed], true);
        final ink = Paint()..color = const Color(0xFFFFFFFF);
        canvas
          ..drawPath(tip, ink)
          ..drawPath(
              tip,
              ink
                ..style = PaintingStyle.stroke
                ..strokeWidth = side * .010
                ..strokeJoin = StrokeJoin.round);
        // (from, to, tone), the far ones first.
        for (final (from, to, tone) in const [
          (3 * k, 4 * k, .58),
          (2 * k, 3 * k, 1.0),
          (k, 2 * k, .58),
          (0, k, 1.0),
        ]) {
          final path = leg(from, to);
          final edge = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = side * .022
            ..strokeJoin = StrokeJoin.round
            ..blendMode = BlendMode.src
            ..color = Color.fromRGBO(255, 255, 255, tone);
          canvas
            ..drawPath(path, edge)
            ..drawPath(
                path,
                Paint()
                  ..blendMode = BlendMode.src
                  ..color = Color.fromRGBO(255, 255, 255, tone));
        }
        final image = await recorder.endRecording().toImage(side, side);
        File('android/app/src/main/res/drawable-${name}dpi/'
                'ic_launcher_monochrome.png')
            .writeAsBytesSync(await _png(image));
      }
    });
  });
}
