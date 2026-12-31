import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/providers/mini_player_visibility.dart';
import 'package:music_streaming_app/widgets/settings/items/appearance_items.dart'
    show kMiniPlayerChoices;
import 'package:music_streaming_app/providers/lyrics_hiding.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/settings_screen.dart';
import 'package:music_streaming_app/screens/song_transitions_screen.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/storage_usage.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:music_streaming_app/theme/app_font.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/liquid_switch.dart';
import 'package:music_streaming_app/widgets/settings/clear_cache_sheet.dart';
import 'package:music_streaming_app/widgets/settings/look_miniature.dart';
import 'package:music_streaming_app/widgets/settings/look_painter.dart';
import 'package:music_streaming_app/widgets/settings/setting_anchor.dart';
import 'package:music_streaming_app/widgets/settings/storage_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

/// THE SETTINGS PAGES.
///
/// Every page fits a small phone with large text, every setting is on exactly
/// one of them, search shows the settings themselves and leads to their place,
/// and the pictures show what is set.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockMusicProvider music;
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    music = MockMusicProvider();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppFont.debugReset();
    StorageMeter.instance.debugReset();
    StorageMeter.debugMeasure = () async => const StorageUsage(
        downloads: 412000000, images: 86000000, other: 23000000);
  });
  tearDown(() => StorageMeter.debugMeasure = null);

  late ThemeProvider theme;
  late AccentController accent;

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
  }

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(412, 5000),
    double textScale = 1,
  }) async {
    theme = ThemeProvider();
    await theme.initialize();
    accent = AccentController();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: music),
          ChangeNotifierProvider<ThemeProvider>.value(value: theme),
          ChangeNotifierProvider<AuthService>.value(value: AuthService()),
          ChangeNotifierProvider<AccentController>.value(value: accent),
        ],
        // As in the app, the theme carries pure black.
        child: Builder(
          builder: (context) => MaterialApp(
            theme: GlassTheme.build(AccentColors.peach,
                amoled: context.watch<ThemeProvider>().isAmoled),
            home: home,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Widget screen(SettingsPageId id) => id == SettingsPageId.root
      ? const SettingsScreen()
      : SettingsSubPage(page: id);

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField).first, query);
    await settle(tester);
  }

  SettingAnchorState anchor(WidgetTester tester, String id) =>
      tester.state<SettingAnchorState>(find.byKey(ValueKey('setting_$id')));

  // Any overflow is an error here, and an error fails the test.
  group('fits', () {
    for (final width in [320.0, 412.0]) {
      for (final scale in [1.0, 1.6]) {
        final at = '${width.toInt()} dp, text x$scale';

        for (final id in SettingsPageId.values) {
          testWidgets('${id.name} at $at', (tester) async {
            await pump(tester, screen(id),
                size: Size(width, 5000), textScale: scale);
            expect(find.text(id.title), findsWidgets);
          });
        }

        testWidgets('search results at $at', (tester) async {
          await pump(tester, const SettingsScreen(),
              size: Size(width, 9000), textScale: scale);
          await search(tester, 'a');
          expect(find.byType(SettingAnchor), findsAtLeastNWidgets(20));
        });

        for (final style in TransitionStyle.values) {
          testWidgets('song transitions (${style.name}) at $at',
              (tester) async {
            final settings = TransitionSettings();
            await settings.load();
            await settings.setEnabled(true);
            await settings.setStyle(style);
            await pump(tester, SongTransitionsScreen(settings: settings),
                size: Size(width, 5000), textScale: scale);
            expect(find.text('Balance loudness'), findsOneWidget);
            await tester.pumpWidget(const SizedBox.shrink());
          });
        }
      }
    }

    testWidgets('the first page scrolls under its bar on a small phone',
        (tester) async {
      await pump(tester, const SettingsScreen(),
          size: const Size(320, 560), textScale: 1.6);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
      await settle(tester);
      // The footer clears the bottom, where the mini player and the system
      // bar are.
      expect(tester.getRect(find.textContaining('Made with')).bottom,
          lessThan(560 - 96));
    });
  });

  testWidgets('every setting is on exactly one page, the one it names',
      (tester) async {
    // Some settings only apply to one theme, so both are walked.
    final found = <String, Set<SettingsPageId>>{};
    for (final materialYou in [false, true]) {
      for (final id in SettingsPageId.values) {
        // The theme chosen for the page before is forgotten.
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await pump(tester, screen(id));
        if (materialYou) {
          await tester.runAsync(() => theme.toggleTheme());
          await settle(tester);
        }
        final here = <String>[
          for (final a
              in tester.widgetList<SettingAnchor>(find.byType(SettingAnchor)))
            a.id
        ];
        expect(here.length, here.toSet().length, reason: '${id.name} repeats');
        for (final setting in here) {
          (found[setting] ??= {}).add(id);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
    for (final item in settingsRegistry) {
      expect(found[item.id], {item.page}, reason: item.id);
    }
    expect(found.keys.toSet(), settingsRegistry.map((i) => i.id).toSet());
  });

  testWidgets('Dynamic colours is offered only where it applies',
      (tester) async {
    await pump(tester, screen(SettingsPageId.appearance));
    expect(find.text('Dynamic colours'), findsNothing);
    await tester.runAsync(() => theme.toggleTheme());
    await settle(tester);
    expect(find.text('Dynamic colours'), findsOneWidget);
  });

  testWidgets('the lyrics hiding rows change what the player reads',
      (tester) async {
    LyricsHiding.instance.debugReset();
    addTearDown(LyricsHiding.instance.debugReset);
    await pump(tester, screen(SettingsPageId.lyrics));
    await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('setting_lyrics.hideOnScroll')),
        matching: find.byType(LiquidSwitch)));
    await settle(tester);
    expect(LyricsHiding.instance.onScroll, isFalse);
    for (final (label, seconds) in [('30 s', 30), ('Off', 0), ('3 s', 3)]) {
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('setting_lyrics.hideAfter')),
          matching: find.text(label)));
      await settle(tester);
      expect(LyricsHiding.instance.seconds, seconds);
    }
  });

  testWidgets('the Mini player row changes what the bar goes by',
      (tester) async {
    MiniPlayerVisibility.instance.debugReset();
    addTearDown(MiniPlayerVisibility.instance.debugReset);
    await pump(tester, screen(SettingsPageId.appearance));
    for (final (mode, label) in kMiniPlayerChoices.reversed) {
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('setting_prefs.miniPlayer')),
          matching: find.text(label)));
      await settle(tester);
      expect(MiniPlayerVisibility.instance.mode, mode);
    }
  });

  group('search', () {
    testWidgets('shows a switch that works where it is', (tester) async {
      await pump(tester, const SettingsScreen());
      await search(tester, 'pure black');
      expect(theme.isAmoled, isFalse);
      await tester.tap(find.descendant(
          of: find.byKey(const ValueKey('setting_prefs.amoled')),
          matching: find.byType(LiquidSwitch)));
      await settle(tester);
      expect(theme.isAmoled, isTrue);
      expect(find.byType(SettingsSubPage), findsNothing);
    });

    // A row that leads somewhere must, from search, lead to its own place.
    for (final item in settingsRegistry
        .where((i) => !i.inline && i.page != SettingsPageId.root)) {
      testWidgets('${item.id} opens its page at that row', (tester) async {
        await pump(tester, const SettingsScreen(), size: const Size(412, 620));
        await search(tester, item.title);
        final row = find.byKey(ValueKey('setting_${item.id}'));
        await tester.ensureVisible(row);
        await tester.pump();
        await tester.tap(row);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 500));

        final page =
            tester.widget<SettingsSubPage>(find.byType(SettingsSubPage));
        expect(page.page, item.page);
        expect(page.highlight, item.id);
        expect(anchor(tester, item.id).markStrength, greaterThan(0));
        final rect = tester.getRect(row);
        expect(rect.top, greaterThanOrEqualTo(56));
        expect(rect.bottom, lessThanOrEqualTo(620));

        // Once: the mark goes and stays gone.
        await tester.pump(const Duration(milliseconds: 2000));
        expect(anchor(tester, item.id).markStrength, 0);
      });
    }

    testWidgets('a page caption opens the page at its first match',
        (tester) async {
      await pump(tester, const SettingsScreen(), size: const Size(412, 520));
      await search(tester, 'bolder');
      await tester.tap(find.byKey(const ValueKey('caption_appearance')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 500));
      expect(anchor(tester, 'prefs.weight').markStrength, greaterThan(0));
      expect(anchor(tester, 'prefs.font').markStrength, 0);
      expect(tester.getRect(find.byKey(const ValueKey('setting_prefs.weight'))).bottom,
          lessThanOrEqualTo(520));
      await tester.pump(const Duration(milliseconds: 2000));
    });
  });

  group('the miniature', () {
    LookPainter painter(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.descendant(
            of: find.byType(LookMiniature), matching: find.byType(CustomPaint)))
        .map((p) => p.painter)
        .whereType<LookPainter>()
        .single;

    TextStyle title(WidgetTester tester) => tester
        .widget<Text>(find.descendant(
            of: find.byType(LookMiniature),
            matching: find.text(LookMiniature.fallbackTitle)))
        .style!;

    testWidgets('takes the accent that is picked', (tester) async {
      await pump(tester, screen(SettingsPageId.appearance));
      final before = painter(tester).colours.accent;
      expect(before, accent.accent);
      final other = AccentPreset.values.firstWhere((p) => p != accent.preset);
      await tester.runAsync(() => accent.setPreset(other));
      await settle(tester);
      expect(accent.accent, isNot(before));
      expect(painter(tester).colours.accent, accent.accent);
    });

    testWidgets('goes black with Pure black', (tester) async {
      await pump(tester, screen(SettingsPageId.appearance));
      expect(painter(tester).colours.black, 0);
      expect(painter(tester).colours.frost, 0);
      await tester.runAsync(() => theme.setAmoled(true));
      await settle(tester);
      expect(painter(tester).colours.black, 1);
      expect(painter(tester).colours.frost, 1);
    });

    testWidgets('turning Pure black on keeps the page where it was scrolled',
        (tester) async {
      await pump(tester, screen(SettingsPageId.appearance),
          size: const Size(412, 640));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -240));
      await settle(tester);
      final scroll = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      final before = scroll.offset;
      expect(before, greaterThan(0));

      // The app's theme carries pure black, so the page sees it change.
      await tester.runAsync(() => theme.setAmoled(true));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(scroll.offset, before);
      expect(painter(tester).colours.black, 1);
    });

    testWidgets('is set in the chosen weight', (tester) async {
      await pump(tester, screen(SettingsPageId.appearance));
      final before = title(tester).fontWeight!;
      await tester.runAsync(() => theme.setFontWeightDelta(-1));
      await settle(tester);
      expect(title(tester).fontWeight!.value, lessThan(before.value));
    });

    testWidgets('a swatch on the first page recolours it', (tester) async {
      await pump(tester, const SettingsScreen());
      final before = painter(tester).colours.accent;
      final name = find.bySemanticsLabel(RegExp(r' accent$'));
      final semantics = tester.ensureSemantics();
      await tester.pump();
      await tester.tap(name.at(4));
      await settle(tester);
      expect(painter(tester).colours.accent, isNot(before));
      expect(find.byType(SettingsSubPage), findsNothing);
      semantics.dispose();
    });
  });

  group('storage', () {
    test('the walk counts each kind once', () async {
      final root = Directory.systemTemp.createTempSync('storage_walk');
      addTearDown(() => root.deleteSync(recursive: true));
      void write(String path, int bytes) {
        final f = File('${root.path}/$path')..createSync(recursive: true);
        f.writeAsBytesSync(List<int>.filled(bytes, 0));
      }

      write('support/offline_music/a.m4a', 1000);
      write('support/offline_music/covers/a.jpg', 100);
      write('cache/$kImageCacheFolder/x', 2000);
      write('cache/streams/one', 3000);
      write('cache/two', 40);
      write('db/lyrics_cache.db', 500);
      write('db/library.db', 9999);

      final paths = StoragePaths(
        downloads: '${root.path}/support/offline_music',
        imageCache: '${root.path}/cache/$kImageCacheFolder',
        cacheRoots: ['${root.path}/cache', '${root.path}/not_there'],
        cacheFiles: ['${root.path}/db/lyrics_cache.db'],
      );
      const expected =
          StorageUsage(downloads: 1100, images: 2000, other: 3540);
      expect(walkStorage(paths), expected);
      expect(await measureStorage(paths), expected);
      expect(expected.total, 6640);
    });

    test('sizes read like sizes', () {
      expect(formatStorage(0), '0 MB');
      expect(formatStorage(740000), '740 KB');
      expect(formatStorage(2400000), '2.4 MB');
      expect(formatStorage(86000000), '86 MB');
      expect(formatStorage(1300000000), '1.3 GB');
    });

    testWidgets('the card shows what was measured, and Clear cache measures again',
        (tester) async {
      var measured = 0;
      StorageMeter.debugMeasure = () async => StorageUsage(
          downloads: 412000000, images: 0, other: ++measured == 1 ? 23000000 : 0);
      await pump(tester, screen(SettingsPageId.storage),
          size: const Size(412, 915));
      expect(find.text('435 MB'), findsOneWidget);
      expect(find.text('23 MB'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('setting_data.cache')));
      await settle(tester);
      expect(find.text(kClearCacheDeleted), findsOneWidget);
      expect(find.text(kClearCacheKept), findsOneWidget);
      expect(measured, 1, reason: 'asking deletes nothing');

      await tester.tap(find.widgetWithText(FilledButton, 'Clear cache'));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)));
      await settle(tester);
      expect(measured, 2);
      expect(find.text('412 MB'), findsWidgets);
      expect(find.text('Cache cleared'), findsOneWidget);
    });
  });
}
