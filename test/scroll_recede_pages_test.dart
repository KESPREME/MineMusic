// The large-card scroll effect on the three pages that have it: Replay in both
// themes and Explore in Material You.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_carousel.dart';
import 'package:music_streaming_app/m3/pages/home/m3_explore_page.dart';
import 'package:music_streaming_app/m3/pages/more/m3_replay_page.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/screens/replay_screen.dart';
import 'package:music_streaming_app/services/listening_stats.dart';
import 'package:music_streaming_app/services/screen_reader.dart';
import 'package:music_streaming_app/widgets/picture_flight.dart';
import 'package:music_streaming_app/widgets/replay/replay_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'm3/host.dart';
import 'm3/pages_fake.dart';

class _Player extends ChangeNotifier implements MusicProvider {
  _Player(this.listeningStats);

  @override
  final ListeningStats listeningStats;
  @override
  bool get isPlayerExpanded => false;
  @override
  final playerNavigatorKey = GlobalKey<NavigatorState>();
  @override
  Track? get currentTrack => null;
  @override
  bool get isPlaying => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _now = DateTime(2026, 9, 28, 20);

Future<_Player> _listener(WidgetTester tester) async {
  var now = _now;
  final stats = ListeningStats(clock: () => now);
  await tester.runAsync(stats.load);
  for (var i = 0; i < 4; i++) {
    stats.onTrackChanged(song(i + 1, artist: 'Artist ${i % 2}'));
    stats.onPlayingChanged(true);
    now = now.add(Duration(minutes: 20 - i));
    stats.onPlayingChanged(false);
  }
  return _Player(stats);
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

enum _Theme { m3, glass }

const _size = Size(412, 915);
const _top = 36.0;

Future<void> _replay(
  WidgetTester tester,
  _Theme theme, {
  Size size = _size,
  double textScale = 1,
  bool rtl = false,
  bool reduced = false,
}) async {
  final player = await _listener(tester);
  await pumpHost(tester, const SizedBox(),
      size: size,
      top: _top,
      textScale: textScale,
      rtl: rtl,
      reduced: reduced);
  final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
  await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
    value: player,
    child: MaterialApp(
      theme: theme == _Theme.m3 ? app.theme : ThemeData.dark(),
      builder: app.builder,
      home: theme == _Theme.m3 ? M3ReplayPage(now: _now) : ReplayScreen(now: _now),
    ),
  ));
  await _frames(tester);
}

/// The vertical scroll of the page.
ScrollPosition _page(WidgetTester tester) => tester
    .state<ScrollableState>(find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down).first)
    .position;

Future<void> _scrollTo(WidgetTester tester, double offset) async {
  _page(tester).jumpTo(offset);
  await tester.pump();
}

/// The card of [theme] that says [label], however it is made.
Finder _card(_Theme theme, String label) => theme == _Theme.m3
    ? find.ancestor(of: find.text(label), matching: find.byType(DecoratedBox)).first
    : find.ancestor(of: find.text(label.toUpperCase()), matching: find.byType(ReplayCard));

/// The lower edge of the bar, and the gap under it.
double _line(_Theme theme) => theme == _Theme.m3 ? _top + 64 + 8 : _top + 66 + 4;

