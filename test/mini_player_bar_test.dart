// The mini player in the real shell, both themes: swiping it away, Undo, the
// Now playing button that stands in for it, and the gestures that still win.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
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
import 'package:music_streaming_app/widgets/player_dock.dart';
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

  int next = 0;
  int previous = 0;

  @override
  Future<void> skipToNext({bool byListener = true}) async => next++;
  @override
  Future<void> skipToPrevious() async => previous++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final bar = MiniPlayerVisibility.instance;
  late List<double> pulls;
  late List<double> pullEnds;

  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  setUp(() {
    bar.debugReset();
    ShellPageTracker.debugReset();
    ModalRouteTracker.debugReset();
    PlayerDock.instance.debugReset();
    pulls = [];
    pullEnds = [];
  });
  tearDown(bar.debugReset);

  for (final materialYou in [false, true]) {
    final theme = materialYou ? 'Material You' : 'Glass';

    Finder pill() => materialYou
        ? find.byType(M3MiniPlayer)
        : find.byKey(const ValueKey('mini_player_lens'));
    Finder button() => find.bySemanticsLabel('Now playing, Night Drive');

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
        ..physicalSize = const Size(400, 800)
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
      PlayerDock.instance.onPull = pulls.add;
      PlayerDock.instance.onPullEnd = pullEnds.add;
      return music;
    }

    group(theme, () {
      testWidgets('a short swipe down comes back', (tester) async {
        await show(tester);
        final rest = tester.getRect(pill());
        await tester.drag(pill(), const Offset(0, 32));
        await settle(tester);
        expect(bar.dismissed, isFalse);
        expect(tester.getRect(pill()).top, moreOrLessEquals(rest.top, epsilon: 0.01));
      });

      testWidgets('it follows the finger on the way', (tester) async {
        await show(tester);
        final rest = tester.getRect(pill());
        final finger = await tester.startGesture(rest.center);
        await finger.moveBy(const Offset(0, 20));
        await finger.moveBy(const Offset(0, 12));
        await tester.pump();
        expect(tester.getRect(pill()).top, greaterThan(rest.top));
        await finger.cancel();
        await settle(tester);
        expect(bar.dismissed, isFalse);
      });

      testWidgets('swiped down it is put away, and Undo brings it back',
          (tester) async {
        final semantics = tester.ensureSemantics();
        final music = await show(tester);
        expect(button(), findsNothing);
        await tester.drag(pill(), const Offset(0, 90));
        await settle(tester);
        expect(bar.dismissed, isTrue);
        expect(pill(), findsNothing);
        expect(button(), findsOneWidget);
        expect(find.text('Mini player hidden'), findsOneWidget);
        expect(music.isPlaying, isTrue);
        expect(pulls, isEmpty);

        // It can be read on what it stands on.
        double light(Color c) => c.computeLuminance() + .05;
        final undo = light(tester
            .renderObject<RenderParagraph>(find.text('Undo'))
            .text
            .style!
            .color!);
        final under = light(tester
            .widget<Material>(find
                .ancestor(
                    of: find.text('Mini player hidden'),
                    matching: find.byWidgetPredicate(
                        (w) => w is Material && w.color != null))
                .first)
            .color!);
        expect(undo > under ? undo / under : under / undo, greaterThan(4.5));

        await tester.tap(find.text('Undo'));
        await settle(tester);
        expect(pill(), findsOneWidget);
        expect(button(), findsNothing);
        semantics.dispose();
      });

      // Short of the distance, so only the speed can decide it.
      Future<void> flick(WidgetTester tester, Duration step) async {
        final finger = await tester.startGesture(tester.getCenter(pill()));
        for (var i = 1; i <= 5; i++) {
          await finger.moveBy(const Offset(0, 7), timeStamp: step * i);
        }
        await finger.up(timeStamp: step * 5);
        await settle(tester);
      }

      testWidgets('a fast short flick down puts it away', (tester) async {
        await show(tester);
        await flick(tester, const Duration(milliseconds: 5));
        expect(bar.dismissed, isTrue);
      });

      testWidgets('the same way slowly does not', (tester) async {
        await show(tester);
        await flick(tester, const Duration(milliseconds: 60));
        expect(bar.dismissed, isFalse);
      });

      testWidgets('the Now playing button brings it back and opens the player',
          (tester) async {
        final semantics = tester.ensureSemantics();
        final music = await show(tester);
        bar.dismiss();
        await settle(tester);
        expect(pill(), findsNothing);
        await tester.tap(button());
        await settle(tester);
        expect(bar.dismissed, isFalse);
        expect(music.isPlayerExpanded, isTrue);
        semantics.dispose();
      });

      testWidgets('set to Hidden, only the button is there', (tester) async {
        final semantics = tester.ensureSemantics();
        final music = await show(tester);
        await tester.runAsync(() => bar.setMode(MiniPlayerMode.hidden));
        await settle(tester);
        expect(pill(), findsNothing);
        expect(button(), findsOneWidget);
        await tester.tap(button());
        await settle(tester);
        expect(music.isPlayerExpanded, isTrue);
        expect(pill(), findsNothing, reason: 'the choice stands');
        semantics.dispose();
      });

      testWidgets('a swipe the system takes away does not put it away',
          (tester) async {
        await show(tester);
        final finger = await tester.startGesture(tester.getCenter(pill()));
        for (var i = 0; i < 6; i++) {
          await finger.moveBy(const Offset(0, 12));
          await tester.pump();
        }
        await finger.cancel();
        await tester.pump(const Duration(seconds: 1));
        expect(bar.dismissed, isFalse);
      });

      testWidgets('taken away under a pull up, it lets the player go',
          (tester) async {
        await show(tester);
        final finger = await tester.startGesture(tester.getCenter(pill()));
        for (var i = 0; i < 6; i++) {
          await finger.moveBy(const Offset(0, -12));
          await tester.pump();
        }
        expect(pullEnds, isEmpty);
        bar.dismiss();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(pill(), findsNothing);
        expect(pullEnds, [0]);
        await finger.up();
        await tester.pump();
        expect(pullEnds, [0]);
      });

      testWidgets('a pull up is still the player\'s', (tester) async {
        await show(tester);
        await tester.drag(pill(), const Offset(0, -120));
        await settle(tester);
        expect(pulls.where((dy) => dy < 0), isNotEmpty);
        expect(pullEnds, hasLength(1));
        expect(bar.dismissed, isFalse);
      });

      testWidgets('a swipe sideways still skips', (tester) async {
        final music = await show(tester);
        await tester.fling(pill(), const Offset(-160, 8), 1200);
        await settle(tester);
        expect(music.next, 1);
        await tester.fling(pill(), const Offset(160, 8), 1200);
        await settle(tester);
        expect(music.previous, 1);
        expect(bar.dismissed, isFalse);
      });
    });
  }
}
