import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_loading_indicator.dart';
import 'package:music_streaming_app/m3/player/m3_lyric_row.dart';
import 'package:music_streaming_app/m3/player/m3_lyrics_view.dart';
import 'package:music_streaming_app/models/lyrics_entry.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/lyrics/lyric_clock.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_translation_service.dart';
import 'package:music_streaming_app/services/screen_reader.dart';
import 'package:music_streaming_app/widgets/lyric_line/lyric_gap_dots.dart';
import 'package:music_streaming_app/widgets/lyric_line/lyric_line.dart';
import 'package:provider/provider.dart';

import 'host.dart';

Track _track(String id) => Track(
      id: id,
      trackName: id,
      artistName: 'Someone',
      albumName: 'Somewhere',
      previewUrl: '',
    );

class _Provider extends MusicProvider {
  _Provider(this.lines);

  Track? track = _track('one');
  List<LyricsEntry>? lines;
  bool loading = false;
  String? error;
  bool offline = false;
  final List<Duration> seeks = [];
  int fetches = 0;

  @override
  Track? get currentTrack => track;
  @override
  List<LyricsEntry>? get currentLyrics => lines;
  @override
  bool get isLoadingLyrics => loading;
  @override
  String? get lyricsError => error;
  @override
  bool get isOfflineMode => offline;
  @override
  Future<void> seekTo(Duration position) async => seeks.add(position);
  @override
  Future<void> fetchLyrics({
    bool forceRefresh = false,
    bool skipLyricsCache = false,
  }) async {
    fetches++;
  }

  void change() => notifyListeners();
}

class _Translator extends LyricsTranslationService {
  _Translator()
      : super(
          settingReader: () async => 'es',
          cacheDirectory: () async => null,
        );

  @override
  Future<LyricsTransformResult> transform({
    required String trackId,
    required List<String> lines,
    required LyricsTransform kind,
    required String targetLanguage,
    LyricsCancelToken? cancel,
  }) async =>
      LyricsTransformReady(
        lines: [for (var i = 0; i < lines.length; i++) '${kind.name} $i'],
        sourceLanguage: 'ja',
        fromCache: false,
      );
}

List<LyricsEntry> _lines(int count, {String Function(int)? text}) => [
      for (var i = 0; i < count; i++)
        LyricsEntry(
          timeMs: (i + 1) * 4000,
          text: text?.call(i) ?? 'line number $i',
        ),
    ];

List<LyricsEntry> _wordLines(int count) => [
      for (var i = 0; i < count; i++)
        LyricsEntry(
          timeMs: (i + 1) * 4000,
          endMs: (i + 1) * 4000 + 3000,
          text: 'sing $i',
          words: [
            WordTiming(
                timeMs: (i + 1) * 4000, durationMs: 1500, text: 'sing '),
            WordTiming(
                timeMs: (i + 1) * 4000 + 1500, durationMs: 1500, text: '$i'),
          ],
        ),
    ];

const _padding = EdgeInsets.only(top: 56);
const double _anchor = 56 + (640 - 56) * .3;

Widget _view(
  _Provider provider,
  LyricClock clock, {
  ValueChanged<bool>? onUserScroll,
  bool ticking = true,
}) =>
    ChangeNotifierProvider<MusicProvider>.value(
      value: provider,
      child: Scaffold(
        body: TickerMode(
          enabled: ticking,
          child: M3LyricsView(
            clock: clock,
            padding: _padding,
            onUserScroll: onUserScroll,
          ),
        ),
      ),
    );

Finder _row(int index) => find.byWidgetPredicate(
    (w) => w is M3LyricRow && w.index == index,
    description: 'row $index');

Finder _text(String text) => find.text(text, findRichText: true);

double _top(WidgetTester tester, int index) =>
    tester.getTopLeft(_row(index)).dy;

/// The clock says line [index] has just begun.
Future<void> _sing(WidgetTester tester, LyricClock clock, int index) async {
  clock.jump((index + 1) * 4000 + 10);
  await tester.pumpAndSettle();
}

