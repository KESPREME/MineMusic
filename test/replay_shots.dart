// Renders every page of the year's story in both themes, the contact sheets,
// the share pictures and the share pages, for looking at. Not part of the suite
// (the name does not end in _test).
//   flutter test test/replay_shots.dart --dart-define=OUT=D:/some/folder
// A PART of story, little or share renders only that.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_share_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_story_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/presentation/replay/replay_share_card.dart';
import 'package:music_streaming_app/presentation/share_card/share_card_renderer.dart';
import 'package:music_streaming_app/screens/replay_share_screen.dart';
import 'package:music_streaming_app/screens/replay_story_screen.dart';
import 'package:music_streaming_app/services/replay/replay_recap.dart';
import 'package:music_streaming_app/services/replay/replay_summary.dart';
import 'package:music_streaming_app/widgets/replay/habit_emblem.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'moments_host.dart';
import 'replay_year_fixture.dart';

const String _out = String.fromEnvironment('OUT',
    defaultValue: 'D:/Projects/am_ref/shots/replay');
const String _part = String.fromEnvironment('PART');
final GlobalKey _shot = GlobalKey();
final _now = DateTime(2027, 1, 5, 12);

late Directory _covers;

/// Twelve made-up covers, as files.
String _art(int track) =>
    File('${_covers.path}/${track % 12}.png').uri.toString();

/// A day as people have them: late evenings most, a morning rise, little before
/// dawn; still a night listener's.
int _hour(int n) {
  const weights = [
    10, 6, 3, 1, 0, 0, 1, 3, 5, 4, 3, 3, //
    4, 3, 3, 3, 4, 5, 7, 8, 9, 10, 18, 16,
  ];
  var at = (n * 37) % weights.fold<int>(0, (a, b) => a + b);
  var h = 0;
  while (at >= weights[h]) {
    at -= weights[h++];
  }
  return h;
}

Future<void> _paintCovers() async {
  _covers = Directory.systemTemp.createTempSync('covers');
  for (var i = 0; i < 12; i++) {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const box = Rect.fromLTWH(0, 0, 480, 480);
    final hue = (i * 67 + 200) % 360.0;
    Color c(double h, double s, double l) =>
        HSLColor.fromAHSL(1, h % 360, s, l).toColor();
    canvas.drawRect(
        box,
        Paint()
          ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight,
              [c(hue, .7, .62), c(hue + 60, .65, .22)]));
    final r = math.Random(i);
    for (var n = 0; n < 3; n++) {
      canvas.drawCircle(
          Offset(r.nextDouble() * 480, r.nextDouble() * 480),
          90 + r.nextDouble() * 130,
          Paint()..color = c(hue + 30 * n, .8, .75).withValues(alpha: .35));
    }
    canvas.drawCircle(const Offset(240, 240), 74, Paint()..color = c(hue + 180, .7, .6));
    final image = await recorder.endRecording().toImage(480, 480);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('${_covers.path}/$i.png').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  }
}

/// The plain face of the glass buttons, from the SDK's own fonts.
Future<void> _loadRoboto() async {
  var dir = File(Platform.resolvedExecutable).parent;
  while (!Directory('${dir.path}/artifacts/material_fonts').existsSync() &&
      dir.parent.path != dir.path) {
    dir = dir.parent;
  }
  final loader = FontLoader('Roboto');
  for (final face in const ['Regular', 'Medium', 'Bold']) {
    final file =
        File('${dir.path}/artifacts/material_fonts/Roboto-$face.ttf');
    loader.addFont(
        Future.value(file.readAsBytesSync().buffer.asByteData()));
  }
  await loader.load();
}

Future<ReplaySummary> _year(WidgetTester tester,
    {bool covers = true, bool little = false}) async {
  SharedPreferences.setMockInitialValues({});
  final stats = await tester.runAsync(() async {
    await seedYear(2026,
        fromMonth: little ? 12 : 3,
        fromDay: little ? 22 : 1,
        artists: little ? 2 : 15,
        genres: little ? const ['Indie'] : const ['Pop', 'Indie', 'Electronic'],
        art: covers ? _art : (_) => '',
        hour: _hour);
    return yearListener(_now);
  });
  return ReplaySummary.of(stats!, ReplayPeriod.year, now: _now, year: 2026);
}

