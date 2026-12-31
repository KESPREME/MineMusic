// Renders the switch a transition makes as contact sheets, for looking at.
// Not part of the suite (the name does not end in _test).
//   flutter test test/switch_filmstrip.dart --dart-define=OUT=D:/some/folder

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/now_playing_screen.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/utils/app_image_cache.dart';
import 'package:music_streaming_app/widgets/mini_player.dart';
import 'package:provider/provider.dart';

import 'handoff_stage.dart';

const String _out = String.fromEnvironment('OUT', defaultValue: 'build/switch');
const List<int> _times = [-1, 0, 80, 150, 240, 330, 440, 560, 800];
// The full screen goes on further: the artwork takes about four seconds.
const List<int> _long = [-1, 0, 150, 330, 800, 1600, 2400, 3200, 4200];
final GlobalKey _shot = GlobalKey();

Future<String> _cover(String name, List<Color> colors) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const rect = Rect.fromLTWH(0, 0, 600, 600);
  canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, colors));
  canvas.drawCircle(const Offset(380, 220), 130, Paint()..color = Colors.white24);
  canvas.drawCircle(const Offset(210, 380), 90, Paint()..color = Colors.black26);
  final image = await recorder.endRecording().toImage(600, 600);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File('$_out/tmp/$name.png')..createSync(recursive: true);
  file.writeAsBytesSync(data!.buffer.asUint8List());
  return file.absolute.path;
}

Future<void> _fonts() async {
  final labels = FontLoader('SheetLabel')
    ..addFont(rootBundle.load('assets/google_fonts/PlusJakartaSans-Regular.ttf'));
  await labels.load();
  var dir = File(Platform.resolvedExecutable).parent;
  while (!Directory('${dir.path}/artifacts/material_fonts').existsSync() &&
      dir.parent.path != dir.path) {
    dir = dir.parent;
  }
  final icons = File('${dir.path}/artifacts/material_fonts/MaterialIcons-Regular.otf');
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(icons.readAsBytesSync().buffer.asByteData()));
  await loader.load();
}

Future<ui.Image> _grab() async {
  final boundary = _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return boundary.toImage(pixelRatio: 2);
}

/// [frames] side by side (or stacked), each cropped to [crop] (image pixels) and
/// labelled with its time.
Future<void> _sheet(String name, List<ui.Image> frames,
    {required Rect crop, required int columns, double scale = 1, List<int> times = _times}) async {
  final w = crop.width * scale, h = crop.height * scale;
  const gap = 8.0, label = 26.0;
  final rows = (frames.length / columns).ceil();
  final size = Size(columns * w + (columns + 1) * gap, rows * (h + label) + (rows + 1) * gap);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF808080));
  for (var i = 0; i < frames.length; i++) {
    final x = gap + (i % columns) * (w + gap);
    final y = gap + (i ~/ columns) * (h + label + gap);
    final text = TextPainter(
      text: TextSpan(
          text: times[i] < 0 ? 'before' : '+${times[i]} ms',
          style: const TextStyle(fontFamily: 'SheetLabel', fontSize: 18, color: Colors.black)),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, Offset(x, y));
    canvas.drawImageRect(frames[i], crop, Rect.fromLTWH(x, y + label, w, h),
        Paint()..filterQuality = FilterQuality.high);
  }
  final image = await recorder.endRecording().toImage(size.width.ceil(), size.height.ceil());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  File('$_out/$name.png')
    ..createSync(recursive: true)
    ..writeAsBytesSync(data!.buffer.asUint8List());
}

/// Plays the handoff and grabs a frame at each of [_times].
Future<List<ui.Image>> _film(WidgetTester t, StageProvider p, [List<int> times = _times]) async {
  final frames = <ui.Image>[];
  Future<void> grab() async => frames.add((await t.runAsync(_grab))!);
  await grab();
  p.handOff();
  await t.pump();
  await grab();
  var now = 0;
  for (final at in times.skip(2)) {
    // In 16 ms frames, so what starts on a frame has its ticks.
    while (now < at) {
      final step = (at - now) < 16 ? at - now : 16;
      // The engine goes on reporting the mix, so the artwork crosses over.
      p.mixing(0.5 + now / 14000, handedOff: true);
      await t.pump(Duration(milliseconds: step));
      now += step;
    }
    await grab();
  }
  return frames;
}

