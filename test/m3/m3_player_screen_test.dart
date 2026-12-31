import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_connected_group.dart';
import 'package:music_streaming_app/m3/components/m3_play_pause.dart';
import 'package:music_streaming_app/m3/components/m3_volume_slider.dart';
import 'package:music_streaming_app/m3/components/m3_wavy_seek_bar.dart';
import 'package:music_streaming_app/m3/player/m3_album_scope.dart';
import 'package:music_streaming_app/m3/player/m3_flight.dart';
import 'package:music_streaming_app/m3/player/m3_lyrics_view.dart';
import 'package:music_streaming_app/m3/player/m3_lyrics_controls.dart';
import 'package:music_streaming_app/m3/player/m3_player_screen.dart';
import 'package:music_streaming_app/m3/player/m3_queue_view.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/audio_output_service.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:music_streaming_app/services/screen_reader.dart';
import 'package:provider/provider.dart';

import 'host.dart';
import 'm3_host.dart' show frames;

Track _track(String id, String name) => Track(
      id: id,
      trackName: name,
      artistName: 'Tame Impala',
      albumName: 'Currents',
      previewUrl: '',
    );

class _Player extends MusicProvider {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast();
  final List<String> calls = [];

  Track track = _track('a', 'Let It Happen');
  bool playing = false;
  bool expanded = true;
  bool synced = true;
  int index = 1;
  PaletteGenerator? palette;

  @override
  Track? get currentTrack => track;
  @override
  int get currentIndex => index;
  @override
  bool get isPlaying => playing;
  @override
  bool get isLoadingTrack => false;
  @override
  bool get isPlayerExpanded => expanded;
  @override
  Duration get duration => const Duration(minutes: 4);
  @override
  Duration get position => const Duration(seconds: 10);
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration> get seekEvents => const Stream.empty();
  @override
  PaletteGenerator? get paletteGenerator => palette;
  @override
  String get queueSourceLabel => 'Road trip';
  @override
  bool isSongLiked(String trackId) => false;
  @override
  String? get lyricsTrackId => track.id;
  @override
  bool get hasSyncedLyrics => synced;
  @override
  List<LyricsEntry>? get currentLyrics => synced ? _lines : null;

  static final List<LyricsEntry> _lines = [
    LyricsEntry(timeMs: 0, endMs: 60000, text: 'it is always around me'),
  ];

  @override
  Future<void> pauseTrack() async => calls.add('pause');
  @override
  Future<void> resumeTrack() async => calls.add('resume');
  @override
  Future<void> skipToNext({bool byListener = true}) async => calls.add('next');
  @override
  Future<void> skipToPrevious() async => calls.add('previous');
  @override
  Future<void> seekTo(Duration position) async => calls.add('seek');

  void change() => notifyListeners();

  @override
  void dispose() {
    _positions.close();
    super.dispose();
  }
}

Future<_Player> _open(
  WidgetTester tester, {
  Size size = const Size(360, 640),
  double textScale = 1,
  bool rtl = false,
  bool reduced = false,
  _Player? player,
}) async {
  final provider = player ?? _Player();
  await pumpHost(
    tester,
    // Above the navigator the player is found in, as in the app.
    ChangeNotifierProvider<MusicProvider>.value(
      value: provider,
      child: ChangeNotifierProvider(
        create: (_) => AudioOutputService(),
        child: Navigator(
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (_, __, ___) =>
                M3AlbumScope(child: M3PlayerScreen(track: provider.track)),
          ),
        ),
      ),
    ),
    size: size,
    textScale: textScale,
    rtl: rtl,
    reduced: reduced,
  );
  await tester.pump();
  return provider;
}

/// The player's own navigator.
NavigatorState _navigator(WidgetTester tester) => Navigator.of(
    tester.element(find.byType(M3PlayerScreen, skipOffstage: false)));

