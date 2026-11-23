import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/explore/explore_feed_card.dart';
import 'package:music_streaming_app/presentation/explore/explore_top_pill.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/account_screen.dart';
import 'package:music_streaming_app/screens/account_switcher_sheet.dart';
import 'package:music_streaming_app/services/auth_service.dart';
import 'package:music_streaming_app/services/explore/explore_engine.dart';
import 'package:music_streaming_app/services/explore/explore_palette.dart';
import 'package:music_streaming_app/services/recommendation/candidate.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/glass_options_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'muzo_enhancements_test.dart' show MockMusicProvider;
import 'support/motion_sampling.dart';

/// INVARIANT 16 again, for the screens whose state changes need a provider, a
/// session or a track to be reached. See state_change_motion_test.dart.

Track _track({String id = 'trk1'}) => Track(
      id: id,
      trackName: 'Borderline',
      artistName: 'Tame Impala',
      albumName: 'Currents',
      previewUrl: '',
      source: 'youtube',
    );

/// A provider whose like state flips when the star is pressed, and which does
/// not reach the audio engine when a tile is pressed.
class _SheetProvider extends MockMusicProvider {
  _SheetProvider() : super(initialTrack: _track());

  bool liked = false;

  @override
  bool isSongLiked(String trackId) => liked;

  @override
  void toggleLike(Track track) {
    liked = !liked;
    notifyListeners();
  }

  @override
  void playNext(Track track) {}

