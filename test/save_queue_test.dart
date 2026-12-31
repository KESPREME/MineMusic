// "Save as playlist" in the queue of both themes: the song playing and what is
// up next, in order, without autoplay's suggestions.

import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/pages/detail/m3_own_playlist_page.dart';
import 'package:music_streaming_app/m3/player/m3_queue_view.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/presentation/playlists/queue_playlist.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/providers/theme_provider.dart';
import 'package:music_streaming_app/screens/queue_screen.dart';
import 'package:music_streaming_app/screens/user_playlist_detail_screen.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Track _song(String name) => Track(
      id: name,
      trackName: name,
      artistName: 'by $name',
      albumName: 'Album',
      previewUrl: '',
    );

/// The real queue and playlists; only playback fills the rest.
class _Music extends MusicProvider {
  _Music({
    List<String> picks = const ['A', 'B'],
    List<String> collection = const ['C'],
    this.named,
  }) {
    for (final name in picks) {
      super.addToQueue(_song(name));
    }
    coming = [for (final n in collection) _song(n)];
  }

  late final List<Track> coming;
  final String? named;
  bool expanded = true;

  @override
  Track? get currentTrack => _song('Now');
  @override
  bool get isPlaying => false;
  @override
  List<Track> get upcomingCollection => List.unmodifiable(coming);
  @override
  List<Track> get autoplayQueue => [_song('Suggested')];
  @override
  bool get autoplayEnabled => true;
  @override
  String? get collectionName => named;
  @override
  bool get isPlayerExpanded => expanded;
  @override
  void setPlayerExpanded(bool value) => expanded = value;
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _today() {
  final now = DateTime.now();
  return 'Queue, ${now.day} ${_months[now.month - 1]}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() => UserPlaylistDetailScreen.defaultUsePalette = false);

  final action = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == 'Save as playlist');

  test('a song both picked and further on in the list is counted once',
      () async {
    final music = _Music(picks: ['C', 'A'], collection: ['B', 'C']);
    addTearDown(music.dispose);
    expect([for (final t in queuePlaylistTracks(music)) t.id],
        ['Now', 'C', 'A', 'B']);
  });

  for (final materialYou in [false, true]) {
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
    }

    /// The queue over the shell's navigator, as the player has it.
    Future<_Music> show(
      WidgetTester tester, {
      _Music? music,
      Size size = const Size(400, 900),
      double textScale = 1,
      bool rtl = false,
    }) async {
      final provider = music ??
          (await tester.runAsync(() async => _Music()))!;
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      SharedPreferences.setMockInitialValues({
        'app_theme_mode': (materialYou
                ? AppThemeMode.materialYou
                : AppThemeMode.glassmorphism)
            .index,
      });
      final themes = ThemeProvider();
      await tester.runAsync(themes.initialize);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<MusicProvider>.value(value: provider),
          ChangeNotifierProvider<ThemeProvider>.value(value: themes),
        ],
        child: MaterialApp(
          theme: materialYou
              ? M3Theme.build(
                  scheme:
                      schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
                  black: false)
              : GlassTheme.build(AccentColors.peach),
          builder: (context, child) => Directionality(
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              child: child!),
          home: Stack(
            children: [
              Navigator(
                key: mainNavigatorKey,
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (_) => const SizedBox.expand()),
              ),
              Navigator(
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (context) => ListenableBuilder(
                    listenable: provider,
                    builder: (context, _) => Offstage(
                      offstage: !provider.isPlayerExpanded,
                      child: materialYou
                          ? const Scaffold(body: M3QueueView())
                          : const QueueScreen(),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ));
      await settle(tester);
      return provider;
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }

    String name(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField).first).controller!.text;

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Save'));
      await settle(tester);
    }

    group(materialYou ? 'Material You' : 'Glass', () {
      testWidgets('the song playing and what is up next are saved in order',
          (tester) async {
        final music = await show(tester);
        await tester.tap(action);
        await settle(tester);
        expect(name(tester), _today());
        await save(tester);
        final playlist = music.userPlaylists.single;
        expect(playlist.name, _today());
        expect([for (final t in playlist.tracks) t.id], ['Now', 'A', 'B', 'C']);
        expect(music.queue.length, 2, reason: 'the queue is as it was');

        // The toast opens it, on the shell's navigator, with the player down.
        await tester.tap(find.text('Open'));
        await settle(tester);
        expect(music.isPlayerExpanded, isFalse);
        expect(
            find.byType(materialYou
                ? M3OwnPlaylistPage
                : UserPlaylistDetailScreen),
            findsOneWidget);
        await close(tester);
      });

      testWidgets('a list with a name of its own gives it', (tester) async {
        final music = await show(tester,
            music: (await tester
                .runAsync(() async => _Music(named: 'Night drive')))!);
        await tester.tap(action);
        await settle(tester);
        expect(name(tester), 'Night drive');
        await save(tester);
        expect(music.userPlaylists.single.name, 'Night drive');
        await close(tester);
      });

      testWidgets('with nothing up next it cannot be pressed', (tester) async {
        final semantics = tester.ensureSemantics();
        await show(tester,
            music: (await tester.runAsync(
                () async => _Music(picks: [], collection: [])))!);
        expect(action, findsOneWidget);
        expect(
            tester
                .getSemantics(find.bySemanticsLabel('Save as playlist'))
                .flagsCollection
                .isEnabled,
            Tristate.isFalse);
        await tester.tap(action, warnIfMissed: false);
        await settle(tester);
        expect(find.byType(TextField), findsNothing);
        await close(tester);
        semantics.dispose();
      });

      testWidgets('two taps make one playlist', (tester) async {
        final music = await show(tester);
        final at = tester.getCenter(action);
        await tester.tapAt(at);
        await tester.tapAt(at);
        await settle(tester);
        expect(find.text('New playlist'), findsOneWidget);
        await tester.tap(find.text('Save'));
        await tester.tap(find.text('Save'), warnIfMissed: false);
        await settle(tester);
        expect(music.userPlaylists, hasLength(1));
        expect(find.byType(TextField), findsNothing);
        await close(tester);
      });

      testWidgets('it holds on a small phone, large text, right to left',
          (tester) async {
        await show(tester,
            size: const Size(360, 640), textScale: 1.3, rtl: true);
        expect(tester.takeException(), isNull);
        final target = tester.getSize(action);
        expect(target.width, greaterThanOrEqualTo(48));
        expect(target.height, greaterThanOrEqualTo(48));
        await close(tester);
      });
    });
  }
}
