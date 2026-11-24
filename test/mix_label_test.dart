import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/widgets/mix_overlays.dart';

/// THE "MIXING" LABEL (AM2b).
///
/// Plain text in the scrubber times' own style, on their line, between them; no container. It
/// arrives (alpha and a 4 dp rise), shimmers softly while the mix runs, and leaves (alpha only).
/// It never takes layout, never reaches the seek track, and is a ticker only while a mix shows.

/// The scrubber times' style in the player: 12 sp, w600, white at 55 %.
final TextStyle _timeStyle = TextStyle(
  color: Colors.white.withValues(alpha: 0.55),
  fontSize: 12,
  fontWeight: FontWeight.w600,
  fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
  letterSpacing: 0.1,
);

const double _restAlpha = 0.55;

TransitionUiState _fading({bool mix = true}) => TransitionUiState(
      phase: TransitionPhase.fading,
      progress: 0.3,
      outgoingId: 'a',
      incomingId: 'b',
      isMix: mix,
      spanMs: 8000,
    );

void main() {
  final state = ValueNotifier<TransitionUiState>(TransitionUiState.idle);
  tearDown(() => state.value = TransitionUiState.idle);

  final host = GlobalKey();
  final track = GlobalKey();
  final times = GlobalKey();
  int parentBuilds = 0;

  /// The player's scrubber, as it lays it out: the seek track (a thin line in a taller box), and
  /// below it the row of the two times, pulled up 9 dp toward the track, with the label over it.
  Widget scrubber({bool reduceMotion = false, bool tickers = true}) {
    parentBuilds = 0;
    return MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: TickerMode(
                enabled: tickers,
                child: Builder(builder: (context) {
                  parentBuilds++;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 28,
                        child: Center(
                          child: SizedBox(key: track, height: 7, width: double.infinity),
                        ),
                      ),
                      Transform.translate(
                        offset: const Offset(0, -9),
                        child: Stack(
                          key: host,
                          alignment: Alignment.center,
                          children: [
                            Row(
                              key: times,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('1:02', style: _timeStyle),
                                Text('-2:48', style: _timeStyle),
                              ],
                            ),
                            Positioned.fill(child: MixLabel(state: state, style: _timeStyle)),
                          ],
                        ),
                      ),
                    ],
                  );
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder label() => find.text('Mixing');
  Text labelText(WidgetTester t) => t.widget<Text>(label());
  double restTop(WidgetTester t) => t.getTopLeft(find.text('1:02')).dy;

  /// The alpha the label is painted at, from whichever path paints it.
  double alphaOf(WidgetTester t) {
    final shader = find.descendant(of: find.byType(MixLabel), matching: find.byType(ShaderMask));
    if (shader.evaluate().isNotEmpty) return -1; // the sweep is running: its own test reads it
    return labelText(t).style!.color!.a;
  }

  Future<void> show(WidgetTester t) async {
    state.value = _fading();
    await t.pump();
  }

  group('what it is', () {
    testWidgets('plain text: no container, border, fill, glyph or opacity widget', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final inside = find.descendant(of: find.byType(MixLabel), matching: find.byWidgetPredicate((w) => true));
      final types = inside.evaluate().map((e) => e.widget.runtimeType.toString()).toSet();
      for (final banned in const [
        'Container',
        'DecoratedBox',
        'Material',
        'Ink',
        'Opacity',
        'AnimatedOpacity',
        'FadeTransition',
        'CustomPaint',
        'Icon',
        'Image',
        'BackdropFilter',
      ]) {
        expect(types, isNot(contains(banned)), reason: '$banned in the label');
      }
      expect(find.descendant(of: find.byType(MixLabel), matching: find.byType(Text)), findsOneWidget);
    });

    testWidgets('it wears the scrubber times\' style: typeface, size, weight, spacing, features',
        (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final mine = labelText(tester).style!;
      expect(mine.fontSize, _timeStyle.fontSize);
      expect(mine.fontWeight, _timeStyle.fontWeight);
      expect(mine.fontFamily, _timeStyle.fontFamily);
      expect(mine.letterSpacing, _timeStyle.letterSpacing);
      expect(mine.fontFeatures, _timeStyle.fontFeatures);
    });

    testWidgets('it shows for a real mix during the overlap only', (tester) async {
      await tester.pumpWidget(scrubber());
      expect(label(), findsNothing);

      state.value = _fading(mix: false);
      await tester.pump(const Duration(milliseconds: 400));
      expect(label(), findsNothing, reason: 'a plain fade needs no announcement');

      state.value = const TransitionUiState(
          phase: TransitionPhase.arming, outgoingId: 'a', incomingId: 'b', isMix: true);
      await tester.pump(const Duration(milliseconds: 400));
      expect(label(), findsNothing, reason: 'not before the overlap begins');

      state.value = _fading();
      await tester.pump(const Duration(milliseconds: 400));
      expect(label(), findsOneWidget, reason: 'from its first moment');

      state.value = TransitionUiState.idle;
      await tester.pump(const Duration(milliseconds: 400));
      expect(label(), findsNothing);
    });

    testWidgets('Semantics: a live region that says Mixing, only while it shows', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(scrubber());
      expect(find.bySemanticsLabel('Mixing'), findsNothing);
      await show(tester);
      await tester.pump(const Duration(milliseconds: 400));
      final node = tester.getSemantics(find.bySemanticsLabel('Mixing'));
      expect(node.label, 'Mixing');
      expect(node.flagsCollection.isLiveRegion, isTrue);
      handle.dispose();
    });
  });

  group('where it sits', () {
    testWidgets('on the times\' line, between them, clear of the seek track', (tester) async {
      await tester.pumpWidget(scrubber());
      final trackRect = tester.getRect(find.byKey(track));
      final first = tester.getRect(find.text('1:02'));
      final second = tester.getRect(find.text('-2:48'));
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final box = tester.getRect(label());

      expect(box.top, greaterThanOrEqualTo(first.top), reason: 'not above the times');
      expect(box.bottom, lessThanOrEqualTo(first.bottom + 0.01), reason: 'not below the times');
      expect(box.top - trackRect.bottom, greaterThanOrEqualTo(first.top - trackRect.bottom),
          reason: 'at least the gap to the track that the times have');
      expect(box.overlaps(trackRect), isFalse);
      expect(box.left, greaterThan(first.right));
      expect(box.right, lessThan(second.left));
      expect(box.center.dx, closeTo(tester.getRect(find.byKey(host)).center.dx, 0.5));
    });

    testWidgets('the text shares the times\' baseline', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.getRect(label()).height, tester.getRect(find.text('1:02')).height);
      expect(tester.getRect(label()).top, closeTo(tester.getRect(find.text('1:02')).top, 0.01));
    });

    testWidgets('it takes no layout: nothing moves, the row keeps its size', (tester) async {
      await tester.pumpWidget(scrubber());
      final size = tester.getSize(find.byKey(host));
      final a = tester.getTopLeft(find.text('1:02'));
      final b = tester.getTopLeft(find.text('-2:48'));
      final trackRect = tester.getRect(find.byKey(track));

      await show(tester);
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.getSize(find.byKey(host)), size);
        expect(tester.getTopLeft(find.text('1:02')), a);
        expect(tester.getTopLeft(find.text('-2:48')), b);
        expect(tester.getRect(find.byKey(track)), trackRect);
      }
      state.value = TransitionUiState.idle;
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getSize(find.byKey(host)), size);
      expect(tester.getTopLeft(find.text('1:02')), a);
    });

    testWidgets('a huge text scale shrinks the label rather than touching the times',
        (tester) async {
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2.5)),
        child: scrubber(),
      ));
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final box = tester.getRect(label());
      expect(box.left, greaterThanOrEqualTo(tester.getRect(find.text('1:02')).right));
      expect(box.right, lessThanOrEqualTo(tester.getRect(find.text('-2:48')).left));
    });
  });

  group('how it arrives and leaves', () {
    testWidgets('in: alpha 0 -> rest and a rise of 4 dp -> 0, Motion.normal, ease-out, no overshoot',
        (tester) async {
      await tester.pumpWidget(scrubber());
      final rest = restTop(tester);
      await show(tester); // first frame
      await tester.pump(const Duration(milliseconds: 1));
      expect(alphaOf(tester), lessThan(0.05));
      expect(tester.getTopLeft(label()).dy - rest, closeTo(mixLabelRisePx, 0.2));

      var lastAlpha = 0.0;
      var lastRise = mixLabelRisePx + 1;
      for (var ms = 11; ms <= Motion.normal.inMilliseconds - 11; ms += 11) {
        await tester.pump(const Duration(milliseconds: 11));
        final a = alphaOf(tester);
        final rise = tester.getTopLeft(label()).dy - rest;
        expect(a, greaterThanOrEqualTo(lastAlpha), reason: 'alpha only rises');
        expect(a, lessThanOrEqualTo(_restAlpha + 1e-9), reason: 'no overshoot');
        expect(rise, lessThanOrEqualTo(lastRise), reason: 'it only rises');
        expect(rise, greaterThanOrEqualTo(-1e-9), reason: 'never above its place');
        lastAlpha = a;
        lastRise = rise;
      }
      await tester.pump(const Duration(milliseconds: 40));
      expect(tester.getTopLeft(label()).dy, closeTo(rest, 0.01));
    });

    testWidgets('the arrival is an ease-out: most of it happens early', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(Motion.normal ~/ 2);
      expect(alphaOf(tester), greaterThan(_restAlpha * 0.7));
    });

    testWidgets('out: alpha to 0 over Motion.fast, ease-in, no movement', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final rest = restTop(tester);
      state.value = TransitionUiState.idle;
      await tester.pump();

      var last = 1.0;
      for (var ms = 0; ms < Motion.fast.inMilliseconds - 20; ms += 10) {
        await tester.pump(const Duration(milliseconds: 10));
        if (label().evaluate().isEmpty) break;
        final a = alphaOf(tester);
        expect(a, lessThanOrEqualTo(last + 1e-9), reason: 'alpha only falls');
        expect(tester.getTopLeft(label()).dy, closeTo(rest, 0.01), reason: 'leaving does not move');
        last = a;
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(label(), findsNothing);
    });

    testWidgets('leaving is an ease-in: it lingers before it falls', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      state.value = TransitionUiState.idle;
      await tester.pump();
      await tester.pump(Motion.fast ~/ 2);
      // The sweep's shader path ended with the mix: this is the plain path at its eased alpha.
      expect(alphaOf(tester), greaterThan(_restAlpha * 0.5));
    });

    testWidgets('with reduced motion it appears and disappears at once, with no rise', (tester) async {
      await tester.pumpWidget(scrubber(reduceMotion: true));
      final rest = restTop(tester);
      await show(tester);
      expect(label(), findsOneWidget);
      expect(alphaOf(tester), closeTo(_restAlpha, 1e-9));
      expect(tester.getTopLeft(label()).dy, closeTo(rest, 0.01));
      expect(tester.binding.transientCallbackCount, 0, reason: 'no sweep, no ticker');
      expect(find.descendant(of: find.byType(MixLabel), matching: find.byType(ShaderMask)), findsNothing);

      state.value = TransitionUiState.idle;
      await tester.pump();
      expect(label(), findsNothing);
    });
  });

  group('the sweep', () {
    testWidgets('runs once the label has arrived, as a highlight through the letters', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.descendant(of: find.byType(MixLabel), matching: find.byType(ShaderMask)), findsNothing,
          reason: 'not while it is still arriving');
      await tester.pump(Motion.normal);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.descendant(of: find.byType(MixLabel), matching: find.byType(ShaderMask)), findsOneWidget);
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // It is a loop: a sweep, a rest, a sweep.
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.descendant(of: find.byType(MixLabel), matching: find.byType(ShaderMask)),
            findsOneWidget);
      }
    });

    testWidgets('the player is not rebuilt per frame: only the label repaints', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 500));
      final before = parentBuilds;
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(microseconds: 8333));
      }
      expect(parentBuilds, before, reason: 'the host builder ran again while the label shimmered');
      // And the engine's per-tick samples during a mix do not rebuild anything either.
      for (var i = 0; i < 50; i++) {
        state.value = TransitionUiState(
            phase: TransitionPhase.fading,
            progress: 0.3 + i / 100,
            outgoingId: 'a',
            incomingId: 'b',
            isMix: true,
            spanMs: 8000);
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(parentBuilds, before);
    });

    test('the band is 1.15 times the text alpha, once, and crosses left to right', () {
      const base = Colors.white;
      const alpha = 0.55;
      final mid = mixLabelSweep(base: base, alpha: alpha, cycle: 0.5 * 1.6 / 3.0);
      expect(mid.colors.length, 3);
      expect(mid.colors[0].a, closeTo(alpha, 1e-6));
      expect(mid.colors[1].a, closeTo(alpha * mixLabelBandBoost, 1e-6));
      expect(mid.colors[2].a, closeTo(alpha, 1e-6));
      expect(mid.stops![1], closeTo(0.5, 0.02), reason: 'halfway through the sweep it is mid-label');

      double centre(double cycle) => mixLabelSweep(base: base, alpha: alpha, cycle: cycle).stops![1];
      var last = -1.0;
      for (var c = 0.0; c <= 1.6 / 3.0; c += 0.02) {
        expect(centre(c), greaterThanOrEqualTo(last));
        last = centre(c);
      }
      // The rest of the cycle: the band is off the right edge and the label shows plain.
      for (final c in const [0.6, 0.8, 0.99]) {
        final rest = mixLabelSweep(base: base, alpha: alpha, cycle: c);
        expect(rest.stops, <double>[1.0, 1.0, 1.0]);
      }
      // The sweep takes 1.6 s of a 3.0 s cycle.
      expect(mixLabelSweepMs, 1600);
      expect(mixLabelSweepMs + mixLabelRestMs, 3000);
    });

    testWidgets('it stops when the mix ends: no ticker is left running', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      state.value = TransitionUiState.idle;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(label(), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('it stops while the route is covered (TickerMode off) and resumes with it',
        (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpWidget(scrubber(tickers: false));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, 0, reason: 'a covered player animates nothing');

      await tester.pumpWidget(scrubber());
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, greaterThan(0));
    });

    testWidgets('it is not a ticker with no mix, and not before the first one', (tester) async {
      await tester.pumpWidget(scrubber());
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(seconds: 5));
      expect(tester.binding.transientCallbackCount, 0);
    });
  });

  testWidgets('disposing the label mid-mix leaves no ticker and no listener', (tester) async {
    await tester.pumpWidget(scrubber());
    await show(tester);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
    expect(tester.binding.transientCallbackCount, 0);
    // The engine goes on publishing: nothing listens.
    state.value = TransitionUiState.idle;
    state.value = _fading();
  });
}