/// How far the page scrolls until the card labelled [label] meets the line.
double _until(WidgetTester tester, _Theme theme, String label) =>
    tester.getRect(_card(theme, label)).top + _page(tester).pixels - _line(theme);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
  });
  tearDown(() => ScreenReader.instance.debugSet(null));

  for (final theme in _Theme.values) {
    group('${theme.name} Replay', () {
      testWidgets('every highlight is in one column, full width',
          (tester) async {
        await _replay(tester, theme);
        final tops = <double>[];
        for (final label in ['Minutes listened', 'Top song', 'Top artist', 'Top album']) {
          final rect = tester.getRect(_card(theme, label));
          expect(rect.width, greaterThan(_size.width * .85), reason: label);
          tops.add(rect.top);
        }
        expect(tops, orderedEquals([...tops]..sort()));
        expect(find.byType(PageView), findsNothing);
      });

      testWidgets('the top card holds under the bar, shrinks and fades, and '
          'comes back as it was', (tester) async {
        await _replay(tester, theme);
        final first = _card(theme, 'Minutes listened');
        final rest = tester.getRect(first);
        final second = tester.getRect(_card(theme, 'Top song'));
        final start = _until(tester, theme, 'Minutes listened');
        final stride = second.top - rest.top;

        await _scrollTo(tester, start + stride / 2);
        final half = tester.getRect(first);
        expect(half.top, moreOrLessEquals(_line(theme), epsilon: .5));
        expect(half.width, moreOrLessEquals(rest.width * .96, epsilon: .5));
        expect(half.center.dx, moreOrLessEquals(rest.center.dx, epsilon: .5));
        // The next one has come up over it.
        expect(tester.getRect(_card(theme, 'Top song')).top,
            lessThan(half.bottom));

        await _scrollTo(tester, 0);
        expect(tester.getRect(first), rectMoreOrLessEquals(rest));
      });

      testWidgets('reduced motion: ordinary scrolling', (tester) async {
        await _replay(tester, theme, reduced: true);
        final first = _card(theme, 'Minutes listened');
        final rest = tester.getRect(first);
        final start = _until(tester, theme, 'Minutes listened');
        await _scrollTo(tester, start + 80);
        expect(tester.getRect(first),
          rectMoreOrLessEquals(rest.translate(0, -(start + 80))));
      });

      testWidgets('a screen reader: ordinary scrolling, also when it starts '
          'with the page open', (tester) async {
        await _replay(tester, theme);
        final first = _card(theme, 'Minutes listened');
        final rest = tester.getRect(first);
        final start = _until(tester, theme, 'Minutes listened');
        await _scrollTo(tester, start + 80);
        expect(tester.getRect(first).top, moreOrLessEquals(_line(theme), epsilon: .5));
        ScreenReader.instance.debugSet(true);
        await tester.pump();
        expect(tester.getRect(first),
          rectMoreOrLessEquals(rest.translate(0, -(start + 80))));
      });

      for (final rtl in [false, true]) {
        testWidgets('a small phone, large text, rtl $rtl', (tester) async {
          await _replay(tester, theme,
              size: const Size(360, 640), textScale: 1.3, rtl: rtl);
          final end = _page(tester).maxScrollExtent;
          for (var at = 0.0; at <= end; at += 97) {
            await _scrollTo(tester, at);
          }
          await _scrollTo(tester, _page(tester).maxScrollExtent);
          expect(tester.takeException(), isNull);
          expect(find.text('Share my Replay'), findsOneWidget);
        });
      }
    });
  }

  group('m3 Explore', () {
    PagesMusic charted() => PagesMusic()
      ..releases = [
        for (var i = 0; i < 6; i++) song(90 + i).copyWith(id: 'MPREb_$i'),
      ]
      ..fullTrending = [for (var i = 1; i <= 8; i++) song(i)];

    Future<void> explore(
      WidgetTester tester, {
      Size size = _size,
      double textScale = 1,
      bool rtl = false,
      bool reduced = false,
    }) async {
      await pumpHost(tester, const SizedBox(),
          size: size,
          top: _top,
          textScale: textScale,
          rtl: rtl,
          reduced: reduced);
      await pumpPage(
          tester,
          charted(),
          M3ExplorePage(
              discover: (_) => const SizedBox(), loadMoods: loadMoods),
          size: size);
      await _frames(tester);
    }

    Rect art(WidgetTester tester) => tester.getRect(find.byType(M3Carousel));

    const line = _top + 64 + 8;

    testWidgets('the artwork holds under the bar, recedes and lags while the '
        'charts come over it; a row stays in its list', (tester) async {
      await explore(tester);
      final rest = art(tester);
      final charts = tester.getRect(find.text('Charts'));
      final row = tester.getRect(find.text('Title 1'));
      final start = rest.top - line;
      // Until the charts' surface is at the line: the artwork and the gap.
      final stride = rest.height;

      await _scrollTo(tester, start + stride / 2);
      final half = art(tester);
      expect(half.width, moreOrLessEquals(rest.width * .9725, epsilon: .5));
      // Held, but for a small lag.
      expect(half.top, greaterThan(line - stride * .12));
      expect(half.top, lessThan(line));
      expect(tester.getRect(find.text('Charts')),
          charts.translate(0, -(start + stride / 2)));
      expect(tester.getRect(find.text('Title 1')),
          row.translate(0, -(start + stride / 2)));

      await _scrollTo(tester, 0);
      expect(art(tester), rectMoreOrLessEquals(rest));
    });

    testWidgets('its captions scroll away first', (tester) async {
      await explore(tester);
      final caption = find.text('Title 90');
      final rest = tester.getRect(caption);
      final start = art(tester).top - line;
      await _scrollTo(tester, start + 40);
      // At the page's speed, off the artwork that stays.
      expect(tester.getRect(caption).top,
          moreOrLessEquals(rest.top - start - 40, epsilon: 3));
    });

    testWidgets('what the charts cover takes no tap', (tester) async {
      await explore(tester);
      final rest = art(tester);
      await _scrollTo(tester, rest.top - line + 150);
      final sheet = tester.getRect(find.text('Charts'));
      final at = Offset(rest.left + 40, sheet.center.dy);
      // The artwork is still there, underneath.
      expect(art(tester).contains(at), isTrue);
      final result = tester.hitTestOnBinding(at);
      expect(
          result.path.any((e) => e.target == tester.renderObject(find.byType(M3Carousel))),
          isFalse);
    });

    testWidgets('a picture flying from a release starts where it is drawn',
        (tester) async {
      await explore(tester);
      final source = tester.state<PictureSourceState>(find
          .descendant(
              of: find.byType(M3Carousel), matching: find.byType(PictureSource))
          .first);
      final rest = source.place()!.rect;
      await _scrollTo(tester, art(tester).top - line + 96);
      final held = source.place()!;
      expect(held.rect.width, moreOrLessEquals(rest.width * .9725, epsilon: .5));
      expect(held.rect.top, greaterThan(line - 24));
      // Only what the charts have not covered.
      expect(held.window.bottom,
          lessThanOrEqualTo(tester.getRect(find.text('Charts')).top));
    });

    testWidgets('reduced motion: ordinary scrolling', (tester) async {
      await explore(tester, reduced: true);
      final rest = art(tester);
      await _scrollTo(tester, rest.top - line + 100);
      expect(art(tester),
          rectMoreOrLessEquals(rest.translate(0, -(rest.top - line + 100))));
    });

    for (final rtl in [false, true]) {
      testWidgets('a small phone, large text, rtl $rtl', (tester) async {
        await explore(tester,
            size: const Size(360, 640), textScale: 1.3, rtl: rtl);
        final end = _page(tester).maxScrollExtent;
        for (var at = 0.0; at <= end; at += 61) {
          await _scrollTo(tester, at);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('pull to refresh still asks again', (tester) async {
      await explore(tester);
      final music = Provider.of<MusicProvider>(
          tester.element(find.byType(M3ExplorePage)),
          listen: false) as PagesMusic;
      music.log.clear();
      await tester.fling(find.text('Charts'), const Offset(0, 500), 1000);
      await _frames(tester);
      expect(music.log, contains('releases true'));
    });
  });
}