/// Lets file pictures be read and drawn: their bytes come from real IO.
Future<void> _settleImages(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 300));
  }
}

Future<Uint8List> _grab(WidgetTester tester, double ratio) async {
  late Uint8List bytes;
  await tester.runAsync(() async {
    final boundary =
        _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: ratio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    bytes = data!.buffer.asUint8List();
    image.dispose();
  });
  return bytes;
}

void _write(String name, Uint8List bytes) => File('$_out/$name.png')
  ..createSync(recursive: true)
  ..writeAsBytesSync(bytes);

Future<void> _sheet(
    WidgetTester tester, String name, List<Uint8List> frames) async {
  await tester.runAsync(() async {
    final images = [
      for (final f in frames)
        (await (await ui.instantiateImageCodec(f, targetWidth: 360))
                .getNextFrame())
            .image,
    ];
    const gap = 10.0;
    final w = images.first.width.toDouble(), h = images.first.height.toDouble();
    final columns = math.min(6, images.length);
    final rows = (images.length / columns).ceil();
    final size =
        Size(columns * (w + gap) - gap, rows * (h + gap) - gap);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xFFFF00FF), BlendMode.src);
    for (final (i, image) in images.indexed) {
      canvas.drawImage(image,
          Offset((i % columns) * (w + gap), (i ~/ columns) * (h + gap)), Paint());
      image.dispose();
    }
    final out = await recorder
        .endRecording()
        .toImage(size.width.round(), size.height.round());
    final data = await out.toByteData(format: ui.ImageByteFormat.png);
    _write(name, data!.buffer.asUint8List());
    out.dispose();
  });
}

Future<void> _app(WidgetTester tester, Widget home,
    {required bool m3,
    required Size size,
    double scale = 1,
    Brightness brightness = Brightness.dark,
    Color? seed}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1
    ..padding = const FakeViewPadding(top: 36, bottom: 20);
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: m3
          ? M3Theme.build(
              scheme:
                  schemeFromSeed(seed ?? M3Color.fallbackSeed, brightness),
              black: false)
          : momentTheme(MomentLook.glass),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: home,
    ),
  ));
}

