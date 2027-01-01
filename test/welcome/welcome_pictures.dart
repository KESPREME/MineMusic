// Pictures of the welcome, to look at. Not a test of anything:
//   flutter test test/welcome/welcome_pictures.dart --dart-define=OUT=<dir>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/main.dart' show materialYouTheme;
import 'package:music_streaming_app/presentation/welcome/welcome_screen.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String out = String.fromEnvironment('OUT', defaultValue: 'build/welcome');
const double ratio = 1.25;

Future<void> loadFonts() async {
  Future<void> load(String family, String path) => (FontLoader(family)
        ..addFont(Future.value(
            ByteData.sublistView(File(path).readAsBytesSync()))))
      .load();
  await load('Google Sans Flex', 'assets/m3_fonts/GoogleSansFlex.ttf');
  final sdk = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  await load('MaterialIcons',
      '${sdk.path}/artifacts/material_fonts/MaterialIcons-Regular.otf');
}

Widget app(ThemeProvider themes, Widget child, GlobalKey shot,
        {double text = 1, bool still = false, Brightness platform = Brightness.dark}) =>
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ChangeNotifierProvider(create: (_) => AccentController()),
        ChangeNotifierProvider<AuthService>.value(value: AuthService()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, t, _) => MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: t.isMaterialYou
              ? materialYouTheme(t,
                  platform: platform,
                  accent: const Color(0xFFFFB59A),
                  glassRendering: t.glassRendering)
              : GlassTheme.build(const Color(0xFFFFB59A)),
          builder: (context, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(text),
              disableAnimations: still,
              platformBrightness: platform,
              viewPadding: const EdgeInsets.only(top: 36, bottom: 20),
              padding: const EdgeInsets.only(top: 36, bottom: 20),
            ),
            child: RepaintBoundary(key: shot, child: child),
          ),
          home: const SizedBox(),
        ),
      ),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> sheet(
    WidgetTester tester,
    String name,
    List<(int, int)> moments, {
    required bool material,
    M3Appearance? appearance,
    Size size = const Size(412, 892),
    double text = 1,
    bool still = false,
    bool arriving = false,
  }) async {
    tester.view
      ..physicalSize = size * ratio
      ..devicePixelRatio = ratio;
    addTearDown(tester.view.reset);
    await tester.runAsync(loadFonts);
    // The host answers nothing here, and waiting for it would be for ever.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('mine_music/app'), (_) async => null);
    final themes = ThemeProvider();
    await themes.initialize();
    if (material) await themes.switchTheme(AppThemeMode.materialYou);
    if (appearance != null) await themes.setM3Appearance(appearance);
    final pictures = <ui.Image>[];
    for (final (page, ms) in moments) {
      final shot = GlobalKey();
      await tester.pumpWidget(app(
        themes,
        WelcomeScreen(
          key: UniqueKey(),
          initialPage: page,
          onPage: (_) {},
          onDone: ({required skipped}) async {},
          onRevealApp: () {},
          fromLaunch: arriving,
        ),
        shot,
        text: text,
        still: still,
      ));
      await tester.runAsync(() => GoogleFonts.pendingFonts());
      await tester.pump();
      for (var t = 0; t < ms; t += 100) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      for (final s in tester.stateList<ScrollableState>(find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(Scrollable)))) {
        // ignore: avoid_print
        print('$name page $page hides ${s.position.maxScrollExtent}');
      }
      await tester.runAsync(() async {
        final box =
            shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        pictures.add(await box.toImage(pixelRatio: ratio));
      });
    }
    await tester.runAsync(() async {
      final w = pictures.first.width, h = pictures.first.height;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)
        ..drawColor(const Color(0xFF444444), BlendMode.src);
      for (final (i, p) in pictures.indexed) {
        canvas.drawImage(p, Offset(i * (w + 12.0), 0), Paint());
      }
      final image = await recorder
          .endRecording()
          .toImage(pictures.length * (w + 12), h);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory(out).createSync(recursive: true);
      File('$out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  const all = [(0, 2400), (1, 2200), (2, 3900), (3, 600), (4, 600)];
  testWidgets('glass', (t) => sheet(t, 'glass', all, material: false));
  testWidgets('m3 dark', (t) => sheet(t, 'm3_dark', all, material: true, appearance: M3Appearance.dark));
  testWidgets('m3 light', (t) => sheet(t, 'm3_light', all, material: true, appearance: M3Appearance.light));
  testWidgets('narrow glass', (t) => sheet(t, 'narrow_glass', all, material: false, size: const Size(360, 736)));
  testWidgets('narrow m3', (t) => sheet(t, 'narrow_m3', all, material: true, size: const Size(360, 736)));
  testWidgets('arriving', (t) => sheet(t, 'arriving', const [(0, 0), (0, 200), (0, 400), (0, 600), (0, 900), (0, 1900)], material: false, arriving: true, size: const Size(360, 792)));
  testWidgets('small', (t) => sheet(t, 'small', all, material: false, size: const Size(320, 568), text: 1.5, still: true));
}
