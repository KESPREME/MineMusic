import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/navigation/root_navigator.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/theme/glass_theme.dart';
import 'package:music_streaming_app/widgets/mini_player.dart';
import 'package:provider/provider.dart';

/// [SlideOffBottom] is how glass leaves and enters the screen without a fade:
/// translation only, measured to clear the bottom edge, and honest about where
/// the child is for painting, hit testing and `localToGlobal`.

const _screenHeight = 800.0;

class _Probe extends CustomPainter {
  int paints = 0;

  @override
  void paint(Canvas canvas, Size size) => paints++;

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

void _fixView(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, _screenHeight);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  const child = ValueKey('child');

  group('SlideOffBottom', () {
    late _Probe probe;
    late int taps;

    Future<void> pumpAt(WidgetTester tester, double progress) async {
      _fixView(tester);
      probe = _Probe();
      taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Stack(children: [
          Positioned(
            left: 50,
            top: 100,
            width: 100,
            height: 50,
            child: SlideOffBottom(
              progress: progress,
              child: GestureDetector(
                key: child,
                onTap: () => taps++,
                child: CustomPaint(painter: probe, size: const Size(100, 50)),
              ),
            ),
          ),
        ]),
      ));
    }

    // From the child's top (100) to the bottom of the screen, plus the bleed.
    const distance = _screenHeight - 100 + SlideOffBottom.bleed;

    testWidgets('progress 0 leaves it where it is', (tester) async {
      await pumpAt(tester, 0);
      expect(tester.getRect(find.byKey(child)), const Rect.fromLTWH(50, 100, 100, 50));
      expect(probe.paints, 1);
    });

    testWidgets('progress p moves it p of the way to below the screen edge',
        (tester) async {
      await pumpAt(tester, 0.5);
      expect(tester.getTopLeft(find.byKey(child)).dy, closeTo(100 + 0.5 * distance, 0.01));
      expect(tester.getTopLeft(find.byKey(child)).dx, 50, reason: 'it never moves sideways');
    });

    testWidgets('progress 1 puts all of it, shadow bleed included, below the edge',
        (tester) async {
      await pumpAt(tester, 1);
      final r = tester.getRect(find.byKey(child));
      expect(r.top, 100 + distance);
      expect(r.top - SlideOffBottom.bleed, greaterThanOrEqualTo(_screenHeight));
    });

    testWidgets('at 1 it is not painted and not hit; short of 1 it is both',
        (tester) async {
      await pumpAt(tester, 0.999);
      expect(probe.paints, 1, reason: 'still drawn, if only a sliver of shadow');
      await pumpAt(tester, 0.5);
      expect(find.byKey(child).hitTestable(), findsOneWidget);

      await tester.pumpWidget(MaterialApp(
        home: Stack(children: [
          Positioned(
            left: 50,
            top: 100,
            width: 100,
            height: 50,
            child: SlideOffBottom(
              progress: 1,
              child: GestureDetector(
                key: child,
                onTap: () => taps++,
                child: CustomPaint(painter: probe, size: const Size(100, 50)),
              ),
            ),
          ),
        ]),
      ));
      tester.renderObject(find.byKey(child)).markNeedsPaint();
      final before = probe.paints;
      await tester.pump();
      expect(probe.paints, before);
      expect(find.byKey(child).hitTestable(), findsNothing);
    });

    testWidgets('a tap lands where the child is drawn, not where it was laid out',
        (tester) async {
      await pumpAt(tester, 0.5);
      final drawn = tester.getCenter(find.byKey(child));
      await tester.tapAt(const Offset(100, 125)); // the layout position
      expect(taps, 0, reason: 'nothing is drawn there any more');
      await tester.tapAt(drawn);
      expect(taps, 1);
    });