  @override
  void addToQueue(Track track) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('Explore top pill', () {
    Widget pill() => MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ExploreTopPill(
                track: _track(),
                isPlaying: false,
                isLiked: false,
                accent: Colors.orange,
                onTogglePlay: () {},
                onToggleLike: () {},
                onOpenPlayer: () {},
                onOpenArtist: () {},
                onRefreshFeed: () {},
                onAddToPlaylist: () {},
              ),
            ),
          ),
        );

    double Function() menuScale(WidgetTester tester) => () => tester
        .widget<ScaleTransition>(find
            .ancestor(
                of: find.byKey(const ValueKey('top_menu_open')),
                matching: find.byType(ScaleTransition))
            .first)
        .scale
        .value;

    double Function() moreTurns(WidgetTester tester) => () => tester
        .widget<RotationTransition>(find
            .ancestor(
                of: find.byIcon(Icons.more_horiz_rounded),
                matching: find.byType(RotationTransition))
            .first)
        .turns
        .value;

    testWidgets('the menu opens to full size without passing it, and the dots turn a quarter',
        (tester) async {
      // The menu's rows overflow by a few px under the test font; that is a
      // layout matter, not what is measured here.
      final previous = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('overflowed by')) return;
        previous?.call(details);
      };
      addTearDown(() => FlutterError.onError = previous);
      await tester.pumpWidget(pill());
      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.pump();

      final scale = menuScale(tester);
      final turns = moreTurns(tester);
      final menu = <double>[scale()];
      final dots = <double>[turns()];
      var elapsed = Duration.zero;
      while (elapsed < const Duration(milliseconds: 280)) {
        await tester.pump(const Duration(milliseconds: 8));
        elapsed += const Duration(milliseconds: 8);
        menu.add(scale());
        dots.add(turns());
      }
      // 240 ms for the rotation, 280 ms for the menu: both are done by now.
      expectMonotonic(menu, from: 0, to: 1);
      expect(dots.first, 0);
      expect(dots.last, closeTo(0.25, 1e-6));
      expect(dots.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(0.25 + 1e-6),
          reason: 'the three dots turned past a quarter and came back');
    });
  });

  group('Song options sheet', () {
    late _SheetProvider provider;

    Future<void> mount(WidgetTester tester) async {
      provider = _SheetProvider();
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider<MusicProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: GlassTheme.build(AccentColors.peach),
            home: Scaffold(
              body: GlassOptionsSheet(
                track: _track(),
                accentColor: const Color(0xFFE89838),
                dominantColor: const Color(0xFF5A3A20),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // The sheet's own entrance.
      await tester.pump(const Duration(milliseconds: 700));
    }

    testWidgets('KEPT: the like star pops once, by a small amount, and settles',
        (tester) async {
      await mount(tester);
      await tester.tap(find.bySemanticsLabel('Like'));
      await tester.pump();

      double starScale() => tester
          .widget<ScaleTransition>(find
              .ancestor(
                  of: find.byIcon(Icons.star_rounded),
                  matching: find.byType(ScaleTransition))
              .first)
          .scale
          .value;
      final s = await sampleOver(
          tester, const Duration(milliseconds: 280), starScale);
      // easeOutBack peaks at about 8.7% past the target.
      expectSingleSmallOvershoot(s, from: 0, to: 1, maxFraction: 0.09);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the done-check on a tile scales in without passing full size',
        (tester) async {
      await mount(tester);
      await tester.tap(find.text('Add to queue'));
      await tester.pump();

      double checkScale() => tester
          .widget<ScaleTransition>(find
              .ancestor(
                  of: find.byKey(const ValueKey('done')),
                  matching: find.byType(ScaleTransition))
              .first)
          .scale
          .value;
      final s = await sampleOver(
          tester, const Duration(milliseconds: 220), checkScale);
      expectMonotonic(s, from: 0, to: 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Explore feed card play button', () {
    Widget card({required bool playing}) => MaterialApp(
          home: Scaffold(
            body: ExploreFeedCard(
              item: ExploreItem(
                track: _track(),
                reason: CandidateReason.regionalTrending,
                score: 1,
                source: 'chart_regional',
              ),
              palette: ExplorePalette.neutral,
              isCurrentTrack: true,
              isPlaying: playing,
              isLiked: false,
              embedded: true,
              onTogglePlay: () {},
              onOpenPlayer: () {},
              onOpenArtist: () {},
              onToggleLike: () {},
              onMore: () {},
            ),
          ),
        );

    double playScale(WidgetTester tester) => tester
        .widget<ScaleTransition>(find
            .ancestor(
                of: find.byType(ClipOval).first,
                matching: find.byType(ScaleTransition))
            .first)
        .scale
        .value;

    testWidgets('the play button returns to full size on pause without passing it',
        (tester) async {
      await tester.pumpWidget(card(playing: true));
      await tester.pumpWidget(card(playing: false));
      await tester.pump();
      final s = await sampleOver(tester, const Duration(milliseconds: 240),
          () => playScale(tester));
      expectMonotonic(s, from: 0.8, to: 1.0);
    });

    testWidgets('and shrinks on play without passing 0.8', (tester) async {
      await tester.pumpWidget(card(playing: false));
      await tester.pumpWidget(card(playing: true));
      await tester.pump();
      final s = await sampleOver(tester, const Duration(milliseconds: 240),
          () => playScale(tester));
      expectMonotonic(s, from: 1.0, to: 0.8);
    });
  });

  group('Accounts', () {
    const accountsKey = 'youtube_account_sessions_v2';

    Map<String, dynamic> account(String id, String name,
            {List<Map<String, dynamic>> profiles = const [],
            String? activeProfileId}) =>
        {
          'id': id,
          'name': name,
          'email': '$id@example.com',
          'cookies': [
            {'name': 'SSID', 'value': 'ssid_$id'},
            {'name': 'SAPISID', 'value': 'sapisid_$id'},
          ],
          'profiles': profiles,
          if (activeProfileId != null) 'activeProfileId': activeProfileId,
        };

    Future<AuthService> signIn(
        WidgetTester tester, List<Map<String, dynamic>> accounts) async {
      late AuthService auth;
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues(
            {accountsKey: jsonEncode(accounts)});
        auth = AuthService();
        auth.debugResetRestoreFlag();
        await auth.init();
      });
      return auth;
    }

    Widget host(AuthService auth, Widget home) =>
        ChangeNotifierProvider<AuthService>.value(
          value: auth,
          child: MaterialApp(
            theme: GlassTheme.build(AccentColors.peach),
            home: home,
          ),
        );

    /// The share of the move a curve has done, sampled over its whole run.
    ///
    /// The account screen rebuilds its list under a new key whenever the active
    /// identity changes, so its check marks and avatar are built at their final
    /// state and never run the implicit animation: it cannot be watched frame by
    /// frame. The curve they are built with is what would run, so it is sampled
    /// directly. Overshoot here is dormant, not absent.
    void expectNoOvershoot(Curve curve) => expectMonotonic(
        [for (var i = 0; i <= 40; i++) curve.transform(i / 40)],
        from: 0, to: 1);

    testWidgets('the stagger entrance settles into place without passing it',
        (tester) async {
      final auth = await signIn(tester, [account('acct_a', 'Ada')]);
      await tester.pumpWidget(host(auth, const AccountScreen()));
      await tester.pump();

      // The entrance of the first card: a slide of 14 dp (translate) and a
      // scale 0.96 -> 1, both on one tween.
      final card = find.byType(TweenAnimationBuilder<double>).first;
      final transforms =
          find.descendant(of: card, matching: find.byType(Transform));
      double dy() =>
          tester.widget<Transform>(transforms.at(0)).transform.storage[13];
      double scale() =>
          tester.widget<Transform>(transforms.at(1)).transform.storage[0];

      final slide = <double>[dy()];
      final grow = <double>[scale()];
      var elapsed = Duration.zero;
      while (elapsed < const Duration(milliseconds: 220)) {
        await tester.pump(const Duration(milliseconds: 8));
        elapsed += const Duration(milliseconds: 8);
        slide.add(dy());
        grow.add(scale());
      }
      expectMonotonic(slide, from: 14, to: 0, eps: 1e-4);
      expectMonotonic(grow, from: 0.96, to: 1.0, eps: 1e-4);
    });

    testWidgets('the active-account check, the channel check and the avatar are built without overshoot',
        (tester) async {
      final auth = await signIn(tester, [
        account('acct_a', 'Ada', profiles: [
          {'id': 'page_UC1', 'name': 'Personal'},
          {'id': 'page_UC2', 'name': 'Brand', 'pageId': 'UC2'},
        ], activeProfileId: 'page_UC1'),
      ]);
      await tester.pumpWidget(host(auth, const AccountScreen()));
      await tester.pump(const Duration(milliseconds: 600));

      final checks = tester
          .widgetList<AnimatedScale>(find.ancestor(
              of: find.byIcon(Icons.check_circle_rounded),
              matching: find.byType(AnimatedScale)))
          .toList();
      // One for the account (220 ms) and two for its channels (140 ms).
      expect(checks, hasLength(3));
      expect(checks[0].duration, const Duration(milliseconds: 220));
      expectNoOvershoot(checks[0].curve);
      expect(checks[1].duration, const Duration(milliseconds: 140));
      expectNoOvershoot(checks[1].curve);
      expect(checks[2].duration, const Duration(milliseconds: 140));
      expectNoOvershoot(checks[2].curve);

      final avatar = tester.widget<AnimatedContainer>(find
          .ancestor(of: find.text('A'), matching: find.byType(AnimatedContainer))
          .first);
      expect(avatar.duration, const Duration(milliseconds: 220));
      expectNoOvershoot(avatar.curve);
    });

    testWidgets('the switcher sheet check is built without overshoot',
        (tester) async {
      final auth = await signIn(tester, [account('acct_a', 'Ada')]);
      await tester.pumpWidget(host(auth, const Scaffold(body: AccountSwitcherSheet())));
      await tester.pump();

      final check = tester.widget<AnimatedScale>(find.ancestor(
          of: find.byIcon(Icons.check_rounded),
          matching: find.byType(AnimatedScale)));
      expect(check.duration, const Duration(milliseconds: 220));
      expectNoOvershoot(check.curve);
    });
  });
}

