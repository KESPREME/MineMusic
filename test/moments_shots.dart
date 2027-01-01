// Renders every moment card in each look, and the drawings large, for looking
// at. Not part of the suite (the name does not end in _test).
//   flutter test test/moments_shots.dart --dart-define=OUT=D:/some/folder

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/pages/home/m3_moment_card.dart';
import 'package:music_streaming_app/services/moments/moment.dart';
import 'package:music_streaming_app/widgets/moments/glass_moment_card.dart';
import 'package:music_streaming_app/widgets/moments/moment_art_painter.dart';
import 'package:music_streaming_app/widgets/moments/moment_slot.dart';

import 'moments_host.dart';

const String _out =
    String.fromEnvironment('OUT', defaultValue: 'build/moments');
final GlobalKey _shot = GlobalKey();

const List<Moment> _all = [
  Moment(MomentKind.diwali, 2027),
  Moment(MomentKind.diwali, 2027, eve: true),
  Moment(MomentKind.holi, 2027),
  Moment(MomentKind.holi, 2027, eve: true),
  Moment(MomentKind.newYear, 2028),
  Moment(MomentKind.newYear, 2028, eve: true),
  Moment(MomentKind.christmas, 2027),
  Moment(MomentKind.christmas, 2027, eve: true),
  Moment(MomentKind.valentines, 2027),
  Moment(MomentKind.worldMusicDay, 2027),
  Moment(MomentKind.independenceDay, 2027),
  Moment(MomentKind.republicDay, 2027),
  Moment(MomentKind.yearInReview, 2027),
];

String _name(Moment m) => '${m.kind.name}${m.eve ? '_eve' : ''}';

Future<void> _save(WidgetTester tester, String name, double ratio) async {
  await tester.runAsync(() async {
    final boundary =
        _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_out/$name.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

Widget _card(MomentLook look, Moment m) {
  final data = MomentCardData(
      moment: m, busy: false, onAct: () {}, onDismiss: () {});
  return look.isGlass ? GlassMomentCard(data) : M3MomentCard(data);
}

/// [moments] one under another on the look's ground, shot at their own height.
Future<void> _stage(WidgetTester tester, MomentLook look, double width,
    List<Moment> moments, double scale) async {
  tester.view
    ..physicalSize = Size(width, 2000)
    ..devicePixelRatio = 1;
  await tester.pumpWidget(momentApp(
    look,
    scale: scale,
    reduced: true,
    home: Align(
      alignment: Alignment.topCenter,
      child: RepaintBoundary(
        key: _shot,
        child: Builder(
          builder: (context) => ColoredBox(
            color: look.isGlass
                ? const Color(0xFF101014)
                : Theme.of(context).colorScheme.surface,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [for (final m in moments) _card(look, m)],
              ),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await loadMomentFonts();
  });

  testWidgets('every event in every look', (tester) async {
    addTearDown(tester.view.reset);
    for (final look in MomentLook.values) {
      await _stage(tester, look, 360, _all, 1);
      await _save(tester, 'cards_${look.name}', 2);
      for (final m in _all) {
        await _stage(tester, look, 360, [m], 1);
        await _save(tester, '${look.name}/${_name(m)}', 3);
      }
      // A narrow phone with large text.
      await _stage(tester, look, 320, _all.sublist(8, 13), 1.5);
      await _save(tester, 'narrow_large_${look.name}', 2);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the drawings large, and coming to life', (tester) async {
    const kinds = MomentKind.values;
    const side = 288.0, gap = 12.0;
    Future<void> sheet(String name, List<(MomentKind, double)> cells,
        int columns, double cell) async {
      await tester.runAsync(() async {
        final rows = (cells.length / columns).ceil();
        final size = Size(columns * (cell + gap) + gap,
            rows * (cell + gap) + gap);
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(const Color(0xFF808080), BlendMode.src);
        for (final (i, (kind, t)) in cells.indexed) {
          canvas.save();
          canvas.translate(gap + (i % columns) * (cell + gap),
              gap + (i ~/ columns) * (cell + gap));
          MomentArtPainter(kind, AlwaysStoppedAnimation(t))
              .paint(canvas, Size.square(cell));
          canvas.restore();
        }
        final image = await recorder
            .endRecording()
            .toImage(size.width.ceil(), size.height.ceil());
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_out/$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    }

    await sheet('art_large', [for (final k in kinds) (k, 1.0)], 3, side);
    await sheet('art_entrance', [
      for (final k in kinds)
        for (final t in const [0.0, 0.25, 0.5, 0.75, 1.0]) (k, t)
    ], 5, 144);
  });
}
