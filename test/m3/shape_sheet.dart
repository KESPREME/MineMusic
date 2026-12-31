import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/shapes/m3_shapes.dart';

// Run by hand with flutter test test/m3/shape_sheet.dart.
void main() {
  test('render the AndroidX catalog and four eight-step morphs', () async {
    await loadFontFromList(
        await File('C:/Windows/Fonts/seguisb.ttf').readAsBytes(),
        fontFamily: 'Segoe UI');
    const width = 1120, height = 1410;
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    const ink = Color(0xff675493);
    canvas.drawColor(const Color(0xfffef7ff), BlendMode.src);
    final paint = Paint()..color = ink;
    void label(String text, double x, double y) {
      final builder = ParagraphBuilder(ParagraphStyle(
        textAlign: TextAlign.center,
        fontSize: 15,
        fontFamily: 'Segoe UI',
      ))
        ..pushStyle(TextStyle(color: ink))
        ..addText(text);
      final paragraph = builder.build()
        ..layout(const ParagraphConstraints(width: 300));
      canvas.drawParagraph(paragraph, Offset(x - 150, y));
      paragraph.dispose();
    }

    final shapes = [
      M3Shapes.circle,
      M3Shapes.square,
      M3Shapes.slanted,
      M3Shapes.arch,
      M3Shapes.semiCircle,
      M3Shapes.oval,
      M3Shapes.pill,
      M3Shapes.triangle,
      M3Shapes.arrow,
      M3Shapes.fan,
      M3Shapes.diamond,
      M3Shapes.clamShell,
      M3Shapes.pentagon,
      M3Shapes.gem,
      M3Shapes.sunny,
      M3Shapes.verySunny,
      M3Shapes.cookie4Sided,
      M3Shapes.cookie6Sided,
      M3Shapes.cookie7Sided,
      M3Shapes.cookie9Sided,
      M3Shapes.cookie12Sided,
      M3Shapes.clover4Leaf,
      M3Shapes.clover8Leaf,
      M3Shapes.burst,
      M3Shapes.softBurst,
      M3Shapes.boom,
      M3Shapes.softBoom,
      M3Shapes.flower,
      M3Shapes.puffy,
      M3Shapes.puffyDiamond,
      M3Shapes.ghostish,
      M3Shapes.pixelCircle,
      M3Shapes.pixelTriangle,
      M3Shapes.bun,
      M3Shapes.heart,
    ];
    expect(shapes.toSet(), unorderedEquals(M3Shapes.all));
    for (final (i, s) in shapes.indexed) {
      final x = 80.0 + i % 7 * 160, y = 74.0 + i ~/ 7 * 160;
      final rect =
          Rect.fromCenter(center: Offset(x, y), width: 100, height: 100);
      canvas.drawPath(M3ShapeBorder(s).getOuterPath(rect), paint);
      label(s.name, x, y + 54);
    }
    final pairs = [
      M3Morph(M3Shapes.softBurst, M3Shapes.cookie9Sided),
      M3Morph(M3Shapes.oval, M3Shapes.pentagon),
      M3Morph(M3Shapes.pixelTriangle, M3Shapes.softBoom),
      M3Morph(M3Shapes.heart, M3Shapes.boom),
    ];
    final path = Path();
    for (final (row, morph) in pairs.indexed) {
      final y = 810.0 + row * 150;
      label('${morph.a.name} to ${morph.b.name}', width / 2, y);
      for (var i = 0; i < 8; i++) {
        morph.writePath(
            i / 7, path, Rect.fromLTWH(20.0 + 140 * i, y + 30, 100, 100));
        canvas.drawPath(path, paint);
      }
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final data = await image.toByteData(format: ImageByteFormat.png);
    await File('D:/Projects/m3_ref/shapes.png')
        .writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
    picture.dispose();
  });
}
