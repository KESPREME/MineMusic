// Scrolling down folds the mini player into a badge beside the tabs.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/m3/components/m3_badge.dart';
import 'package:music_streaming_app/m3/components/m3_fold.dart';
import 'package:music_streaming_app/m3/components/m3_mini_player.dart';
import 'package:music_streaming_app/m3/components/m3_nav_bar.dart';
import 'package:music_streaming_app/m3/player/m3_mini_bar.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../muzo_enhancements_test.dart' show MockMusicProvider;
import 'host.dart';

const _destinations = [
  M3NavDestination(
      icon: Icons.home_outlined, selectedIcon: Icons.home, label: 'Home'),
  M3NavDestination(
      icon: Icons.explore_outlined,
      selectedIcon: Icons.explore,
      label: 'Explore'),
  M3NavDestination(
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music,
      label: 'Library'),
];

final _log = <String>[];

Widget _player({bool playing = true, double progress = .25}) => M3MiniPlayer(
      title: 'Song',
      artist: 'Artist',
      playing: playing,
      cover: const ColoredBox(color: Colors.orange),
      progress: AlwaysStoppedAnimation(progress),
      onTap: () => _log.add('open'),
      onPlayPause: () => _log.add('toggle'),
      onNext: () => _log.add('next'),
      onPrevious: () => _log.add('previous'),
    );

Widget _stack({Widget? mini, Widget? button, Object? resetOn}) => M3BottomStack(
      resetOn: resetOn,
      mini: mini,
      nav: M3NavBar(
        destinations: _destinations,
        selectedIndex: 0,
        onSelected: (i) => _log.add('tab $i'),
        onSearch: () => _log.add('search'),
        nowPlaying: button,
      ),
      body: ListView(
        children: [
          for (var i = 0; i < 40; i++)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _log.add('row'),
              child: SizedBox(height: 56, child: Text('row $i')),
            ),
        ],
      ),
    );

M3Fold _fold(WidgetTester tester) =>
    M3Fold.maybeOf(tester.element(find.byType(M3NavBar)))!;

Future<void> _at(WidgetTester tester, double t) async {
  _fold(tester).t.jumpTo(t);
  await tester.pump();
}

Future<void> _scroll(WidgetTester tester, double by) =>
    tester.dragFrom(const Offset(180, 200), Offset(0, by));

final _ring = find.byKey(M3MiniPlayer.ringKey);

/// The outline of the strip's container, on screen.
Rect _container(WidgetTester tester) {
  final finder = find.byKey(M3MiniPlayer.containerKey);
  final paint = tester.widget<CustomPaint>(finder);
  final box = tester.renderObject<RenderBox>(finder);
  final canvas = TestRecordingCanvas();
  paint.painter!.paint(canvas, box.size);
  final drawn = canvas.invocations
      .firstWhere((c) => c.invocation.memberName == #drawPath)
      .invocation
      .positionalArguments
      .first as Path;
  return drawn.getBounds().shift(box.localToGlobal(Offset.zero));
}

double _opacityOf(WidgetTester tester, Finder finder) {
  var opacity = 1.0;
  for (final fade in tester.widgetList<FadeTransition>(
      find.ancestor(of: finder, matching: find.byType(FadeTransition)))) {
    opacity *= fade.opacity.value;
  }
  return opacity;
}

double _bar(WidgetTester tester) =>
    tester.getRect(find.byType(M3NavBar)).top;

Track _track() => Track(
      id: 'one',
      trackName: 'Song',
      artistName: 'Artist',
      albumName: 'Record',
      previewUrl: '',
      albumArtUrl: '',
    );

Future<MusicProvider> _music(WidgetTester tester) async {
  final music = (await tester.runAsync(
      () async => MockMusicProvider(initialTrack: _track(), playing: true)))!;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    music.dispose();
  });
  return music;
}

Widget _with(MusicProvider music, Widget child) =>
    ChangeNotifierProvider<MusicProvider>.value(value: music, child: child);