const _labels = [
  'Minimize player',
  'More options',
  'Like',
  'Previous',
  'Next',
  'Shuffle',
  'Repeat off',
  'Sleep timer',
  'Output, This phone',
  'Lo-fi',
  'Animated cover',
];

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Label widths only mean something in the real face.
    final font = FontLoader('Google Sans Flex')
      ..addFont(rootBundle.load('assets/m3_fonts/GoogleSansFlex.ttf'));
    await font.load();
  });

  Finder labelled(String label) => find.bySemanticsLabel(label);

  for (final rtl in [false, true]) {
    testWidgets(
        'every row fits 360x640 at text 1.3, ${rtl ? 'right to left' : 'left to right'}',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester, textScale: 1.3, rtl: rtl);
      await frames(tester);
      expect(tester.takeException(), isNull);
      const page = Rect.fromLTWH(0, 0, 360, 640);
      for (final label in _labels) {
        expect(labelled(label), findsOneWidget, reason: label);
        final rect = tester.getRect(labelled(label));
        expect(page.expandToInclude(rect), page, reason: '$label $rect');
        expect(rect.shortestSide, greaterThanOrEqualTo(40), reason: label);
      }
      expect(find.byType(M3WavySeekBar), findsOneWidget);
      expect(find.byType(M3VolumeSlider), findsOneWidget);
      expect(labelled('it is always around me, open lyrics'), findsOneWidget);
      // The group drops to icons alone when its labels do not fit: an icon,
      // the label and the padding of each have to.
      var needed = 4.0;
      for (final label in ['Song', 'Lyrics', 'Up next']) {
        needed += tester.getSize(find.text(label)).width + 24 + 20 + 9;
      }
      final group = tester.getSize(find.byType(M3ConnectedGroup<M3PlayerView>));
      expect(needed, lessThanOrEqualTo(group.width));
      final cover =
          M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
      expect(cover.width, greaterThanOrEqualTo(140));
      semantics.dispose();
    });
  }

  for (final size in const [
    Size(360, 800),
    Size(412, 915),
    Size(800, 360),
    Size(640, 320),
  ]) {
    testWidgets('does not overflow at ${size.width}x${size.height}',
        (tester) async {
      await _open(tester, size: size, textScale: 1.3);
      await frames(tester);
      expect(tester.takeException(), isNull);
      final rect =
          M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
      expect((Offset.zero & size).overlaps(rect), isTrue);
    });
  }

  testWidgets('the transport calls the player', (tester) async {
    final semantics = tester.ensureSemantics();
    final player = await _open(tester);
    await tester.tap(find.byType(M3PlayPause));
    await tester.tap(labelled('Next'));
    await tester.tap(labelled('Previous'));
    expect(player.calls, ['resume', 'next', 'previous']);
    player
      ..calls.clear()
      ..playing = true
      ..change();
    await tester.pump();
    await tester.tap(find.byType(M3PlayPause));
    expect(player.calls, ['pause']);
    player
      ..playing = false
      ..change();
    await frames(tester);
    semantics.dispose();
  });

  testWidgets('a swipe on the cover skips, both ways', (tester) async {
    final player = await _open(tester);
    await frames(tester);
    final cover =
        M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
    await tester.dragFrom(cover.center, const Offset(-200, 0));
    await frames(tester);
    await tester.dragFrom(cover.center, const Offset(200, 0));
    await frames(tester);
    expect(player.calls, ['next', 'previous']);
  });

  testWidgets('the views open and back returns to the song', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);
    await frames(tester);
    final big =
        M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
    expect(_navigator(tester).canPop(), isFalse);

    await tester.tap(find.text('Lyrics'));
    await frames(tester);
    expect(find.byType(M3LyricsView), findsOneWidget);
    expect(_navigator(tester).canPop(), isTrue);
    final small =
        M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
    expect(small.width, closeTo(56, 1));
    expect(labelled('Back to song'), findsOneWidget);
    expect(labelled('Shuffle'), findsNothing);
    expect(labelled('Like'), findsOneWidget);

    await tester.tap(find.text('Up next'));
    await frames(tester);
    expect(find.byType(M3QueueView), findsOneWidget);
    // One step back from any view, not one per view.
    _navigator(tester).pop();
    await frames(tester);
    expect(_navigator(tester).canPop(), isFalse);
    expect(labelled('Shuffle'), findsOneWidget);
    expect(M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover),
        rectMoreOrLessEquals(big, epsilon: 1));
    // Both were kept.
    expect(find.byType(M3LyricsView, skipOffstage: false), findsOneWidget);
    expect(find.byType(M3QueueView, skipOffstage: false), findsOneWidget);

    await tester.tap(find.text('Lyrics'));
    await frames(tester);
    await tester.tap(labelled('Back to song'));
    await frames(tester);
    expect(_navigator(tester).canPop(), isFalse);
    semantics.dispose();
  });

  testWidgets('words and queue take turns, clear of the travelling cover',
      (tester) async {
    await _open(tester);
    await frames(tester);
    double shown(Type view) {
      final found = find.byType(view, skipOffstage: false);
      if (found.evaluate().isEmpty) return 0;
      return tester
          .widget<Opacity>(find
              .ancestor(
                  of: found,
                  matching: find.byType(Opacity, skipOffstage: false))
              .first)
          .opacity;
    }

    double cover() => M3Flight.instance
        .rect(M3FlightEnd.player, M3FlightPart.cover)!
        .width;
    final big = cover();
    Future<void> watch(String tab) async {
      await tester.tap(find.text(tab));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final words = shown(M3LyricsView), queue = shown(M3QueueView);
        expect(words == 0 || queue == 0, isTrue, reason: '$tab, frame $i');
        if (cover() > big * .7) expect(words + queue, 0, reason: '$tab $i');
      }
    }

    await watch('Lyrics');
    expect(shown(M3LyricsView), 1);
    await watch('Up next');
    expect(shown(M3QueueView), 1);
    await watch('Lyrics');
    await watch('Song');
    expect(shown(M3LyricsView), 0);
  });

  testWidgets('the cover keeps its size when the words of a song arrive',
      (tester) async {
    final player = await _open(tester,
        size: const Size(360, 800), player: _Player()..synced = false);
    await frames(tester);
    final before =
        M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
    expect(find.text('it is always around me'), findsNothing);
    player
      ..synced = true
      ..change();
    await frames(tester);
    expect(find.text('it is always around me'), findsOneWidget);
    expect(M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover),
        before);
  });

  testWidgets('words that arrive behind another view show the right line',
      (tester) async {
    final player = await _open(tester,
        size: const Size(360, 800), player: _Player()..synced = false);
    await tester.tap(find.text('Up next'));
    await frames(tester);
    player
      ..synced = true
      ..change();
    await tester.pump();
    expect(find.text('Lyrics start soon', skipOffstage: false), findsNothing);
  });

  testWidgets('a turn back midway carries on from where it was',
      (tester) async {
    await _open(tester);
    await frames(tester);
    final big =
        M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
    await tester.tap(find.text('Lyrics'));
    await frames(tester, 8);
    final midway =
        M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
    expect(midway.width, inExclusiveRange(60, big.width - 1));
    _navigator(tester).pop();
    await tester.pump(const Duration(milliseconds: 8));
    final next =
        M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
    expect((next.center - midway.center).distance, lessThan(30));
    await frames(tester);
    expect(M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover),
        rectMoreOrLessEquals(big, epsilon: 1));
  });

  testWidgets('on its way closed it keeps its view, in case it is turned round',
      (tester) async {
    final player = await _open(tester);
    await tester.tap(find.text('Up next'));
    await frames(tester);
    player
      ..expanded = false
      ..change();
    await tester.pump();
    await tester.pump();
    expect(_navigator(tester).canPop(), isTrue);
    expect(M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!.width,
        closeTo(56, 1));
  });

  testWidgets('a new song brings its names and colours', (tester) async {
    final player = _Player()
      ..palette = PaletteGenerator.fromColors(
          [PaletteColor(const Color(0xffb00020), 100)]);
    await _open(tester, player: player);
    await frames(tester);
    ColorScheme scheme() =>
        Theme.of(tester.element(find.byType(M3PlayPause))).colorScheme;
    final red = scheme().primary;
    expect(find.text('Let It Happen'), findsOneWidget);

    player
      ..track = _track('b', 'Nangs')
      ..index = 2
      ..palette = PaletteGenerator.fromColors(
          [PaletteColor(const Color(0xff0050b0), 100)])
      ..change();
    await frames(tester);
    expect(find.text('Nangs'), findsOneWidget);
    expect(find.text('Let It Happen'), findsNothing);
    expect(scheme().primary, isNot(red));
  });

  testWidgets('paused on the song, nothing asks for a frame', (tester) async {
    await _open(tester);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    // And after a trip to the words and back.
    await tester.tap(find.text('Lyrics'));
    await tester.pumpAndSettle();
    _navigator(tester).pop();
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the controls step away from the words, and come back',
      (tester) async {
    final player = _Player()..playing = true;
    await _open(tester, player: player);
    await tester.tap(find.text('Lyrics'));
    await frames(tester);
    final shown = tester.getRect(find.byType(M3PlayPause));

    await tester.pump(const Duration(seconds: 5));
    await frames(tester);
    expect(tester.getRect(find.byType(M3PlayPause)).top,
        greaterThan(shown.top + 50));
    double tools() => tester
        .widget<Opacity>(find
            .ancestor(
                of: find.byType(M3LyricsControls),
                matching: find.byType(Opacity))
            .first)
        .opacity;
    expect(tools(), 0);

    await tester.tapAt(const Offset(180, 300));
    await frames(tester);
    expect(tester.getRect(find.byType(M3PlayPause)).top,
        moreOrLessEquals(shown.top, epsilon: 1));

    // Never while paused.
    player
      ..playing = false
      ..change();
    await tester.pump(const Duration(seconds: 6));
    await frames(tester);
    expect(tester.getRect(find.byType(M3PlayPause)).top,
        moreOrLessEquals(shown.top, epsilon: 1));
  });

  testWidgets('a screen reader keeps the controls; other services do not',
      (tester) async {
    ScreenReader.instance.debugSet(false);
    addTearDown(() => ScreenReader.instance.debugSet(null));
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final player = _Player()..playing = true;
    await _open(tester, player: player);
    await tester.tap(find.text('Lyrics'));
    await frames(tester);
    final shown = tester.getRect(find.byType(M3PlayPause)).top;
    await tester.pump(const Duration(seconds: 5));
    await frames(tester);
    expect(tester.getRect(find.byType(M3PlayPause)).top, greaterThan(shown + 50));

    ScreenReader.instance.debugSet(true);
    await frames(tester);
    expect(tester.getRect(find.byType(M3PlayPause)).top,
        moreOrLessEquals(shown, epsilon: 1));
    await tester.pump(const Duration(seconds: 6));
    await frames(tester);
    expect(tester.getRect(find.byType(M3PlayPause)).top,
        moreOrLessEquals(shown, epsilon: 1));
  });

  testWidgets('reduced motion changes views at once', (tester) async {
    await _open(tester, reduced: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lyrics'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!.width,
        closeTo(56, 1));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final (size, rtl) in const [
    (Size(360, 800), false),
    (Size(800, 360), false),
    (Size(800, 360), true),
  ]) {
    testWidgets(
        'one set of controls is seen moving to the small deck, '
        '${size.width}x${size.height}${rtl ? ', right to left' : ''}',
        (tester) async {
      await _open(tester, size: size, rtl: rtl);
      await frames(tester);
      await tester.tap(find.byIcon(Icons.lyrics_rounded));
      final play = find.byType(M3PlayPause, skipOffstage: false);
      final seek = find.byType(M3WavySeekBar, skipOffstage: false);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 32));
        if (play.evaluate().length < 2) continue;
        final a = tester.getRect(play.first), b = tester.getRect(play.last);
        expect((a.center - b.center).distance, lessThan(1));
        expect(a.height, closeTo(b.height, 1));
        final c = tester.getRect(seek.first), d = tester.getRect(seek.last);
        expect((c.center - d.center).distance, lessThan(1));
        for (final icon in [
          Icons.skip_previous_rounded,
          Icons.skip_next_rounded
        ]) {
          final side = find.byIcon(icon, skipOffstage: false);
          expect(
              (tester.getCenter(side.first) - tester.getCenter(side.last))
                  .distance,
              lessThan(1));
        }
      }
      await tester.pumpAndSettle();
    });
  }
}