Future<void> _story(WidgetTester tester, ReplaySummary s,
    {required bool m3,
    required Size size,
    required String tag,
    double scale = 1,
    Brightness brightness = Brightness.dark,
    Color? seed}) async {
  const long = Duration(seconds: 60);
  await _app(
      tester,
      m3
          ? M3ReplayStoryPage(summary: s, pageDuration: long)
          : ReplayStoryScreen(summary: s, pageDuration: long),
      m3: m3,
      size: size,
      scale: scale,
      brightness: brightness,
      seed: seed);
  final theme = m3 ? 'm3' : 'glass';
  final pages = ReplayStoryScreen.pagesFor(s);
  final frames = <Uint8List>[];
  for (var i = 0; i < pages.length; i++) {
    if (i > 0) {
      await tester.tapAt(Offset(size.width - 12, size.height / 2));
      await tester.pump();
    }
    await _settleImages(tester);
    // The page's own entrance is over.
    await tester.pump(const Duration(seconds: 18));
    await _settleImages(tester);
    expect(tester.takeException(), isNull, reason: '$theme $tag ${pages[i]}');
    final png = await _grab(tester, 2);
    _write('${theme}_${tag}_${'$i'.padLeft(2, '0')}_${pages[i]}', png);
    frames.add(png);
  }
  await _sheet(tester, 'sheet_${theme}_$tag', frames);
  await tester.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await loadMomentFonts();
    await _loadRoboto();
    await _paintCovers();
  });
  tearDownAll(() => _covers.deleteSync(recursive: true));

  const phone = Size(412, 915), small = Size(360, 640);
  bool wanted(String part) => _part.isEmpty || _part == part;

  testWidgets('the year', (tester) async {
    if (!wanted('story')) return;
    addTearDown(tester.view.reset);
    debugDisableShadows = false;
    final s = await _year(tester);
    for (final m3 in const [false, true]) {
      await _story(tester, s, m3: m3, size: phone, tag: '412');
      await _story(tester, s, m3: m3, size: small, tag: '360x15', scale: 1.5);
    }
    debugDisableShadows = true;
  });

  testWidgets('no covers, little data, other colours', (tester) async {
    if (!wanted('little')) return;
    addTearDown(tester.view.reset);
    debugDisableShadows = false;
    final bare = await _year(tester, covers: false);
    final little = await _year(tester, little: true);
    for (final m3 in const [false, true]) {
      await _story(tester, bare, m3: m3, size: phone, tag: 'nocovers');
      await _story(tester, little, m3: m3, size: phone, tag: 'little');
    }
    final s = await _year(tester);
    await _story(tester, s,
        m3: true,
        size: phone,
        tag: 'light',
        brightness: Brightness.light,
        seed: const Color(0xFF2E5BB8));
    await _story(tester, s,
        m3: true, size: phone, tag: 'green', seed: const Color(0xFF6D8F2A));
    debugDisableShadows = true;
  });

  testWidgets('every emblem', (tester) async {
    if (!wanted('little')) return;
    addTearDown(tester.view.reset);
    debugDisableShadows = false;
    for (final m3 in const [false, true]) {
      await _app(
          tester,
          Builder(builder: (context) {
            final scheme = Theme.of(context).colorScheme;
            return ColoredBox(
              color: m3 ? scheme.primaryContainer : const Color(0xFF34343A),
              child: Center(
                child: Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final habit in ListeningHabit.values)
                      HabitEmblem(
                        habit: habit,
                        size: 180,
                        plate: const CircleBorder(),
                        fill: m3
                            ? scheme.tertiary
                            : Colors.white.withValues(alpha: .10),
                        rim: m3 ? null : Colors.white.withValues(alpha: .22),
                        ink: m3 ? scheme.onTertiary : Colors.white,
                        accent: m3
                            ? scheme.tertiaryContainer
                            : const Color(0xFFFF3B5C),
                      ),
                  ],
                ),
              ),
            );
          }),
          m3: m3,
          size: const Size(412, 840));
      await tester.pump(const Duration(seconds: 1));
      _write('emblems_${m3 ? 'm3' : 'glass'}', await _grab(tester, 2));
    }
    await tester.pumpWidget(const SizedBox());
    debugDisableShadows = true;
  });

  testWidgets('the pictures to share', (tester) async {
    if (!wanted('share')) return;
    addTearDown(tester.view.reset);
    debugDisableShadows = false;
    final year = await _year(tester);
    final bare = await _year(tester, covers: false);
    final month = await tester.runAsync(() async {
      SharedPreferences.setMockInitialValues({});
      await seedYear(2027, untilMonth: 1, art: _art, hour: _hour);
      return ReplaySummary.of(await yearListener(_now), ReplayPeriod.month,
          now: _now);
    });
    late Uint8List picture;
    for (final (name, s) in [
      ('card_year', year),
      ('card_no_covers', bare),
      ('card_month', month!),
    ]) {
      await tester.runAsync(() async {
        final png = await renderShareCard(replayShareCard(s));
        _write(name, png);
        if (name == 'card_year') picture = png;
      });
    }
    for (final m3 in const [false, true]) {
      await _app(
          tester,
          m3
              ? M3ReplaySharePage(summary: year, render: () async => picture)
              : ReplayShareScreen(summary: year, render: () async => picture),
          m3: m3,
          size: small,
          scale: 1.5);
      await _settleImages(tester);
      _write('${m3 ? 'm3' : 'glass'}_share_360x15', await _grab(tester, 2));
      await tester.pumpWidget(const SizedBox());
    }
    debugDisableShadows = true;
  });
}
