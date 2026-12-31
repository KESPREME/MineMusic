import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/providers/mini_player_visibility.dart';
import 'package:music_streaming_app/widgets/settings/items/appearance_items.dart'
    show kMiniPlayerChoices;
import 'package:music_streaming_app/providers/lyrics_hiding.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_setting_mapping.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_setting_rows.dart';
import 'package:music_streaming_app/m3/pages/settings/m3_settings_page.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/settings/settings_registry.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/storage_usage.dart';
import 'package:music_streaming_app/theme/app_font.dart';
import 'package:music_streaming_app/widgets/settings/storage_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;
import 'm3_screens_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockMusicProvider music;
  late ThemeProvider theme;

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues(<String, Object>{});
    music = MockMusicProvider();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues(
        {'app_theme_mode': AppThemeMode.materialYou.index});
    AppFont.debugReset();
    StorageMeter.instance.debugReset();
    StorageMeter.debugMeasure = () async => const StorageUsage(
        downloads: 412000000, images: 86000000, other: 23000000);
    theme = ThemeProvider();
    await theme.initialize();
  });
  tearDown(() => StorageMeter.debugMeasure = null);

  Finder anchor(String id) => find.byWidgetPredicate(
      (w) => w is M3SettingAnchor && w.id == id);

  Future<void> pump(WidgetTester tester, Widget home,
          {Size size = const Size(412, 4000),
          double textScale = 1,
          bool rtl = false}) =>
      pumpScreen(tester, home,
          size: size,
          textScale: textScale,
          rtl: rtl,
          providers: [
            ChangeNotifierProvider<MusicProvider>.value(value: music),
            ChangeNotifierProvider<ThemeProvider>.value(value: theme),
            ChangeNotifierProvider<AuthService>.value(value: AuthService()),
            ChangeNotifierProvider<AccentController>(
                create: (_) => AccentController()),
          ]);

  test('every registry setting has a Material row or is left out on purpose',
      () {
    final ids = {for (final item in settingsRegistry) item.id};
    final rows = kM3SettingRows.keys.toSet();
    expect(ids.difference(rows.union(kM3NotOffered)), isEmpty);
    expect(rows.union(kM3NotOffered).difference(ids), isEmpty);
    expect(rows.intersection(kM3NotOffered), isEmpty);
  });

  testWidgets('root shows account, shortcuts and every page', (tester) async {
    await pump(tester, const M3SettingsPage());
    expect(anchor('account'), findsOneWidget);
    expect(anchor('quick.eq'), findsOneWidget);
    for (final page in SettingsPageId.values) {
      if (page == SettingsPageId.root) continue;
      expect(find.byKey(ValueKey('page_${page.name}')), findsWidgets,
          reason: page.name);
    }
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final page in SettingsPageId.values) {
    if (page == SettingsPageId.root) continue;
    testWidgets('${page.name} fits a small phone with large text, mirrored',
        (tester) async {
      await pump(tester, M3SettingsSubPage(page: page),
          size: const Size(360, 640), textScale: 1.3, rtl: true);
      expect(tester.takeException(), isNull);
      expect(find.text(page.title), findsWidgets);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('a page draws the rows the registry puts on it', (tester) async {
    await pump(tester, const M3SettingsSubPage(page: SettingsPageId.appearance));
    expect(anchor('prefs.theme'), findsOneWidget);
    expect(anchor('prefs.m3mode'), findsOneWidget);
    expect(anchor('prefs.glass'), findsNothing);
    expect(anchor('prefs.amoled'), findsNothing);
  });

  testWidgets('search shows the setting, and a row that leads goes to its page',
      (tester) async {
    await pump(tester, const M3SettingsPage());
    await tester.enterText(find.byType(EditableText), 'font');
    await settle(tester);
    expect(anchor('prefs.font'), findsOneWidget);
    expect(find.byKey(const ValueKey('page_appearance')), findsNothing);

    await tester.tap(find.bySemanticsLabel(RegExp('^Open ')).first);
    await settle(tester);
    expect(find.byType(M3SettingsSubPage), findsOneWidget);
    expect(anchor('prefs.font'), findsOneWidget);
  });

  testWidgets('a search with no match says so', (tester) async {
    await pump(tester, const M3SettingsPage());
    await tester.enterText(find.byType(EditableText), 'zzzzqq');
    await settle(tester);
    expect(find.textContaining('No settings match'), findsOneWidget);
  });

  testWidgets('the lyrics hiding rows change what the player reads',
      (tester) async {
    LyricsHiding.instance.debugReset();
    addTearDown(LyricsHiding.instance.debugReset);
    await pump(tester, const M3SettingsSubPage(page: SettingsPageId.lyrics));
    await tester.tap(find.text('Hide controls while scrolling'));
    await tester.pumpAndSettle();
    expect(LyricsHiding.instance.onScroll, isFalse);
    for (final (label, seconds) in [('30 s', 30), ('Off', 0), ('3 s', 3)]) {
      await tester.tap(find.descendant(
          of: anchor('lyrics.hideAfter'), matching: find.text(label)));
      await tester.pumpAndSettle();
      expect(LyricsHiding.instance.seconds, seconds);
    }
  });

  testWidgets('the Mini player row changes what the bar goes by',
      (tester) async {
    MiniPlayerVisibility.instance.debugReset();
    addTearDown(MiniPlayerVisibility.instance.debugReset);
    await pump(
        tester, const M3SettingsSubPage(page: SettingsPageId.appearance));
    for (final (mode, label) in kMiniPlayerChoices.reversed) {
      final choice = find.descendant(
          of: anchor('prefs.miniPlayer'), matching: find.text(label));
      // The group scrolls sideways where the three do not fit.
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(MiniPlayerVisibility.instance.mode, mode);
    }
  });

  testWidgets('theme mode changes what is saved', (tester) async {
    await pump(tester, const M3SettingsSubPage(page: SettingsPageId.appearance));
    await tester.tap(find.descendant(
        of: anchor('prefs.m3mode'),
        matching: find.text('Black')));
    await settle(tester);
    expect(theme.m3Appearance, M3Appearance.black);
  });
}
