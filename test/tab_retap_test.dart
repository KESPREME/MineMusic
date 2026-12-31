// A tap on the tab already shown: first it closes what is open over the tab,
// then it takes the page back to its top. It plays nothing and loads nothing.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_nav_bar.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/main.dart' show MainScreen;
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/home/home_view_mode.dart';
import 'package:music_streaming_app/providers/accent_controller.dart';
import 'package:music_streaming_app/providers/mini_player_visibility.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/themed_nav_bar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;

class _Music extends MockMusicProvider {
  _Music()
      : super(
          initialTrack: Track(
            id: 'vid00000001',
            trackName: 'Night Drive',
            artistName: 'Someone',
            albumName: 'Record',
            previewUrl: '',
          ),
          playing: true,
        );

  int played = 0;
  int refreshed = 0;

  @override
  Future<void> playTrack(
    Track track, {
    List<Track>? playlistTracks,
    bool setContext = false,
    bool clearQueue = false,
    bool prefetchMetadata = true,
    String? playlistId,
    bool byListener = true,
    bool recordHistory = true,
  }) async =>
      played++;

  @override
  Future<void> refreshHomeFeed() async => refreshed++;
}

const _icons = {
  'Home': [Icons.home_rounded, Icons.home_filled, Icons.home_outlined],
  'Library': [Icons.library_music_outlined, Icons.library_music_rounded],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  setUp(() {
    MiniPlayerVisibility.instance.debugReset();
    ShellPageTracker.debugReset();
    ModalRouteTracker.debugReset();
  });

  for (final materialYou in [false, true]) {
    final theme = materialYou ? 'Material You' : 'Glass';

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
    }

    Future<_Music> show(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        'app_theme_mode': (materialYou
                ? AppThemeMode.materialYou
                : AppThemeMode.glassmorphism)
            .index,
      });
      tester.view
        ..physicalSize = const Size(400, 520)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final music = _Music()
        ..setTestRecentlyPlayed([
          for (var i = 0; i < 12; i++)
            Track(
              id: 'recent${i.toString().padLeft(5, '0')}',
              trackName: 'Song $i',
              artistName: 'Someone',
              albumName: 'Record',
              previewUrl: '',
            ),
        ]);
      final themes = ThemeProvider();
      await tester.runAsync(themes.initialize);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: music),
          ChangeNotifierProvider<ThemeProvider>.value(value: themes),
          ChangeNotifierProvider<AuthService>.value(value: AuthService()),
          ChangeNotifierProvider(create: (_) => AccentController()),
          ChangeNotifierProvider(create: (_) => HomeViewModeStore()),
        ],
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          theme: materialYou
              ? M3Theme.build(
                  scheme:
                      schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
                  black: false)
              : GlassTheme.build(AccentColors.peach),
          home: const MainScreen(),
        ),
      ));
      await settle(tester);
      return music;
    }

    final bar = materialYou ? find.byType(M3NavBar) : find.byType(ThemedNavBar);

    /// Where a finger goes for a tab: on its icon, which stays on the bar
    /// when the labels go and the bar folds.
    Offset tab(WidgetTester tester, String name) => tester.getCenter(find
        .descendant(
            of: bar,
            matching: find.byWidgetPredicate(
                (w) => w is Icon && _icons[name]!.contains(w.icon)))
        .first);

    Future<void> tap(WidgetTester tester, String name) async {
      await tester.tapAt(tab(tester, name));
      await settle(tester);
    }

    /// The page's own vertical list, of the tab on screen.
    ScrollPosition page(WidgetTester tester) => tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .firstWhere((s) => s.position.axis == Axis.vertical)
        .position;

    Future<void> scrollDown(WidgetTester tester) async {
      await tester.dragFrom(const Offset(200, 260), const Offset(0, -240));
      await settle(tester);
    }

    group(theme, () {
      for (final name in ['Home', 'Library']) {
        testWidgets('$name goes back to its top, playing and loading nothing',
            (tester) async {
          final music = await show(tester);
          await tap(tester, name);
          await scrollDown(tester);
          final position = page(tester);
          expect(position.pixels, greaterThan(100));

          await tap(tester, name);
          expect(position.pixels, position.minScrollExtent);

          // At the top already: nothing at all.
          await tap(tester, name);
          expect(position.pixels, position.minScrollExtent);
          expect(music.played, 0);
          expect(music.refreshed, 0);
        });
      }

      testWidgets('pages open over the tab are closed first', (tester) async {
        await show(tester);
        await tap(tester, 'Library');
        await scrollDown(tester);
        final position = page(tester);
        final at = position.pixels;
        expect(at, greaterThan(100));

        mainNavigatorKey.currentState!.push(MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('a page'))));
        await settle(tester);
        await tap(tester, 'Library');
        expect(find.text('a page'), findsNothing);
        expect(position.pixels, at, reason: 'closing only');

        await tap(tester, 'Library');
        expect(position.pixels, position.minScrollExtent);
      });

      testWidgets('with less motion it is there at once', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        await show(tester);
        await tap(tester, 'Library');
        await scrollDown(tester);
        final position = page(tester);
        expect(position.pixels, greaterThan(100));

        await tester.tapAt(tab(tester, 'Library'));
        await tester.pump();
        expect(position.pixels, position.minScrollExtent);
      });

      testWidgets('a drag along the bar keeps the place, a tap does not',
          (tester) async {
        await show(tester);
        await tap(tester, 'Library');
        await scrollDown(tester);
        final position = page(tester);
        final at = position.pixels;

        // Held on the tab shown and drawn over to Home.
        final from = tab(tester, 'Library');
        final to = tab(tester, 'Home');
        final finger = await tester.startGesture(from);
        await tester.pump(const Duration(milliseconds: 200));
        for (var i = 1; i <= 10; i++) {
          await finger.moveTo(Offset.lerp(from, to, i / 10)!);
          await tester.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
        await settle(tester);
        expect(position.pixels, at);

        if (find.byType(M3NavBar).evaluate().isEmpty) {
          // The glass bar has gone over to Home.
          await tap(tester, 'Library');
        }
        expect(position.pixels, at);
        await tap(tester, 'Library');
        expect(position.pixels, position.minScrollExtent);
      });
    });
  }

  testWidgets('Material You: the tap unfolds the bar as well', (tester) async {
    SharedPreferences.setMockInitialValues(
        {'app_theme_mode': AppThemeMode.materialYou.index});
    tester.view
      ..physicalSize = const Size(400, 520)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final music = _Music();
    final themes = ThemeProvider();
    await tester.runAsync(themes.initialize);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<MusicProvider>.value(value: music),
        ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ChangeNotifierProvider<AuthService>.value(value: AuthService()),
        ChangeNotifierProvider(create: (_) => AccentController()),
        ChangeNotifierProvider(create: (_) => HomeViewModeStore()),
      ],
      child: MaterialApp(
        theme: M3Theme.build(
            scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
            black: false),
        home: const MainScreen(),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
    }

    await settle();
    final library = find.descendant(
        of: find.byType(M3NavBar),
        matching: find.byWidgetPredicate(
            (w) => w is Icon && _icons['Library']!.contains(w.icon)));
    await tester.tapAt(tester.getCenter(library));
    await settle();
    final full = tester.getRect(find.byType(M3NavBar)).top;
    await tester.dragFrom(const Offset(200, 260), const Offset(0, -240));
    await settle();
    expect(tester.getRect(find.byType(M3NavBar)).top, greaterThan(full));

    await tester.tapAt(tester.getCenter(library));
    // The bar is on its way up before the page has arrived.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await settle();
    expect(tester.getRect(find.byType(M3NavBar)).top, full);
  });
}
