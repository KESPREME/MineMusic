import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_fold.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
import 'package:music_streaming_app/m3/components/m3_nav_bar.dart';
import 'package:music_streaming_app/m3/player/m3_flight.dart';
import 'package:music_streaming_app/m3/player/m3_mini_bar.dart';
import 'package:music_streaming_app/m3/player/m3_player_flight.dart';
import 'package:music_streaming_app/m3/player/m3_player_screen.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/widgets/global_music_overlay.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;

const _page = Size(360, 760);
const _from = Rect.fromLTWH(8, 600, 344, 72);
const _mini = Rect.fromLTWH(16, 608, 48, 48);
const _open = Rect.fromLTWH(24, 80, 312, 312);

M3FlightFrame _at(double t) => M3FlightFrame.at(t,
    from: _from, page: _page, miniCover: _mini, openCover: _open);

final _strip = find.byType(M3MiniBar);

double get _top =>
    M3Flight.instance.rect(M3FlightEnd.mini, M3FlightPart.strip)!.top;

double _progress(WidgetTester tester) =>
    tester.widget<M3PlayerFlight>(find.byType(M3PlayerFlight)).t;

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel(
                'dev.fluttercommunity.plus/connectivity_status'),
            (call) async => null);
  });

  group('the way', () {
    test('starts on the strip and ends on the page', () {
      final start = _at(0), end = _at(1);
      expect(start.container, _from);
      expect(start.corner, 20);
      expect(start.cover, _mini);
      expect((start.veil, start.strip), (1, 1));
      expect(end.container, Offset.zero & _page);
      expect(end.corner, 0);
      expect(end.cover, _open);
      expect((end.veil, end.strip), (0, 0));
    });

    test('has no jumps, and the cover stays inside the container', () {
      var last = _at(0);
      for (var i = 1; i <= 500; i++) {
        final now = _at(i / 500);
        expect((now.cover!.center - last.cover!.center).distance, lessThan(5));
        expect((now.container.top - last.container.top).abs(), lessThan(2));
        expect((now.veil - last.veil).abs(), lessThan(0.01));
        expect(now.cover!.left, greaterThanOrEqualTo(now.container.left));
        expect(now.cover!.top, greaterThanOrEqualTo(now.container.top));
        expect(
            now.cover!.bottom, lessThanOrEqualTo(now.container.bottom + .01));
        last = now;
      }
    });

    test('the strip and the page are never read at once', () {
      for (var i = 0; i <= 500; i++) {
        final now = _at(i / 500);
        expect(now.strip == 0 || now.veil == 1, isTrue, reason: '$i');
      }
    });

    test('the top bar shows only once the cover is below it', () {
      // A phone of 360 x 800 with a status bar of 24: the text ends at 67.
      for (var i = 0; i <= 500; i++) {
        final now = M3FlightFrame.at(i / 500,
            from: const Rect.fromLTRB(8, 597, 352, 672),
            page: const Size(360, 800),
            miniCover: const Rect.fromLTWH(16, 605, 48, 48),
            openCover: const Rect.fromLTRB(48, 86, 312, 350));
        if (now.veil < 1) {
          expect(now.cover!.top - now.container.top, greaterThan(67));
        }
      }
    });

    test('the names keep clear of the growing cover, either way round', () {
      expect(_at(0).aside, 0);
      final edge = _page.width;
      final mini = Rect.fromLTRB(
          edge - _mini.right, _mini.top, edge - _mini.left, _mini.bottom);
      for (var i = 0; i <= 25; i++) {
        final now = _at(i / 100);
        expect(_mini.right + now.aside,
            greaterThanOrEqualTo(now.cover!.right - .01));
        final other = M3FlightFrame.at(i / 100,
            from: _from, page: _page, miniCover: mini, openCover: _open);
        expect(mini.left + other.aside,
            lessThanOrEqualTo(other.cover!.left + .01));
      }
    });

    test('near the open end the cover moves with the finger', () {
      final moved = _at(0.97).cover!.top - _open.top;
      expect(moved, closeTo(_at(0.97).container.top, 2));
    });
  });

  group('in the app', () {
    Future<MusicProvider> mount(WidgetTester tester,
        {bool reduced = false}) async {
      SharedPreferences.setMockInitialValues({});
      tester.view
        ..physicalSize = _page
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduced);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final music = (await tester.runAsync(() async => MockMusicProvider(
              initialTrack: Track(
            id: 'one',
            trackName: 'Northern Lights',
            artistName: 'The Quiet Hours',
            albumName: 'Winter',
            previewUrl: '',
            albumArtUrl: '',
          ))))!;
      final themes = ThemeProvider();
      await tester.runAsync(() => themes.switchTheme(AppThemeMode.materialYou));
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: music),
          ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ],
        child: MaterialApp(
          theme: M3Theme.build(
              scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
              black: false),
          home: GlobalMusicOverlay(
            child: M3BottomStack(
              body: const SizedBox.expand(),
              mini: const M3MiniBar(),
              nav: M3NavBar(
                selectedIndex: 0,
                onSelected: (_) {},
                destinations: const [
                  M3NavDestination(
                      icon: Icons.home_outlined,
                      selectedIcon: Icons.home_rounded,
                      label: 'Home'),
                  M3NavDestination(
                      icon: Icons.explore_outlined,
                      selectedIcon: Icons.explore_rounded,
                      label: 'Explore'),
                ],
              ),
            ),
          ),
        ),
      ));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        music.dispose();
        themes.dispose();
      });
      await tester.pump(const Duration(milliseconds: 50));
      return music;
    }

    testWidgets('a tap opens it, back in the strip after closing',
        (tester) async {
      final music = await mount(tester);
      expect(find.byType(M3PlayerFlight), findsNothing);
      await tester.tap(find.text('Northern Lights'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_progress(tester), inExclusiveRange(0, 1));
      expect(M3Flight.instance.flying, isTrue);
      // The bar goes down with the foot of the growing page.
      final sink = M3Flight.instance.sink.value;
      expect(sink, greaterThan(0));
      expect(tester.getRect(find.byType(M3NavBar)).top, greaterThan(_page.height - 90 + sink));
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_progress(tester), 1);
      expect(M3Flight.instance.flying, isFalse);
      music.setPlayerExpanded(false);
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.byType(M3PlayerFlight), findsNothing);
      expect(M3Flight.instance.flying, isFalse);
      expect(M3Flight.instance.sink.value, 0);
      expect(_strip, findsOneWidget);
    });

    testWidgets('the edge stays under the finger, and lets go either way',
        (tester) async {
      final music = await mount(tester);
      final start = tester.getCenter(find.text('Northern Lights'));
      final finger = await tester.startGesture(start);
      await finger.moveBy(const Offset(0, -20));
      await finger.moveBy(const Offset(0, -200));
      await tester.pump();
      final at = _progress(tester);
      // The touch slop is not part of the pull.
      expect(at * _top, inInclusiveRange(198, 222));
      await finger.moveBy(const Offset(0, 100));
      await tester.pump();
      expect((at - _progress(tester)) * _top, closeTo(100, 0.5));
      // Held long enough to have no speed: it goes to the nearer end.
      await tester.pump(const Duration(milliseconds: 500));
      await finger.moveBy(Offset.zero);
      await finger.up();
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(music.isPlayerExpanded, isFalse);
      expect(find.byType(M3PlayerFlight), findsNothing);
    });

    Future<void> run(WidgetTester tester, [void Function()? each]) async {
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        each?.call();
      }
    }

    testWidgets('a pull taken all the way back leaves it ready for a tap',
        (tester) async {
      final music = await mount(tester);
      final finger = await tester
          .startGesture(tester.getCenter(find.text('Northern Lights')));
      await finger.moveBy(const Offset(0, -20));
      await finger.moveBy(const Offset(0, -100));
      await tester.pump();
      await finger.moveBy(const Offset(0, 300));
      await tester.pump(const Duration(milliseconds: 300));
      await finger.up();
      await run(tester);
      expect(find.byType(M3PlayerFlight), findsNothing);
      await tester.tap(find.text('Northern Lights'));
      await run(tester);
      expect(music.isPlayerExpanded, isTrue);
      expect(_progress(tester), 1);
    });

    testWidgets('pulled right down and held, it still answers the finger',
        (tester) async {
      final music = await mount(tester);
      music.setPlayerExpanded(true);
      await run(tester);
      final finger = await tester.startGesture(const Offset(180, 40));
      await finger.moveBy(const Offset(0, 30));
      await finger.moveBy(const Offset(0, 800));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(M3PlayerFlight), findsOneWidget);
      // The provider hears nothing until the finger is gone.
      expect(music.isPlayerExpanded, isTrue);
      await finger.moveBy(const Offset(0, 1));
      await tester.pump(const Duration(milliseconds: 300));
      await finger.up();
      await run(tester);
      expect(music.isPlayerExpanded, isFalse);
      expect(find.byType(M3PlayerFlight), findsNothing);
      music.setPlayerExpanded(true);
      await run(tester);
      expect(_progress(tester), 1);
    });

    testWidgets('a fling is not turned back by unrelated news', (tester) async {
      final music = await mount(tester);
      final finger = await tester
          .startGesture(tester.getCenter(find.text('Northern Lights')));
      for (var i = 1; i <= 6; i++) {
        await finger.moveBy(const Offset(0, -20),
            timeStamp: Duration(milliseconds: 8 * i));
      }
      await finger.up(timeStamp: const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 16));
      expect(_progress(tester), lessThan(0.5));
      music.setPlayerExpanded(music.isPlayerExpanded);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      music.notifyListeners();
      await run(tester);
      expect(_progress(tester), 1);
    });

    testWidgets('it closes once', (tester) async {
      final music = await mount(tester);
      music.setPlayerExpanded(true);
      await run(tester);
      music.setPlayerExpanded(false);
      var gone = false, back = false;
      await run(tester, () {
        final there = find.byType(M3PlayerFlight).evaluate().isNotEmpty;
        if (!there) gone = true;
        if (gone && there) back = true;
      });
      expect((gone, back), (true, false));
    });

    testWidgets('turned round midway it goes on from where it is',
        (tester) async {
      final music = await mount(tester);
      music.setPlayerExpanded(true);
      await tester.pump();
      var last = 0.0, biggest = 0.0;
      void step() {
        final flight = find.byType(M3PlayerFlight);
        final now = flight.evaluate().isEmpty ? 0.0 : _progress(tester);
        biggest = biggest > (now - last).abs() ? biggest : (now - last).abs();
        last = now;
      }

      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        step();
      }
      expect(last, inExclusiveRange(0.2, 1));
      music.setPlayerExpanded(false);
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        step();
      }
      expect(last, 0);
      expect(biggest, lessThan(0.16), reason: 'no frame jumps');
    });

    test('from the badge the cover never leaves its container', () {
      for (final (badge, page, open) in const [
        (Rect.fromLTWH(236, 700, 56, 56), Size(360, 792),
            Rect.fromLTWH(70, 84, 220, 220)),
        // A large tablet, whose cover outgrows the container's height.
        (Rect.fromLTWH(676, 1100, 56, 56), Size(800, 1200),
            Rect.fromLTWH(50, 90, 700, 700)),
      ]) {
        for (var i = 0; i <= 100; i++) {
        final now = M3FlightFrame.at(
          i / 100,
          fromCorner: 28,
          badge: true,
          from: badge,
          page: page,
          miniCover: badge.deflate(4),
          openCover: open,
        );
        final cover = now.cover!;
        expect(now.container.left, lessThanOrEqualTo(cover.left + .01));
        expect(now.container.right, greaterThanOrEqualTo(cover.right - .01));
        expect(now.container.top, lessThanOrEqualTo(cover.top + .01));
        expect(now.container.bottom, greaterThanOrEqualTo(cover.bottom - .01));
        if (i == 0) expect(now.container, badge);
        if (i == 100) expect(now.container, Offset.zero & page);
        // No words of the page while its edge would cut them (24 in).
        if (now.veil < 1) expect(now.container.width, greaterThan(page.width * .85));
        if (now.veil < .5) expect(now.container.left, lessThan(24));
        }
      }
    });

    testWidgets('folded, it grows from the badge and lands on it',
        (tester) async {
      final music = await mount(tester);
      M3Fold.maybeOf(tester.element(find.byType(M3NavBar)))!.t.jumpTo(1);
      await tester.pump();
      final badge = tester.getRect(find.byKey(M3MiniPlayer.ringKey));
      Rect strip() => M3MiniPlayer.margin.deflateRect(
          M3Flight.instance.rect(M3FlightEnd.mini, M3FlightPart.strip)!);
      expect(strip(), rectMoreOrLessEquals(badge, epsilon: .5));
      expect(
          M3Flight.instance
              .rect(M3FlightEnd.mini, M3FlightPart.cover)!
              .center,
          offsetMoreOrLessEquals(badge.center, epsilon: .5));

      await tester.tapAt(badge.center);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_progress(tester), inExclusiveRange(0, 1));
      expect(M3Flight.instance.flying, isTrue);
      await run(tester);
      expect(music.isPlayerExpanded, isTrue);
      music.setPlayerExpanded(false);
      await run(tester);
      expect(find.byType(M3PlayerFlight), findsNothing);
      expect(M3Flight.instance.flying, isFalse);
      expect(tester.getRect(find.byKey(M3MiniPlayer.ringKey)), badge);
    });

    testWidgets('without animations it fades in its place', (tester) async {
      final music = await mount(tester, reduced: true);
      music.setPlayerExpanded(true);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.byType(M3PlayerFlight), findsNothing);
        final page = find.byType(M3PlayerScreen);
        if (page.evaluate().isNotEmpty) {
          expect(tester.getTopLeft(page), Offset.zero);
        }
      }
      expect(find.byType(M3PlayerScreen), findsOneWidget);
      expect(music.isPlayerExpanded, isTrue);
    });
  });
}
