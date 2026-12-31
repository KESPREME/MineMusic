import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/group_layout.dart';
import 'package:music_streaming_app/m3/components/m3_connected_group.dart';
import 'package:music_streaming_app/m3/components/m3_play_pause.dart';
import 'package:music_streaming_app/m3/components/m3_volume_slider.dart';
import 'package:music_streaming_app/m3/components/m3_wavy_seek_bar.dart';
import 'package:music_streaming_app/m3/player/m3_album_scope.dart';
import 'package:music_streaming_app/m3/player/m3_flight.dart';
import 'package:music_streaming_app/m3/player/m3_lyrics_view.dart';
import 'package:music_streaming_app/m3/player/m3_lyrics_controls.dart';
import 'package:music_streaming_app/m3/player/m3_player_layout.dart';
import 'package:music_streaming_app/m3/player/m3_player_screen.dart';
import 'package:music_streaming_app/m3/player/m3_player_deck.dart';
import 'package:music_streaming_app/m3/player/m3_queue_view.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/providers/lofi_controller.dart';
import 'package:music_streaming_app/providers/lyrics_hiding.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/audio_output_service.dart';
import 'package:palette_generator/palette_generator.dart';
import 'package:music_streaming_app/services/screen_reader.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'b1_harness.dart' show rrects;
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
  /// False for a restored song whose words were never asked for.
  bool asked = true;
  @override
  String? get lyricsTrackId => asked ? track.id : null;
  @override
  bool get hasSyncedLyrics => asked && synced;
  @override
  List<LyricsEntry>? get currentLyrics => asked && synced ? words : null;

  bool canvasOn = false;
  late final LofiController lofiController =
      LofiController(onChanged: (_) => notifyListeners());
  @override
  LofiController get lofi => lofiController;
  @override
  bool get isLofiEnabled => lofiController.enabled;
  @override
  bool get animatedCanvasEnabled => canvasOn;

  /// One line, or enough to scroll.
  List<LyricsEntry> words = _lines;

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
];

const _longTitle = 'The Less I Know the Better, Extended Version from the Sessions';
const _longLine = 'and every little thing you said keeps turning round in my head';