Future<StageProvider> _stage(WidgetTester t, Size size, Widget Function(StageProvider) home) async {
  await t.binding.setSurfaceSize(size);
  t.view.devicePixelRatio = 1.0;
  late String a, b;
  await t.runAsync(() async {
    await _fonts();
    a = await _cover('a', const [Color(0xFF3B1D60), Color(0xFFE0607E)]);
    b = await _cover('b', const [Color(0xFF0F4C5C), Color(0xFFE9C46A)]);
  });
  final p = StageProvider(
    outgoing: stageTrack('aaaaaaaaaaa', 'Midnight City Lights', 'The Outgoing Band', art: a),
    incoming: stageTrack('bbbbbbbbbbb', 'Golden Hour', 'Someone Incoming feat. A Friend', art: b),
  );
  p.liked.add(p.incoming.id);
  p.debugRegisterWindowed(p.outgoing);
  addTearDown(p.close);
  // The covers are decoded before anything asks for them: a load begun under
  // the test's fake clock never finishes.
  await t.pumpWidget(const MaterialApp(home: SizedBox()));
  await t.runAsync(() async {
    final context = t.element(find.byType(SizedBox));
    for (final path in [a, b]) {
      for (final width in [
        AppImageCache.heroMemCache,
        AppImageCache.morphMemCache,
        AppImageCache.thumbnailMemCache,
      ]) {
        await precacheImage(ResizeImage(FileImage(File(path)), width: width), context);
      }
      await precacheImage(FileImage(File(path)), context);
    }
  });
  await t.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: p,
    child: RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: GlassTheme.build(AccentColors.peach),
        home: home(p),
      ),
    ),
  ));
  await t.runAsync(() async {
    await GoogleFonts.pendingFonts();
  });
  p.tick(p.at);
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
  // After the engine has had its start-up look, or it clears the plan again.
  p.plan();
  await t.pump(const Duration(milliseconds: 600));
  debugPrint('zone plan held: ${p.transitions.upcoming.value != null}');
  p.mixing(0.3);
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.runAsync(() async {
    await GoogleFonts.pendingFonts();
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await t.pump();
  return p;
}

/// The player and the provider go, and take their timers with them.
Future<void> _end(WidgetTester t, StageProvider p) async {
  await t.pumpWidget(const SizedBox());
  p.dispose();
  await t.pump(const Duration(seconds: 30));
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(mockStagePlugins);

  testWidgets('the player', (t) async {
    final p = await _stage(t, const Size(390, 844),
        (p) => NowPlayingScreen(track: p.currentTrack!));
    final title = t.getRect(find.text(p.outgoing.trackName));
    final transport = t.getRect(find.byIcon(Icons.pause_rounded));
    final frames = await _film(t, p);
    await t.runAsync(() async {
      await _sheet('player_deck', frames,
          crop: Rect.fromLTRB(0, (title.top - 16) * 2, 780, (transport.top - 8) * 2),
          columns: 3, scale: 0.75);
    });
    await _end(t, p);
  });

  testWidgets('the full player, until the artwork has crossed over', (t) async {
    final p = await _stage(t, const Size(390, 844),
        (p) => NowPlayingScreen(track: p.currentTrack!));
    final frames = await _film(t, p, _long);
    await t.runAsync(() => _sheet('player_full', frames,
        crop: const Rect.fromLTWH(0, 0, 780, 1688),
        columns: 9,
        scale: 0.34,
        times: _long));
    await _end(t, p);
  });

  testWidgets('the mini player', (t) async {
    await _stage(
        t,
        const Size(390, 90),
        (p) => const Scaffold(
              backgroundColor: Color(0xFF14141A),
              body: Align(alignment: Alignment.center, child: MiniPlayer()),
            ));
    final p = t.element(find.byType(MiniPlayer)).read<MusicProvider>() as StageProvider;
    final pill = t.getRect(find.byKey(const ValueKey('mini_player_lens')));
    final frames = await _film(t, p);
    await t.runAsync(() async {
      await _sheet('mini', frames,
          crop: Rect.fromLTRB(
              pill.left * 2, pill.top * 2 - 4, pill.right * 2, pill.bottom * 2 + 4),
          columns: 3, scale: 0.9);
    });
    await _end(t, p);
  });
}
