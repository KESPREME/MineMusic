import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/glass/chrome_glass.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/m3/tokens/m3_type.dart';
import 'package:music_streaming_app/main.dart' show materialYouTheme;
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/settings_screen.dart';
import 'package:music_streaming_app/services/app_platform.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/theme/amoled_theme.dart';
import 'package:music_streaming_app/theme/app_font.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;

const _peach = AccentColors.peach;

Map<String, Object> phone(int shade) => {
      for (final k in [
        'accent1',
        'accent2',
        'accent3',
        'neutral1',
        'neutral2'
      ])
        k: Int32List.fromList(List<int>.filled(13, shade)),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> asked;
  Map<String, Object>? wallpaper;

  void host({bool mock = true}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            AppPlatform.channel,
            !mock
                ? null
                : (call) async {
                    asked.add(call.method);
                    return call.method == 'systemPalette' ? wallpaper : null;
                  });
  }

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppFont.debugReset();
    asked = [];
    wallpaper = null;
    host();
  });
  tearDown(() => host(mock: false));

  Future<ThemeProvider> provider(
      [Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(Map.of(saved));
    final p = ThemeProvider();
    await p.initialize();
    addTearDown(p.dispose);
    return p;
  }

  final materialYou = <String, Object>{
    'app_theme_mode': AppThemeMode.materialYou.index
  };

  ColorScheme scheme(ThemeProvider p, {PaletteGenerator? palette}) =>
      p.m3Scheme(
          platform: Brightness.dark, accent: _peach, palette: palette);

  group('ThemeProvider', () {
    test('defaults: follow the system, colours from the wallpaper', () async {
      final p = await provider();
      expect(p.m3Appearance, M3Appearance.system);
      expect(p.m3ColorSource, M3ColorSource.wallpaper);
      expect(p.m3EffectiveSource, M3ColorSource.wallpaper);
    });

    test('light is light, system follows the phone, the rest are dark',
        () async {
      final p = await provider();
      for (final a in M3Appearance.values) {
        await p.setM3Appearance(a);
        final light = a == M3Appearance.light || a == M3Appearance.system;
        expect(p.m3Brightness(Brightness.light),
            light ? Brightness.light : Brightness.dark);
        expect(p.m3Brightness(Brightness.dark),
            a == M3Appearance.light ? Brightness.light : Brightness.dark);
        expect(p.m3Black, a == M3Appearance.black);
      }
    });

    test('both choices persist', () async {
      final p = await provider();
      var told = 0;
      p.addListener(() => told++);
      await p.setM3Appearance(M3Appearance.black);
      await p.setM3ColorSource(M3ColorSource.albumArt);
      expect(told, 2);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('m3_appearance'), 'black');
      expect(prefs.getString('m3_color_source'), 'albumArt');

      final next = ThemeProvider();
      await next.initialize();
      expect(next.m3Appearance, M3Appearance.black);
      expect(next.m3ColorSource, M3ColorSource.albumArt);
    });

    test('Pure black carries over until a mode is chosen', () async {
      final p = await provider({'amoled_black_enabled': true});
      expect(p.m3Appearance, M3Appearance.black);
      await p.setM3Appearance(M3Appearance.dark);
      expect(p.m3Black, isFalse);
    });

    test('Dynamic colours off means the accent', () async {
      wallpaper = phone(0xFF336699);
      final p = await provider(materialYou);
      final before = scheme(p).primary;
      await p.setDynamicColorEnabled(false);
      expect(p.m3EffectiveSource, M3ColorSource.accent);
      expect(p.m3ColorSource, M3ColorSource.wallpaper, reason: 'kept');
      final after = scheme(p);
      expect(after.primary, isNot(before));
      expect(
          after,
          schemeFromSeed(_peach, Brightness.dark,
              variant: DynamicSchemeVariant.tonalSpot));
    });

    test('the wallpaper is read at start in Material You only', () async {
      wallpaper = phone(0xFF336699);
      await provider();
      expect(asked, isNot(contains('systemPalette')));

      final p = await provider(materialYou);
      expect(asked, contains('systemPalette'));
      expect(scheme(p).primary, const Color(0xFF336699));
    });

    test('switching to Material You reads it', () async {
      wallpaper = phone(0xFF336699);
      final p = await provider();
      await p.switchTheme(AppThemeMode.materialYou);
      expect(scheme(p).primary, const Color(0xFF336699));
    });

    testWidgets('a new wallpaper is seen on resume', (tester) async {
      wallpaper = phone(0xFF336699);
      final p = await provider(materialYou);
      var told = 0;
      p.addListener(() => told++);
      wallpaper = phone(0xFF993366);
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump();
      expect(scheme(p).primary, const Color(0xFF993366));
      expect(told, 1);
    });

    test('no wallpaper colours: the fallback seed', () async {
      final p = await provider(materialYou);
      expect(
          scheme(p),
          schemeFromSeed(M3Color.fallbackSeed, Brightness.dark,
              variant: DynamicSchemeVariant.tonalSpot));
    });

    test('album art: the cover, grey covers grey, no cover the wallpaper',
        () async {
      wallpaper = phone(0xFF336699);
      final p = await provider(materialYou);
      await p.setM3ColorSource(M3ColorSource.albumArt);
      final red = PaletteGenerator.fromColors(
          [PaletteColor(const Color(0xFFD32F2F), 100)]);
      final grey = PaletteGenerator.fromColors(
          [PaletteColor(const Color(0xFF777777), 100)]);
      expect(scheme(p, palette: red),
          schemeFromSeed(const Color(0xFFD32F2F), Brightness.dark));
      expect(
          scheme(p, palette: grey),
          schemeFromSeed(M3Color.fallbackSeed, Brightness.dark,
              monochrome: true));
      expect(scheme(p).primary, const Color(0xFF336699));
    });
  });

  test('the app theme keeps what shared widgets read', () async {
    final p = await provider({
      ...materialYou,
      'm3_appearance': 'black',
    });
    final t = materialYouTheme(p,
        platform: Brightness.light,
        accent: _peach,
        glassRendering: GlassRendering.auto);
    expect(t.brightness, Brightness.dark);
    expect(t.scaffoldBackgroundColor, const Color(0xFF000000));
    expect(t.extension<AmoledTheme>()!.enabled, isTrue);
    expect(t.extension<ChromeGlassTheme>()!.rendering, GlassRendering.auto);
    expect(t.extension<M3Emphasized>(), isNotNull);
  });

  group('settings', () {
    late MockMusicProvider music;
    setUpAll(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      music = MockMusicProvider();
    });

    Future<ThemeProvider> page(WidgetTester tester, Map<String, Object> saved,
        {double width = 412, double textScale = 1}) async {
      final theme = await provider(saved);
      tester.view.physicalSize = Size(width, 5000);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: music),
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          ChangeNotifierProvider<AuthService>.value(value: AuthService()),
          ChangeNotifierProvider<AccentController>(
              create: (_) => AccentController()),
        ],
        child: MaterialApp(
          theme: M3Theme.build(
              scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
              black: false),
          home: const SettingsSubPage(page: SettingsPageId.appearance),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 1000));
      return theme;
    }

    testWidgets('glass shows none of the new rows', (tester) async {
      await page(tester, const {});
      expect(find.text('Colour from'), findsNothing);
      expect(find.text('Theme mode'), findsNothing);
      expect(find.text('Pure black'), findsOneWidget);
    });

    testWidgets('Material You: mode replaces Pure black', (tester) async {
      final theme = await page(tester, materialYou);
      expect(find.text('Pure black'), findsNothing);
      expect(find.text('Theme mode'), findsOneWidget);
      expect(find.text('Light'), findsOneWidget);
      expect(find.text('System'), findsOneWidget);
      await tester.tap(find.text('Black'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(theme.m3Appearance, M3Appearance.black);
    });

    testWidgets('the colour source is chosen on the page', (tester) async {
      final theme = await page(tester, materialYou);
      expect(find.text('Wallpaper'), findsOneWidget);
      await tester.tap(find.text('Album art'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(theme.m3ColorSource, M3ColorSource.albumArt);

      await theme.setDynamicColorEnabled(false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Colour from'), findsNothing);
    });

    testWidgets('the font row names the face in use', (tester) async {
      await page(tester, materialYou);
      expect(find.text('Google Sans Flex'), findsOneWidget);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      await page(tester, materialYou, width: 320, textScale: 1.6);
      expect(find.text('Colour from'), findsOneWidget);
    });
  });
}