/// How much of [finder] can be seen, through every opacity above it.
double _alpha(Finder finder) {
  var alpha = 1.0;
  finder.evaluate().single.visitAncestorElements((element) {
    if (element.widget case final Opacity o) alpha *= o.opacity;
    return true;
  });
  return alpha;
}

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
      final player = _Player()..track = _track('long', _longTitle);
      await _open(tester, textScale: 1.3, rtl: rtl, player: player);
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

  group('buttons give way', () {
    /// The painted containers of the group around [inside].
    Finder groupOf(Finder inside) =>
        find.ancestor(of: inside, matching: find.byType(M3GroupLayout)).first;
    List<double> widths(WidgetTester tester, Finder group) =>
        [for (final r in rrects(tester, group)) r.width];

    Future<(List<double>, List<double>)> press(
      WidgetTester tester,
      Finder on,
    ) async {
      final group = groupOf(on);
      final rest = widths(tester, group);
      final box = tester.getRect(group);
      final gesture = await tester.startGesture(tester.getCenter(on));
      await frames(tester, 40);
      final held = widths(tester, group);
      expect(tester.getRect(group), box, reason: 'nothing is laid out again');
      await gesture.cancel();
      await frames(tester);
      return (rest, held);
    }

    testWidgets('previous, play and next are one group', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await frames(tester);
      final (rest, held) = await press(tester, find.byType(M3PlayPause));
      expect(rest, hasLength(3));
      // The big one asks for less, so that its neighbours keep their shape.
      expect(held[1], inInclusiveRange(rest[1] * 1.09, rest[1] * 1.11));
      expect(held[0], lessThan(rest[0] - 3));
      expect(held[2], lessThan(rest[2] - 3));
      final (_, side) = await press(tester, labelled('Next'));
      expect(side[2], greaterThan(rest[2] * 1.1));
      expect(side[1], lessThan(rest[1] - 3));
      semantics.dispose();
    });

    test('a title of two lines keeps clear of the cover', () {
      for (final size in const [Size(412, 840), Size(393, 780)]) {
        final layout = M3PlayerLayout(
            size: size, scaler: TextScaler.noScaling, hasVolume: true);
        expect(layout.names.top - layout.cover.bottom, greaterThanOrEqualTo(9),
            reason: '$size');
      }
    });

    testWidgets('the press layer is painted with the container it lies on',
        (tester) async {
      await _open(tester);
      await frames(tester);
      final button = find.byType(M3PlayPause);
      final group = tester.renderObject(groupOf(button));
      RenderObject? at = tester.renderObject(
          find.descendant(of: button, matching: find.byType(M3PlayFace)));
      for (at = at!.parent; at != group; at = at!.parent) {
        expect(at!.isRepaintBoundary, isFalse,
            reason: '$at would keep an old outline while the group moves');
      }
    });

    testWidgets('so is the row of small round ones', (tester) async {
      final semantics = tester.ensureSemantics();
      await _open(tester);
      await frames(tester);
      final (rest, held) = await press(tester, labelled('Repeat off'));
      expect(rest, everyElement(closeTo(40, .01)));
      expect(held[1], greaterThan(44));
      expect(held[0], lessThan(39));
      expect(held[2], lessThan(39));
      semantics.dispose();
    });

    testWidgets('and the row of views', (tester) async {
      await _open(tester);
      await frames(tester);
      final (rest, held) = await press(tester, find.text('Lyrics'));
      expect(held[1], greaterThan(rest[1] + 6));
      expect(held[0], lessThan(rest[0] - 1));
      expect(held.reduce((a, b) => a + b),
          closeTo(rest.reduce((a, b) => a + b), .5));
    });
  });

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

  testWidgets('words and queue cross, clear of the travelling cover',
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
        // Song to a view or back: only one view is in play.
        if (tab == 'Song') expect(queue, 0, reason: '$tab, frame $i');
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

  double opacityOf(WidgetTester tester, Type view) => tester
      .widget<Opacity>(find
          .ancestor(
              of: find.byType(view, skipOffstage: false),
              matching: find.byType(Opacity, skipOffstage: false))
          .first)
      .opacity;

  testWidgets('from words to queue and back, the page is never dark',
      (tester) async {
    await _open(tester);
    await frames(tester);
    await tester.tap(find.text('Lyrics'));
    await frames(tester);
    for (final tab in ['Up next', 'Lyrics']) {
      await tester.tap(find.text(tab));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
            opacityOf(tester, M3LyricsView) + opacityOf(tester, M3QueueView),
            greaterThan(.8),
            reason: '$tab, frame $i');
      }
    }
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
    final views = tester.getRect(find.byType(M3PlayerViews));

    await tester.pump(const Duration(seconds: 5));
    await frames(tester);
    expect(tester.getRect(find.byType(M3PlayPause)).top,
        greaterThan(shown.top + 50));
    // The row of views goes with them, and the words take its place.
    expect(tester.getRect(find.byType(M3PlayerViews)).top,
        greaterThan(views.top + 50));
    expect(tester.getRect(find.byType(M3LyricsView)).bottom,
        greaterThan(views.bottom));
    double tools() => tester
        .widget<Opacity>(find
            .ancestor(
                of: find.byType(M3LyricsControls),
                matching: find.byType(Opacity))
            .first)
        .opacity;
    expect(tools(), 0);

    // Where the row was, a tap only brings them back.
    await tester.tapAt(views.centerLeft + const Offset(40, 0));
    await frames(tester);
    expect(tester.getRect(find.byType(M3PlayPause)).top,
        moreOrLessEquals(shown.top, epsilon: 1));
    expect(tester.getRect(find.byType(M3PlayerViews)), views);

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

  group('when the controls may leave the words', () {
    setUp(() {
      LyricsHiding.instance.debugReset();
      ModalRouteTracker.debugReset();
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });
    tearDown(LyricsHiding.instance.debugReset);

    late double top;

    Future<_Player> words(WidgetTester tester,
        {bool playing = true, bool reduced = false}) async {
      // Enough to scroll.
      final player = _Player()
        ..playing = playing
        ..words = [
          for (var i = 0; i < 20; i++)
            LyricsEntry(
                timeMs: i * 4000, endMs: i * 4000 + 3000, text: 'line $i'),
        ];
      await _open(tester, player: player, reduced: reduced);
      await tester.tap(find.text('Lyrics'));
      await frames(tester);
      top = tester.getRect(find.byType(M3PlayPause)).top;
      return player;
    }

    /// Short of a time: the whole of [wait] would run past it.
    Future<void> almost(WidgetTester tester, int seconds) async {
      await tester.pump(Duration(seconds: seconds));
      await frames(tester, 50);
    }

    bool away(WidgetTester tester) =>
        tester.getRect(find.byType(M3PlayPause)).top > top + 50;

    Future<void> wait(WidgetTester tester, int seconds) async {
      await tester.pump(Duration(seconds: seconds));
      await frames(tester);
    }

    Future<void> scrollOn(WidgetTester tester) async {
      await tester.drag(find.byType(M3LyricsView), const Offset(0, -200));
      await frames(tester);
    }

    for (final seconds in [3, 5, 10, 30]) {
      testWidgets('after $seconds s of stillness, not before', (tester) async {
        await LyricsHiding.instance.setSeconds(seconds);
        await words(tester);
        // Some of it went by while the view came in.
        await almost(tester, seconds - 2);
        expect(away(tester), isFalse);
        await wait(tester, 1);
        expect(away(tester), isTrue);
        await tester.tapAt(const Offset(180, 200));
        await frames(tester);
        expect(away(tester), isFalse);
      });
    }

    testWidgets('Off: never by itself, still by scrolling', (tester) async {
      await LyricsHiding.instance.setSeconds(0);
      await words(tester);
      await wait(tester, 120);
      expect(away(tester), isFalse);
      await scrollOn(tester);
      expect(away(tester), isTrue);
    });

    testWidgets('scrolling leaves them when that is off', (tester) async {
      await LyricsHiding.instance.setOnScroll(false);
      await words(tester);
      await scrollOn(tester);
      expect(away(tester), isFalse);
      await wait(tester, 6);
      expect(away(tester), isTrue, reason: 'the time still counts');
    });

    testWidgets('never while paused, and pausing brings them back',
        (tester) async {
      final player = await words(tester, playing: false);
      await wait(tester, 6);
      await scrollOn(tester);
      expect(away(tester), isFalse);
      player
        ..playing = true
        ..change();
      await wait(tester, 6);
      expect(away(tester), isTrue);
      player
        ..playing = false
        ..change();
      await frames(tester);
      expect(away(tester), isFalse);
    });

    testWidgets('a finger holding on stops the count; it starts over after',
        (tester) async {
      await words(tester);
      final finger = await tester
          .startGesture(tester.getCenter(find.byType(M3WavySeekBar).last));
      await wait(tester, 12);
      expect(away(tester), isFalse);
      await finger.up();
      await wait(tester, 3);
      expect(away(tester), isFalse);
      await wait(tester, 3);
      expect(away(tester), isTrue);
    });

    testWidgets('never while a sheet of the player is open', (tester) async {
      await words(tester);
      showModalBottomSheet<void>(
          context: tester.element(find.byType(M3LyricsView)),
          builder: (_) => const SizedBox(height: 100));
      await frames(tester);
      await wait(tester, 12);
      expect(away(tester), isFalse);
      _navigator(tester).pop();
      await frames(tester);
      await almost(tester, 3);
      expect(away(tester), isFalse);
      await wait(tester, 3);
      expect(away(tester), isTrue);
    });

    testWidgets('nor a dialog over the whole app', (tester) async {
      await words(tester);
      final tracker = ModalRouteTracker();
      final dialog = DialogRoute<void>(
          context: tester.element(find.byType(M3LyricsView)),
          builder: (_) => const SizedBox());
      tracker.didPush(dialog, null);
      await wait(tester, 12);
      expect(away(tester), isFalse);
      tracker.didPop(dialog, null);
      await wait(tester, 6);
      expect(away(tester), isTrue);
    });

    testWidgets('a screen reader keeps them when scrolling too', (tester) async {
      ScreenReader.instance.debugSet(true);
      addTearDown(() => ScreenReader.instance.debugSet(null));
      await words(tester);
      await scrollOn(tester);
      await wait(tester, 12);
      expect(away(tester), isFalse);
    });

    testWidgets('a changed setting applies at once', (tester) async {
      await words(tester);
      await wait(tester, 6);
      expect(away(tester), isTrue);
      await LyricsHiding.instance.setSeconds(30);
      await frames(tester);
      expect(away(tester), isFalse);
      await wait(tester, 20);
      expect(away(tester), isFalse);
      await wait(tester, 10);
      expect(away(tester), isTrue);
    });

    testWidgets('the song and Up next never give anything up', (tester) async {
      await LyricsHiding.instance.setSeconds(3);
      final player = _Player()..playing = true;
      await _open(tester, player: player);
      await frames(tester);
      final song = tester.getRect(find.byType(M3PlayPause)).top;
      await wait(tester, 40);
      expect(tester.getRect(find.byType(M3PlayPause)).top, song);
      await tester.tap(find.text('Up next'));
      await frames(tester);
      final queue = tester.getRect(find.byType(M3PlayPause)).top;
      await tester.drag(find.byType(M3QueueView), const Offset(0, -200));
      await wait(tester, 40);
      expect(tester.getRect(find.byType(M3PlayPause)).top, queue);
    });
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

  testWidgets('lo-fi and the animated cover have a button only while on',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final player = await _open(tester, player: _Player()..expanded = false);
    await frames(tester);
    const core = ['Shuffle', 'Repeat off', 'Sleep timer', 'Output, This phone'];
    List<Rect> places() =>
        [for (final label in core) tester.getRect(labelled(label))];
    expect(labelled('Lo-fi'), findsNothing);
    expect(labelled('Animated cover art'), findsNothing);
    final before = places();

    player.lofiController.setEnabled(true);
    player
      ..canvasOn = true
      ..change();
    await tester.pump();
    expect(labelled('Lo-fi'), findsOneWidget);
    expect(labelled('Animated cover art'), findsOneWidget);
    // One at each end: the four that stay do not move, now or later.
    expect(places(), before);
    await frames(tester);
    expect(places(), before);

    // Turned off where it is seen.
    await tester.tap(labelled('Lo-fi'));
    await frames(tester);
    expect(player.lofiController.enabled, isFalse);
    expect(labelled('Lo-fi'), findsNothing);
    // Five of them stand in the middle, as four and six do.
    final all = [
      ...places(),
      tester.getRect(labelled('Animated cover art')),
    ];
    final middle = tester.getCenter(find.byType(M3PlayerToggles)).dx;
    expect((all.first.left + all.last.right) / 2, closeTo(middle, .5));
    expect(all[1].left - all[0].left, closeTo(all[4].left - all[3].left, .5));
    semantics.dispose();
  });

  testWidgets('a long title has a second line and moves nothing else',
      (tester) async {
    final player = await _open(tester, size: const Size(360, 800));
    await frames(tester);
    List<Rect> others() => [
          M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!,
          tester.getRect(find.text('Tame Impala')),
          tester.getRect(find.byType(M3PlayPause)),
          tester.getRect(find.text('it is always around me')),
          tester.getRect(find.byIcon(Icons.favorite_border_rounded)),
        ];
    final before = others();
    final short = tester.getRect(find.text('Let It Happen'));

    player
      ..track = _track('long', _longTitle)
      ..change();
    await frames(tester);
    final long = tester.getRect(find.text(_longTitle));
    expect(long.height, greaterThan(short.height * 1.8));
    expect(long.bottom, moreOrLessEquals(short.bottom, epsilon: .5));
    expect(others(), before);
    expect(tester.getSize(find.text('Tame Impala')).height, lessThan(30));

    // In the header there is room for one line of it.
    await tester.tap(find.text('Lyrics'));
    await frames(tester);
    expect(tester.getSize(find.text(_longTitle)).height, lessThan(short.height + 1));
  });

  testWidgets('a lyric line that wraps has its room and pushes nothing',
      (tester) async {
    final player = await _open(tester, size: const Size(360, 800));
    await frames(tester);
    List<Rect> others() => [
          M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!,
          tester.getRect(find.text('Let It Happen')),
          tester.getRect(find.byType(M3PlayPause)),
          tester.getRect(find.byType(M3WavySeekBar)),
        ];
    final before = others();
    final short = tester.getSize(find.text('it is always around me'));

    player
      ..words = [LyricsEntry(timeMs: 0, endMs: 60000, text: _longLine)]
      ..change();
    await frames(tester);
    expect(tester.getSize(find.text(_longLine)).height,
        greaterThan(short.height * 1.8));
    expect(others(), before);
  });

  testWidgets('a restored song with no words known leaves no gap for them',
      (tester) async {
    final player = await _open(tester, player: _Player()..asked = false);
    await frames(tester);
    Rect cover() =>
        M3Flight.instance.rect(M3FlightEnd.player, M3FlightPart.cover)!;
    final quiet = cover();
    final names = tester.getRect(find.text('Let It Happen'));
    expect(find.text('it is always around me'), findsNothing);

    // Asked for: the row is back, and nothing jumps into its new place.
    player
      ..asked = true
      ..change();
    await tester.pump();
    expect((cover().width - quiet.width).abs(), lessThan(8));
    expect((tester.getRect(find.text('Let It Happen')).top - names.top).abs(),
        lessThan(8));
    await frames(tester);
    expect(quiet.width, greaterThan(cover().width + 20));
    expect(tester.getRect(find.text('Let It Happen')).top,
        lessThan(names.top - 20));
    expect(find.text('it is always around me'), findsOneWidget);
  });

  testWidgets('the old title and line are gone before the new ones show',
      (tester) async {
    final player = await _open(tester, size: const Size(360, 800));
    await frames(tester);
    player
      ..track = _track('b', 'Nangs')
      ..words = [LyricsEntry(timeMs: 0, endMs: 60000, text: 'another line')]
      ..change();
    const pairs = [
      ('Let It Happen', 'Nangs'),
      ('it is always around me', 'another line'),
    ];
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      for (final (old, next) in pairs) {
        if (find.text(old).evaluate().isEmpty) continue;
        final a = _alpha(find.text(old)), b = _alpha(find.text(next));
        expect(a < .02 || b < .02, isTrue, reason: 'frame $i: $old $a, $next $b');
      }
    }
    await frames(tester);
    for (final (old, next) in pairs) {
      expect(find.text(old), findsNothing);
      expect(_alpha(find.text(next)), 1);
    }
  });
}