void main() {
  final felt = <M3Haptic>[];
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
            (call) async => null);
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _log.clear();
    felt.clear();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  group('geometry', () {
    testWidgets('full at 0, narrowed round the cover at .55, a badge at 1',
        (tester) async {
      await pumpHost(tester, _stack(mini: _player()), bottom: 24);
      final strip = tester.getRect(find.byType(M3MiniPlayer));
      final top = _bar(tester);

      expect(_container(tester), M3MiniPlayer.margin.deflateRect(strip));
      expect(_opacityOf(tester, find.text('Song')), 1);
      expect(_opacityOf(tester, find.text('Home')), 1);

      await _at(tester, .55);
      expect(_container(tester).width, closeTo(56, 1));
      expect(_container(tester).height, closeTo(56, 1));
      expect(_opacityOf(tester, find.text('Song')), 0);
      expect(_opacityOf(tester, find.byIcon(Icons.skip_next_rounded)), 0);
      // Over the badge's place, with only the way down to go.
      expect(_container(tester).center.dx, closeTo(360 - 96, .5));

      await _at(tester, 1);
      final badge = tester.getRect(_ring);
      expect(badge.size, const Size.square(56));
      expect(_container(tester).center, offsetMoreOrLessEquals(badge.center, epsilon: .5));
      // The scallop's tips do not all reach its square.
      expect(_container(tester).width, closeTo(56, 2));
      expect(_opacityOf(tester, find.text('Home')), 0);
      // 8 lower: 56 of content above the system's inset.
      expect(_bar(tester), closeTo(top + 8, .01));
      final content = Rect.fromLTRB(0, _bar(tester), 360, 640 - 24);
      expect(content.height, 56);
      expect(tester.getCenter(find.byIcon(Icons.home)).dy,
          closeTo(content.center.dy, .5));
      expect(tester.getCenter(find.byIcon(Icons.search_rounded)).dy,
          closeTo(content.center.dy, .5));
      expect(badge.center.dy, closeTo(content.center.dy, .5));
      // Wholly on the bar, 8 clear of search.
      expect(badge.top, greaterThanOrEqualTo(content.top - .01));
      expect(badge.right, closeTo(360 - 68, .5));
      // The pill is still behind the chosen icon.
      final indicator = find.byKey(M3NavBar.indicatorKey);
      final pill = paintedRRects(tester, indicator)
          .single
          .outerRect
          .shift(tester.getTopLeft(indicator));
      expect(pill.center,
          offsetMoreOrLessEquals(tester.getCenter(find.byIcon(Icons.home)), epsilon: .5));
    });

    for (final rtl in [false, true]) {
      testWidgets('both ends close on the badge, the buttons with them, rtl $rtl',
          (tester) async {
        await pumpHost(tester, _stack(mini: _player()), bottom: 24, rtl: rtl);
        final next = find.byIcon(Icons.skip_next_rounded);
        // From the far end of the container: the left one, right to left.
        double gap() => rtl
            ? tester.getCenter(next).dx - _container(tester).left
            : _container(tester).right - tester.getCenter(next).dx;
        final still = gap();
        var last = _container(tester);
        for (var i = 1; i <= 100; i++) {
          await _at(tester, i / 100);
          final now = _container(tester);
          if (i <= 50) {
            expect(now.left, greaterThanOrEqualTo(last.left - (rtl ? .5 : .01)));
            expect(now.right, lessThanOrEqualTo(last.right + (rtl ? .01 : .5)));
          }
          if (_opacityOf(tester, next) > 0) expect(gap(), closeTo(still, .5));
          last = now;
        }
      });
    }

    for (final rtl in [false, true]) {
      testWidgets(
          'the badge is where the Now playing button is, rtl $rtl',
          (tester) async {
        final music = await _music(tester);
        for (final inset in [0.0, 24.0]) {
          await pumpHost(tester, _with(music, _stack(mini: const M3MiniBar())),
              bottom: inset, rtl: rtl);
          await _at(tester, 1);
          final badge = tester.getRect(_ring);
          final tabs = [
            for (final icon in [Icons.home, Icons.explore_outlined])
              tester.getCenter(find.byIcon(icon))
          ];
          expect(badge.bottom, lessThanOrEqualTo(640));
          await tester.pumpWidget(const SizedBox());

          await pumpHost(tester,
              _with(music, _stack(button: const M3NowPlayingButton())),
              bottom: inset, rtl: rtl);
          await _at(tester, 1);
          final button = tester.getRect(find.byType(M3Badge));
          expect(button.topLeft, offsetMoreOrLessEquals(badge.topLeft, epsilon: .5));
          expect(button.size, badge.size);
          // Nothing moves between the two.
          expect(tester.getCenter(find.byIcon(Icons.home)),
              offsetMoreOrLessEquals(tabs[0], epsilon: .5));
          expect(tester.getCenter(find.byIcon(Icons.explore_outlined)),
              offsetMoreOrLessEquals(tabs[1], epsilon: .5));
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    testWidgets('dismissed, scrolling only makes the bar compact',
        (tester) async {
      final music = await _music(tester);
      await pumpHost(
          tester, _with(music, _stack(button: const M3NowPlayingButton())),
          bottom: 24);
      await tester.pump();
      final button = tester.getRect(find.byType(M3Badge));
      final tab = tester.getCenter(find.byIcon(Icons.explore_outlined));
      expect(button.center.dy, closeTo(_bar(tester) + 32, .5));
      final top = _bar(tester);
      await _scroll(tester, -300);
      await tester.pumpAndSettle();
      expect(_bar(tester), closeTo(top + 8, .5));
      final now = tester.getRect(find.byType(M3Badge));
      expect(now.left, button.left);
      expect(now.center.dy, closeTo(_bar(tester) + 28, .5));
      expect(tester.getCenter(find.byIcon(Icons.explore_outlined)).dx, tab.dx);
    });

    testWidgets('with nothing playing the bar only gets compact',
        (tester) async {
      await pumpHost(tester, _stack(), bottom: 24);
      final top = _bar(tester);
      final tab = tester.getCenter(find.byIcon(Icons.explore_outlined));
      await _scroll(tester, -300);
      await tester.pumpAndSettle();
      expect(_bar(tester), closeTo(top + 8, .5));
      expect(tester.getCenter(find.byIcon(Icons.explore_outlined)).dx, tab.dx);
      expect(_opacityOf(tester, find.text('Home')), 0);
    });

    testWidgets('narrow and large text: tabs clear of the badge and search',
        (tester) async {
      final music = await _music(tester);
      for (final scale in [1.0, 1.5, 2.0]) {
        for (final dismissed in [false, true]) {
          await pumpHost(
              tester,
              _with(
                  music,
                  dismissed
                      ? _stack(button: const M3NowPlayingButton())
                      : _stack(mini: const M3MiniBar())),
              size: const Size(320, 640),
              textScale: scale);
          for (final t in [dismissed ? 0.0 : 1.0, 1.0]) {
            await _at(tester, t);
            expect(tester.takeException(), isNull);
            final badge =
                tester.getRect(dismissed ? find.byType(M3Badge) : _ring);
            final library = Rect.fromCenter(
                center:
                    tester.getCenter(find.byIcon(Icons.library_music_outlined)),
                width: 56,
                height: 32);
            final search =
                tester.getRect(find.bySemanticsLabel('Search'));
            expect(library.right, lessThanOrEqualTo(badge.left + .01),
                reason: 'text x$scale, t $t, dismissed $dismissed');
            expect(badge.right, lessThanOrEqualTo(search.left + .01));
          }
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  });

  group('motion', () {
    testWidgets('one spring, settled in 320 to 460 ms, overshooting a little',
        (tester) async {
      await pumpHost(tester, _stack(mini: _player()), bottom: 24);
      await _scroll(tester, -300);
      final fold = _fold(tester);
      var ms = 0;
      var furthest = 0.0;
      while (fold.t.isAnimating) {
        await tester.pump(const Duration(milliseconds: 8));
        ms += 8;
        furthest = math.max(furthest, tester.getCenter(_ring).dy);
        // Never over search, only down into its place.
        expect(tester.getCenter(_ring).dx, lessThanOrEqualTo(360 - 96 + .01));
      }
      expect(ms, inInclusiveRange(320, 460));
      expect(fold.t.value, 1);
      expect(furthest - tester.getCenter(_ring).dy, inExclusiveRange(1, 12));
    });

    testWidgets('turned round midway it keeps its speed and never jumps',
        (tester) async {
      await pumpHost(tester, _stack(mini: _player()), bottom: 24);
      final home = tester.getCenter(_ring);
      await _scroll(tester, -300);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final fold = _fold(tester);
      final mid = fold.t.value;
      expect(mid, inExclusiveRange(.35, .9));
      final speed = fold.t.velocity;

      await _scroll(tester, 80);
      // Still on its way for a moment, then back.
      expect(fold.t.velocity, speed);
      var last = tester.getCenter(_ring);
      var biggest = 0.0;
      var highest = mid;
      while (fold.t.isAnimating) {
        await tester.pump(const Duration(milliseconds: 16));
        final now = tester.getCenter(_ring);
        biggest = (now - last).distance > biggest
            ? (now - last).distance
            : biggest;
        highest = fold.t.value > highest ? fold.t.value : highest;
        last = now;
      }
      expect(highest, greaterThan(mid));
      // Fast, 300 across in a third of a second, but never a leap.
      expect(biggest, lessThan(60));
      expect(fold.t.value, 0);
      expect(tester.getCenter(_ring), home);
    });

    testWidgets('nothing is laid out again on the way', (tester) async {
      final music = await _music(tester);
      await pumpHost(tester, _with(music, _stack(mini: const M3MiniBar())),
          bottom: 24);
      await tester.pumpAndSettle();
      final lines = <String>[];
      final print = debugPrint;
      for (final by in [-300.0, 100.0]) {
        await _scroll(tester, by);
        // The list's own layout for the scroll comes first.
        await tester.pump();
        debugPrint = (message, {wrapWidth}) => lines.add(message ?? '');
        debugPrintLayouts = true;
        try {
          for (var i = 0; i < 40; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
        } finally {
          debugPrintLayouts = false;
          debugPrint = print;
        }
      }
      expect(lines, isEmpty);
    });

    testWidgets('reduced motion cross-fades in place', (tester) async {
      await pumpHost(tester, _stack(mini: _player()),
          bottom: 24, reduced: true);
      final home = tester.getCenter(_ring);
      final top = _bar(tester);
      await _at(tester, 1);
      final dock = tester.getCenter(_ring);
      await _at(tester, 0);
      await _scroll(tester, -300);
      final places = <Offset>{};
      final bars = <double>{};
      var fading = false;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        places.add(tester.getCenter(_ring));
        bars.add(_bar(tester));
        final label = _opacityOf(tester, find.text('Home'));
        fading = fading || (label > 0 && label < 1);
      }
      expect(places.difference({home, dock}), isEmpty);
      expect(bars.difference({top, top + 8}), isEmpty);
      expect(fading, isTrue);
      expect(tester.getCenter(_ring), dock);
    });
  });

  group('touch', () {
    testWidgets('the strip at 0, the badge at 1, nothing in the space left',
        (tester) async {
      await pumpHost(tester, _stack(mini: _player()), bottom: 24);
      final title = tester.getCenter(find.text('Song'));
      final play = tester.getCenter(find.byIcon(Icons.skip_next_rounded));
      await tester.tapAt(title);
      await tester.pumpAndSettle();
      expect(_log, ['open']);

      await _scroll(tester, -300);
      await tester.pumpAndSettle();
      _log.clear();
      await tester.tapAt(title);
      await tester.tapAt(play);
      await tester.pumpAndSettle();
      expect(_log, ['row', 'row']);

      _log.clear();
      final badge = tester.getRect(_ring);
      expect(badge.width, greaterThanOrEqualTo(48));
      for (final at in [
        badge.center,
        badge.topCenter + const Offset(0, 3),
        badge.centerLeft + const Offset(3, 0),
        badge.bottomCenter - const Offset(0, 3),
      ]) {
        await tester.tapAt(at);
        await tester.pumpAndSettle();
      }
      expect(_log, List.filled(4, 'open'));

      // Swipes are the strip's alone.
      _log.clear();
      await tester.dragFrom(badge.center, const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(_log, isEmpty);

      await tester.tapAt(tester.getCenter(find.byIcon(Icons.explore_outlined)));
      await tester.tapAt(
          tester.getCenter(find.byIcon(Icons.library_music_outlined)));
      await tester.pumpAndSettle();
      expect(_log, ['tab 1', 'tab 2']);
    });

    testWidgets('each tab answers in its own narrowed place', (tester) async {
      await pumpHost(tester, _stack(mini: _player()), bottom: 24);
      await _at(tester, 1);
      final y = tester.getCenter(find.byIcon(Icons.home)).dy;
      // 360 - 64 for search - 60 for the badge, in three.
      const slot = (360 - 64 - 60) / 3;
      for (var i = 0; i < 3; i++) {
        _log.clear();
        await tester.tapAt(Offset(slot * i + 3, y));
        await tester.tapAt(Offset(slot * (i + 1) - 3, y));
        await tester.pumpAndSettle();
        expect(_log, ['tab $i', 'tab $i']);
      }
    });

    testWidgets('a long press plays or pauses, lightly', (tester) async {
      await pumpHost(tester, _stack(mini: _player()), bottom: 24);
      await _scroll(tester, -300);
      await tester.pumpAndSettle();
      felt.clear();
      await tester.longPressAt(tester.getCenter(_ring));
      await tester.pumpAndSettle();
      expect(_log, ['toggle']);
      expect(felt, [M3Haptic.tap]);
    });

    testWidgets('the badge says what it is and does', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpHost(tester, _stack(mini: _player()), bottom: 24);
      final badge = find.bySemanticsLabel('Now playing, Song');
      expect(badge, findsNothing);
      await _scroll(tester, -300);
      await tester.pumpAndSettle();
      expect(badge, findsOneWidget);
      expect(find.semantics.byLabel('Pause'), findsNothing);
      expect(find.semantics.byLabel('Next track'), findsNothing);
      final node = tester.getSemantics(badge);
      expect(node, isSemantics(isButton: true, hasTapAction: true));
      expect(node.rect.size, const Size.square(56));
      node.owner!.performAction(
          node.id,
          SemanticsAction.customAction,
          CustomSemanticsAction.getIdentifier(
              const CustomSemanticsAction(label: 'Pause')));
      node.owner!.performAction(node.id, SemanticsAction.tap);
      expect(_log, ['toggle', 'open']);

      await _scroll(tester, 100);
      await tester.pumpAndSettle();
      expect(badge, findsNothing);
      expect(find.bySemanticsLabel('Next track'), findsOneWidget);
      handle.dispose();
    });
  });

  group('the ring', () {
    testWidgets('follows the outline by the progress, and comes last',
        (tester) async {
      final progress = ValueNotifier(.25);
      addTearDown(progress.dispose);
      await pumpHost(
          tester,
          _stack(
              mini: M3MiniPlayer(
            title: 'Song',
            artist: 'Artist',
            playing: false,
            cover: const SizedBox(),
            progress: progress,
          )));
      List<Path> drawn() {
        final canvas = TestRecordingCanvas();
        tester
            .widget<CustomPaint>(_ring)
            .painter!
            .paint(canvas, const Size.square(56));
        return [
          for (final c in canvas.invocations)
            if (c.invocation.memberName == #drawPath)
              c.invocation.positionalArguments.first as Path
        ];
      }

      double length(Path path) =>
          path.computeMetrics().fold(0, (sum, m) => sum + m.length);

      await _at(tester, .7);
      expect(drawn(), isEmpty);
      await _at(tester, 1);
      expect(length(drawn()[1]) / length(drawn()[0]), closeTo(.25, .01));
      // From the top.
      final start = drawn()[1].computeMetrics().first.getTangentForOffset(0)!;
      expect(start.position.dx, closeTo(28, 3));
      expect(start.position.dy, lessThan(6));
      progress.value = .9;
      expect(length(drawn()[1]) / length(drawn()[0]), closeTo(.9, .01));
      expect(tester.binding.hasScheduledFrame, isTrue);
    });
  });

  group('the bar and what sits on it', () {
    testWidgets('a floating button follows the covered edge', (tester) async {
      await pumpHost(
          tester,
          M3BottomStack(
            mini: _player(),
            nav: M3NavBar(
              destinations: _destinations,
              selectedIndex: 0,
              onSelected: (_) {},
              onSearch: () {},
            ),
            body: Stack(children: [
              ListView(children: const [SizedBox(height: 4000)]),
              const Positioned(
                bottom: 200,
                right: 16,
                child: M3RidesBar(
                    child: SizedBox.square(key: Key('fab'), dimension: 56)),
              ),
            ]),
          ),
          bottom: 24);
      final before = tester.getRect(find.byKey(const Key('fab')));
      final strip = tester.getSize(find.byType(M3MiniPlayer)).height;
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const Key('fab'))).top - before.top,
          closeTo(strip + 8, .5));
      expect(M3BottomStack.lift, 56);
    });

    testWidgets('a page over the shell brings the whole strip back',
        (tester) async {
      addTearDown(() => AppRouteObserver.instance.isAtRoot.value = true);
      await pumpHost(tester, _stack(mini: _player()), bottom: 24);
      await _scroll(tester, -300);
      await tester.pumpAndSettle();
      AppRouteObserver.instance.isAtRoot.value = false;
      expect(M3BottomStack.lift, 64);
      await tester.pumpAndSettle();
      expect(_fold(tester).t.value, 0);
      AppRouteObserver.instance.isAtRoot.value = true;
      expect(M3BottomStack.lift, 64);
    });
  });
}