    testWidgets('layout does not change: the box keeps its size and its siblings stay',
        (tester) async {
      _fixView(tester);
      Widget app(double p) => MaterialApp(
            home: Column(children: [
              SlideOffBottom(progress: p, child: const SizedBox(key: child, height: 50)),
              const SizedBox(key: ValueKey('below'), height: 30),
            ]),
          );
      await tester.pumpWidget(app(0));
      final below = tester.getRect(find.byKey(const ValueKey('below')));
      final box = tester.getSize(find.byType(SlideOffBottom));

      await tester.pumpWidget(app(0.7));
      expect(tester.getSize(find.byType(SlideOffBottom)), box);
      expect(tester.getRect(find.byKey(const ValueKey('below'))), below);
    });
  });

  group('the floating pill\'s entrance', () {
    late _Probe probe;

    Future<void> pumpEntrance(
      WidgetTester tester, {
      required bool animate,
      bool reduceMotion = false,
    }) async {
      _fixView(tester);
      probe = _Probe();
      await tester.pumpWidget(MaterialApp(
        builder: (context, app) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: Stack(children: [
            app!,
            Positioned(
              left: 0,
              right: 0,
              bottom: 100,
              child: MiniPillEntrance(
                animate: animate,
                child: SizedBox(key: child, height: 52, child: CustomPaint(painter: probe)),
              ),
            ),
          ]),
        ),
        home: const SizedBox(),
      ));
    }

    const rest = Rect.fromLTWH(0, _screenHeight - 100 - 52, 400, 52);
    // From the pill's top to the bottom of the screen, plus the bleed.
    const distance = 100 + 52 + SlideOffBottom.bleed;

    final fades = find.ancestor(
      of: find.byKey(child),
      matching: find.byWidgetPredicate(
        (w) => w is Opacity || w is FadeTransition || w is AnimatedOpacity,
      ),
    );

    testWidgets('it starts fully below the bottom edge, so nothing pops in',
        (tester) async {
      await pumpEntrance(tester, animate: true);
      final r = tester.getRect(find.byKey(child));
      expect(r.top, greaterThanOrEqualTo(_screenHeight));
      expect(probe.paints, 0, reason: 'not drawn at all in the first frame');
    });

    testWidgets('it rises over 280 ms on easeOutCubic, without any opacity',
        (tester) async {
      await pumpEntrance(tester, animate: true);
      expect(fades, findsNothing);

      await tester.pump(const Duration(milliseconds: 140));
      // easeOutCubic(0.5) = 0.875, so 12.5 % of the way is left to go.
      expect(tester.getRect(find.byKey(child)).top,
          closeTo(rest.top + 0.125 * distance, 0.5));
      expect(fades, findsNothing);

      await tester.pump(const Duration(milliseconds: 140));
      expect(tester.getRect(find.byKey(child)), rest);
      expect(probe.paints, greaterThan(0));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(child)), rest);
    });

    testWidgets('when not floating it is in place in the first frame',
        (tester) async {
      await pumpEntrance(tester, animate: false);
      expect(tester.getRect(find.byKey(child)), rest);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('reduce motion: in place in the first frame', (tester) async {
      await pumpEntrance(tester, animate: true, reduceMotion: true);
      expect(tester.getRect(find.byKey(child)), rest);
    });
  });

  group('the mini player', () {
    testWidgets('the glass lens has no opacity above it', (tester) async {
      _fixView(tester);
      await tester.pumpWidget(ChangeNotifierProvider<MusicProvider>.value(
        value: _Fake(),
        child: MaterialApp(
          theme: GlassTheme.build(AccentColors.peach)
              .copyWith(splashFactory: NoSplash.splashFactory),
          // Above the navigator, as the overlay hosts it: no route transition
          // (which has its own fades) sits between the pill and the root.
          builder: (context, app) => Stack(children: [
            app!,
            const Positioned(left: 0, right: 0, bottom: 0, child: MiniPlayer()),
          ]),
          home: const SizedBox(),
        ),
      ));
      for (final ms in [0, 60, 120, 400]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(
          find.ancestor(
            of: find.byKey(const ValueKey('mini_player_lens')),
            matching: find.byWidgetPredicate(
              (w) => w is Opacity || w is FadeTransition || w is AnimatedOpacity,
            ),
          ),
          findsNothing,
          reason: 'after ${ms}ms',
        );
      }
    });
  });
}

class _Fake extends MusicProvider {
  @override
  Track? get currentTrack => Track(
        id: 'abcdefghijk',
        trackName: 'Glass track',
        artistName: 'Glass artist',
        albumName: 'Glass album',
        previewUrl: '',
      );
  @override
  bool get isPlaying => false;
  @override
  Duration get duration => const Duration(minutes: 3);
  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();
}