Future<void> _start(
  WidgetTester tester,
  _Provider provider,
  LyricClock clock, {
  bool reduced = false,
  bool rtl = false,
  double textScale = 1,
  ValueChanged<bool>? onUserScroll,
}) async {
  await pumpHost(
    tester,
    _view(provider, clock, onUserScroll: onUserScroll),
    reduced: reduced,
    rtl: rtl,
    textScale: textScale,
  );
  await tester.pumpAndSettle();
}

void main() {
  late LyricClock clock;

  setUp(() {
    clock = LyricClock();
    LyricsTranslationService.debugOverrideInstance(_Translator());
  });
  tearDown(() => LyricsTranslationService.debugOverrideInstance(null));

  testWidgets('the sung line travels to the anchor, forward and back',
      (tester) async {
    final provider = _Provider(_lines(150));
    await _start(tester, provider, clock);

    for (final index in [3, 4, 120, 149, 2, 0]) {
      await _sing(tester, clock, index);
      expect(_top(tester, index), moreOrLessEquals(_anchor, epsilon: 1),
          reason: 'line $index');
      expect(tester.widget<M3LyricRow>(_row(index)).active, isTrue);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new line mid travel keeps the list moving', (tester) async {
    final provider = _Provider(_lines(40));
    await _start(tester, provider, clock);
    await _sing(tester, clock, 3);

    clock.jump(5 * 4000 + 10);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 80));
    final midway = _top(tester, 4);
    clock.jump(6 * 4000 + 10);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(_top(tester, 4), lessThan(midway));
    await tester.pumpAndSettle();
    expect(_top(tester, 5), moreOrLessEquals(_anchor, epsilon: 1));
  });

  /// The view as the player has it, with [away] for its controls.
  Future<void> underPlayer(
    WidgetTester tester,
    _Provider provider, {
    required ValueNotifier<double> away,
    required EdgeInsets padding,
    double textScale = 1,
  }) async {
    await pumpHost(
      tester,
      ChangeNotifierProvider<MusicProvider>.value(
        value: provider,
        child: Scaffold(
          body: M3LyricsView(
              clock: clock, padding: padding, away: away, awayFade: away),
        ),
      ),
      textScale: textScale,
    );
    await tester.pumpAndSettle();
  }

  /// The painted fade at the top or the bottom of the words.
  Rect fade(WidgetTester tester, {required bool top}) => tester.getRect(
        find.byWidgetPredicate((w) {
          if (w is! DecoratedBox) return false;
          final d = w.decoration;
          if (d is! BoxDecoration) return false;
          final g = d.gradient;
          return g is LinearGradient &&
              g.begin == (top ? Alignment.topCenter : Alignment.bottomCenter);
        }),
      );

  testWidgets('with the controls away the words fade out short of the bars',
      (tester) async {
    final away = ValueNotifier(0.0);
    await underPlayer(tester, _Provider(_lines(30)),
        away: away, padding: const EdgeInsets.only(top: 72, bottom: 200));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -120));
    await tester.pumpAndSettle();
    final pill = tester.getRect(find.text('Resume'));

    away.value = 1;
    await tester.pump();
    // Resume goes down with what was under it.
    expect(tester.getRect(find.text('Resume')).bottom,
        greaterThan(pill.bottom + 150));
    // Under the status bar there is a fade long enough for a line.
    expect(fade(tester, top: true).bottom, greaterThanOrEqualTo(64));
    // Nothing is read behind the pill.
    expect(fade(tester, top: false).top,
        lessThan(tester.getRect(find.text('Resume')).top - 40));
    await tester.pump(M3LyricsView.resumeAfter);
    await tester.pumpAndSettle();
  });

  testWidgets('a tall sung line stays clear of the fades', (tester) async {
    // Three rows of it in the test face.
    const long = 'forever onward again';
    final away = ValueNotifier(0.0);
    const padding = EdgeInsets.only(top: 72, bottom: 190);
    await underPlayer(tester, _Provider(_lines(12, text: (i) => '$long $i')),
        away: away, padding: padding, textScale: 1.3);
    for (final index in [3, 4, 9]) {
      await _sing(tester, clock, index);
      final row = tester.getRect(_row(index));
      // The row has room of its own over and under the words.
      expect(row.top + 10, greaterThanOrEqualTo(72 + 56 - 1), reason: '$index');
      expect(row.bottom - 10, lessThanOrEqualTo(640 - 190 - 72 - 56 + 1),
          reason: '$index $row');
    }
  });

  testWidgets('a tap seeks', (tester) async {
    final provider = _Provider(_lines(20));
    await _start(tester, provider, clock);

    await tester.tap(_text('line number 2'));
    await tester.pumpAndSettle();

    expect(provider.seeks, [const Duration(milliseconds: 12000)]);
    expect(clock.positionMs, 12000);
    expect(_top(tester, 2), moreOrLessEquals(_anchor, epsilon: 1));
  });

  testWidgets('a tap beside Resume does not seek to a line hidden there',
      (tester) async {
    final provider = _Provider(_lines(40));
    await _start(tester, provider, clock);
    await tester.drag(_text('line number 2'), const Offset(0, -120));
    await tester.pump(const Duration(milliseconds: 300));
    final pill = tester.getRect(find.text('Resume'));
    for (var x = pill.right + 30; x < pill.right + 90; x += 15) {
      for (var y = pill.top - 10; y < pill.bottom + 10; y += 10) {
        await tester.tapAt(Offset(x, y));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
    expect(provider.seeks, isEmpty);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('a line is a button that says it seeks', (tester) async {
    final handle = tester.ensureSemantics();
    final provider = _Provider(_lines(5));
    await _start(tester, provider, clock);

    expect(
      tester.getSemantics(find.bySemanticsLabel('line number 1')),
      matchesSemantics(
        label: 'line number 1',
        isButton: true,
        hasTapAction: true,
        hasSelectedState: true,
        onTapHint: 'seek to this line',
        hasLongPressAction: true,
        onLongPressHint: 'share this line',
      ),
    );
    handle.dispose();
  });

  testWidgets('browsing stops the following until the finger is long gone',
      (tester) async {
    final scrolls = <bool>[];
    final provider = _Provider(_lines(40));
    await _start(tester, provider, clock, onUserScroll: scrolls.add);
    await _sing(tester, clock, 5);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -150));
    await tester.pump(const Duration(milliseconds: 500));
    expect(scrolls, [true]);
    final held = _top(tester, 7);
    clock.jump(7 * 4000 + 10);
    await tester.pump(const Duration(seconds: 1));
    expect(_top(tester, 7), moreOrLessEquals(held, epsilon: 1));
    expect(find.text('Resume'), findsOneWidget);
    expect(tester.widget<M3LyricRow>(_row(7)).browsing, isTrue);

    await tester.pump(M3LyricsView.resumeAfter);
    await tester.pumpAndSettle();
    expect(_top(tester, 6), moreOrLessEquals(_anchor, epsilon: 1));
    expect(find.text('Resume'), findsNothing);
  });

  testWidgets('the pill resumes at once, even from far away', (tester) async {
    final provider = _Provider(_lines(100));
    await _start(tester, provider, clock);
    await _sing(tester, clock, 2);

    await tester.fling(
        find.byType(CustomScrollView), const Offset(0, -600), 8000);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();

    expect(_top(tester, 2), moreOrLessEquals(_anchor, epsilon: 1));
    expect(find.text('Resume'), findsNothing);
  });

  testWidgets('stays exact after many lines, far browsing and new heights',
      (tester) async {
    final provider = _Provider(_lines(150));
    await _start(tester, provider, clock);
    for (var i = 0; i < 25; i++) {
      await _sing(tester, clock, i);
    }
    await tester.tap(find.bySemanticsLabel('Translate'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(_top(tester, 24), moreOrLessEquals(_anchor, epsilon: 1));

    for (var i = 0; i < 4; i++) {
      await tester.fling(
          find.byType(CustomScrollView), const Offset(0, -500), 8000);
      await tester.pumpAndSettle();
    }
    expect(_row(24), findsNothing);
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(_top(tester, 24), moreOrLessEquals(_anchor, epsilon: 1));

    await _sing(tester, clock, 25);
    expect(_top(tester, 25), moreOrLessEquals(_anchor, epsilon: 1));
    await _sing(tester, clock, 1);
    expect(_top(tester, 1), moreOrLessEquals(_anchor, epsilon: 1));
  });

  testWidgets('with a screen reader the list never moves by itself',
      (tester) async {
    final provider = _Provider(_lines(40));
    await _start(tester, provider, clock);
    await _sing(tester, clock, 2);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    await tester.pumpAndSettle();

    final held = _top(tester, 4);
    await _sing(tester, clock, 4);
    expect(_top(tester, 4), moreOrLessEquals(held, epsilon: 1));

    await tester.tap(find.text('Current line'));
    await tester.pumpAndSettle();
    expect(_top(tester, 4), moreOrLessEquals(_anchor, epsilon: 1));
  });

  testWidgets('a service that is no screen reader leaves the words following',
      (tester) async {
    ScreenReader.instance.debugSet(false);
    addTearDown(() => ScreenReader.instance.debugSet(null));
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final provider = _Provider(_lines(40));
    await _start(tester, provider, clock);
    await _sing(tester, clock, 4);
    expect(_top(tester, 4), moreOrLessEquals(_anchor, epsilon: 1));
    expect(find.text('Current line'), findsNothing);

    // Turned on while the words are up.
    ScreenReader.instance.debugSet(true);
    await tester.pumpAndSettle();
    final held = _top(tester, 6);
    await _sing(tester, clock, 6);
    expect(_top(tester, 6), moreOrLessEquals(held, epsilon: 1));
    expect(find.text('Current line'), findsOneWidget);

    // And off again: back with the song.
    ScreenReader.instance.debugSet(false);
    await tester.pumpAndSettle();
    expect(_top(tester, 6), moreOrLessEquals(_anchor, epsilon: 1));
  });

  testWidgets('a screen reader turned on mid-glide stops the words there',
      (tester) async {
    ScreenReader.instance.debugSet(false);
    addTearDown(() => ScreenReader.instance.debugSet(null));
    final provider = _Provider(_lines(40));
    await _start(tester, provider, clock);
    await _sing(tester, clock, 4);
    final before = _top(tester, 5);
    clock.jump(_lines(40)[5].timeMs + 10);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final held = _top(tester, 5);
    expect(held, lessThan(before - 1), reason: 'it is on its way');
    expect(held, greaterThan(_anchor + 5), reason: 'and not there yet');

    ScreenReader.instance.debugSet(true);
    await tester.pumpAndSettle();
    expect(_top(tester, 5), moreOrLessEquals(held, epsilon: 1));
  });

  testWidgets('another song starts over', (tester) async {
    final provider = _Provider(_lines(40));
    await _start(tester, provider, clock);
    await _sing(tester, clock, 20);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -100));
    await tester.pumpAndSettle();

    provider
      ..track = _track('two')
      ..lines = null
      ..loading = true
      ..change();
    clock.reset();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byType(M3LyricRow), findsNothing);
    expect(find.byType(M3LoadingIndicator), findsOneWidget);

    provider
      ..lines = _lines(10, text: (i) => 'second $i')
      ..loading = false
      ..change();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(_top(tester, 0), moreOrLessEquals(_anchor, epsilon: 1));
    expect(_text('second 0'), findsOneWidget);
    expect(find.text('Resume'), findsNothing);
  });

  testWidgets('translate shows sub-lines and keeps the sung line still',
      (tester) async {
    final provider = _Provider(_lines(30));
    await _start(tester, provider, clock);
    await _sing(tester, clock, 8);

    await tester.tap(find.bySemanticsLabel('Translate'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(_text('translate 8'), findsOneWidget);
    expect(_text('translate 7'), findsOneWidget);
    expect(_top(tester, 8), moreOrLessEquals(_anchor, epsilon: 1));

    await tester.tap(find.bySemanticsLabel('Translate'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(_text('translate 8'), findsNothing);
  });

  testWidgets('romanize shows sub-lines, and they go with the song',
      (tester) async {
    final provider = _Provider(_lines(6, text: (i) => 'こんにちは$i'));
    await _start(tester, provider, clock);

    await tester.tap(find.bySemanticsLabel('Romanize'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(_text('romanize 1'), findsOneWidget);

    provider
      ..track = _track('two')
      ..lines = _lines(6)
      ..change();
    await tester.pumpAndSettle();
    expect(_text('romanize 1'), findsNothing);
  });

  testWidgets('plain text is not followed', (tester) async {
    final provider = _Provider([
      for (var i = 0; i < 40; i++) LyricsEntry(timeMs: 0, text: 'plain $i'),
    ]);
    await _start(tester, provider, clock);

    expect(find.text('Not synced'), findsOneWidget);
    expect(clock.hasListenersForTest, isFalse);
    await tester.tap(_text('plain 1'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(provider.seeks, isEmpty);
    expect(find.text('Resume'), findsNothing);
  });

  testWidgets('the empty states', (tester) async {
    final provider = _Provider(null)..loading = true;
    await pumpHost(tester, _view(provider, clock));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(M3LoadingIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(M3LoadingIndicator), findsOneWidget);

    Future<void> show(List<LyricsEntry>? lines, String? error) async {
      provider
        ..loading = false
        ..lines = lines
        ..error = error
        ..change();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
    }

    await show(const [], 'No lyrics found');
    expect(find.text('No lyrics found'), findsOneWidget);
    expect(find.bySemanticsLabel('Lyrics source'), findsOneWidget);
    expect(find.bySemanticsLabel('Translate'), findsNothing);

    await show(null, 'Failed to load lyrics');
    expect(find.text('Could not load lyrics'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(provider.fetches, 1);

    provider.offline = true;
    await show(null, null);
    expect(find.text('You are offline'), findsOneWidget);

    provider.offline = false;
    await show([LyricsEntry(timeMs: 0, text: '♪')], null);
    expect(find.text('Instrumental'), findsOneWidget);
  });

  testWidgets('a lyric never asked for is fetched once', (tester) async {
    final provider = _Provider(null);
    await pumpHost(tester, _view(provider, clock));
    await tester.pump(const Duration(seconds: 1));
    expect(provider.fetches, 1);
  });

  testWidgets('only the sung line uses the sweeping painter', (tester) async {
    final provider = _Provider(_wordLines(20));
    await _start(tester, provider, clock);
    await _sing(tester, clock, 3);

    expect(find.byType(LyricLine), findsOneWidget);
    expect(find.descendant(of: _row(3), matching: find.byType(LyricLine)),
        findsOneWidget);
  });

  testWidgets('a break shows its dots while it lasts', (tester) async {
    final provider = _Provider([
      LyricsEntry(timeMs: 4000, text: 'before'),
      LyricsEntry(timeMs: 8000, text: '♪'),
      LyricsEntry(timeMs: 20000, text: 'after'),
    ]);
    await _start(tester, provider, clock);
    expect(tester.getSize(find.byType(LyricGapDots)).height, 0);

    clock.jump(9000);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(LyricGapDots)).height,
        lyricGapRowHeight);
    expect(_top(tester, 1), moreOrLessEquals(_anchor, epsilon: 1));

    clock.jump(20010);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(LyricGapDots)).height, 0);
    expect(_top(tester, 2), moreOrLessEquals(_anchor, epsilon: 1));
  });

  testWidgets('nothing is scheduled while paused', (tester) async {
    final ticked = LyricClock(vsync: const TestVSync());
    addTearDown(ticked.dispose);
    final provider = _Provider(_wordLines(20));
    await _start(tester, provider, ticked);
    ticked.jump(3 * 4000 + 500);
    await tester.pumpAndSettle();

    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(ticked.isRunning, isFalse);
    expect(ticked.isCoarse, isFalse);
  });

  testWidgets('hidden, it lets go of the clock and returns in place',
      (tester) async {
    final provider = _Provider(_wordLines(30));
    await _start(tester, provider, clock);
    await pumpHost(tester, _view(provider, clock, ticking: false));
    await tester.pumpAndSettle();
    expect(clock.hasListenersForTest, isFalse);

    clock.jump(12 * 4000 + 10);
    await pumpHost(tester, _view(provider, clock));
    await tester.pumpAndSettle();
    expect(_top(tester, 11), moreOrLessEquals(_anchor, epsilon: 1));
  });

  testWidgets('back while playing, the sung line is in place in the first frame',
      (tester) async {
    var now = 0.0;
    final playing = LyricClock(vsync: tester, now: () => now)
      ..setPlaying(true)
      ..report(4010);
    addTearDown(playing.dispose);
    final provider = _Provider(_lines(60));
    await pumpHost(tester, _view(provider, playing));
    await tester.pump(const Duration(milliseconds: 100));
    await pumpHost(tester, _view(provider, playing, ticking: false));
    await tester.pump(const Duration(seconds: 1));

    // The song ran on while nobody listened.
    now = 36000;
    playing.report(10 * 4000 + 10);
    await pumpHost(tester, _view(provider, playing));
    expect(_top(tester, 9), moreOrLessEquals(_anchor, epsilon: 1));
    await pumpHost(tester, _view(provider, playing, ticking: false));
  });

  testWidgets('reduced motion jumps', (tester) async {
    final provider = _Provider(_lines(40));
    await _start(tester, provider, clock, reduced: true);

    clock.jump(3 * 4000 + 10);
    await tester.pump();
    await tester.pump();
    expect(_top(tester, 2), moreOrLessEquals(_anchor, epsilon: 1));
  });

  for (final rtl in [false, true]) {
    testWidgets('small phone, large text, ${rtl ? 'right to left' : 'ltr'}',
        (tester) async {
      final provider = _Provider(_lines(12,
          text: (i) => i.isEven
              ? 'a very long line that has to wrap over and over again until '
                  'it is quite sure of itself, number $i'
              : 'Supercalifragilisticexpialidocious$i'));
      await _start(tester, provider, clock, rtl: rtl, textScale: 1.3);
      await _sing(tester, clock, 4);
      await tester.tap(find.bySemanticsLabel('Translate'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -80));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Resume'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(M3LyricsView.resumeAfter);
      await tester.pumpAndSettle();

      provider
        ..lines = [LyricsEntry(timeMs: 0, text: 'plain ' * 40)]
        ..change();
      await tester.pumpAndSettle();
      provider
        ..lines = const []
        ..error = 'No lyrics found'
        ..change();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Arabic and Hebrew lines are set against the right edge',
      (tester) async {
    final provider = _Provider([
      LyricsEntry(timeMs: 4000, text: 'שלום לך'),
      LyricsEntry(timeMs: 8000, text: 'hello there'),
      LyricsEntry(timeMs: 12000, text: 'يا ليل'),
    ]);
    await _start(tester, provider, clock);
    await _sing(tester, clock, 0);
    final width = tester.getSize(find.byType(M3LyricsView)).width;
    expect(tester.getTopRight(_text('שלום לך')).dx, closeTo(width - 24, 1));
    expect(tester.getTopRight(_text('يا ليل')).dx, closeTo(width - 24, 1));
    expect(tester.getTopLeft(_text('hello there')).dx, closeTo(24, 1));
  });
}
