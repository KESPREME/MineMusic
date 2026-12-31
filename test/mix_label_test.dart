import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/tokens/m3_motion.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/widgets/mix_overlays.dart';
import 'package:music_streaming_app/widgets/transition_glyph.dart';

/// THE "MIXING" LABEL (AM2b, AM4-C).
///
/// The AutoMix glyph and the word, in the scrubber times' own style, on their line, between them;
/// no container. It arrives (alpha and a 4 dp rise), a soft light band with a blurred halo behind
/// it sweeps left to right through glyph and word while the mix runs, and it leaves (alpha only).
/// It never takes layout, never reaches the seek track, and holds the ambient clock only while a
/// mix shows (no vsync ticker: invariant 18).

/// The scrubber times' style in the player: 12 sp, w600, white at 55 %.
final TextStyle _timeStyle = TextStyle(
  color: Colors.white.withValues(alpha: 0.55),
  fontSize: 12,
  fontWeight: FontWeight.w600,
  fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
  letterSpacing: 0.1,
);

const double _restAlpha = 0.55;

TransitionUiState _fading({bool mix = true, double progress = 0.3, bool gone = false}) => TransitionUiState(
      outgoingGone: gone,
      phase: TransitionPhase.fading,
      progress: progress,
      outgoingId: 'a',
      incomingId: 'b',
      isMix: mix,
      spanMs: 8000,
    );

/// The alpha of [g] at [x] (0..1 across its box), as the shader paints it: clamped outside the
/// first and last stop, linear between.
double _alphaAt(LinearGradient g, double x) {
  final stops = g.stops!;
  final colors = g.colors;
  if (x <= stops.first) return colors.first.a;
  if (x >= stops.last) return colors.last.a;
  for (var i = 0; i < stops.length - 1; i++) {
    if (x >= stops[i] && x <= stops[i + 1]) {
      final span = stops[i + 1] - stops[i];
      if (span == 0) return colors[i + 1].a;
      final u = (x - stops[i]) / span;
      return colors[i].a + (colors[i + 1].a - colors[i].a) * u;
    }
  }
  return colors.last.a;
}

/// The glow's alpha at [f] (0..1 across the LABEL) for a glow box that is [margin] wider each side.
double _glowAt(LinearGradient g, double f, {required double width, required double margin}) =>
    _alphaAt(g, ((margin + f * width) / (width + 2 * margin)).clamp(0.0, 1.0));

void main() {
  test('the art and colour cross over from where the handoff really was', () {
    expect(dissolveAt(0.46, 20000, 0.47), 0);
    // 4 s of 20 s after the handoff at 0.47.
    expect(dissolveAt(0.57, 20000, 0.47), closeTo(0.5, 1e-9));
    expect(dissolveAt(0.67, 20000, 0.47), closeTo(1, 1e-5));
    // A handoff at the very end leaves no window: done, not NaN.
    expect(dissolveAt(1, 20000, 1), 1);
    // Material You's: under way at once, over in 1.2 s of the 20.
    double quick(double p) =>
        dissolveAt(p, 20000, 0.47, M3Motion.mixCoverMs, M3Motion.mixCover);
    expect(quick(0.47), 0);
    expect(quick(0.47 + 0.3 / 20), greaterThan(0.35));
    expect(quick(0.47 + 1.2 / 20), closeTo(1, 1e-6));
  });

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
                          clipBehavior: Clip.none,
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

  // The parts of the label, by key: the word, its blurred copy, the glyph, the glyph + word row.
  Finder label() => find.byKey(const ValueKey<String>('mix-label'));
  Finder glowWord() => find.byKey(const ValueKey<String>('mix-glow'));
  Finder glyph() => find.byKey(const ValueKey<String>('mix-glyph'));
  Finder whole() => find.byKey(const ValueKey<String>('mix-label-row'));
  Finder inLabel(Finder f) => find.descendant(of: find.byType(MixLabel), matching: f);

  Text labelText(WidgetTester t) => t.widget<Text>(label());
  double restTop(WidgetTester t) => t.getTopLeft(find.text('1:02')).dy;

  // The label's own gradients, as it would hand them to the shaders now (test hooks).
  dynamic probe(WidgetTester t) => t.state(find.byType(MixLabel));
  LinearGradient sweepNow(WidgetTester t) => probe(t).debugSweep as LinearGradient;
  LinearGradient glowNow(WidgetTester t) => probe(t).debugGlow as LinearGradient;

  /// The alpha the label is painted at at rest (the band's flanks): rest alpha x presence.
  double alphaOf(WidgetTester t) => sweepNow(t).colors.first.a;

  TransitionGlyphPainter painterOf(WidgetTester t, [Finder? which]) =>
      t.widget<CustomPaint>(which ?? glyph()).painter! as TransitionGlyphPainter;

  Future<void> show(WidgetTester t, {double progress = 0.3}) async {
    state.value = _fading(progress: progress);
    await t.pump();
  }

  /// Past the arrival (Motion.normal), with the sweep running.
  Future<void> arrive(WidgetTester t) async {
    await show(t);
    await t.pump(Motion.normal);
    await t.pump(const Duration(milliseconds: 5));
  }

  group('what it is', () {
    testWidgets('the glyph and the word: no container, border, fill, icon or opacity widget',
        (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final types = inLabel(find.byWidgetPredicate((w) => true))
          .evaluate()
          .map((e) => e.widget.runtimeType.toString())
          .toSet();
      for (final banned in const [
        'Container',
        'DecoratedBox',
        'Material',
        'Ink',
        'Opacity',
        'AnimatedOpacity',
        'FadeTransition',
        'Icon',
        'Image',
        'BackdropFilter',
        'ImageFiltered',
        'ClipRRect',
        'PhysicalModel',
      ]) {
        expect(types, isNot(contains(banned)), reason: '$banned in the label');
      }
      expect(inLabel(find.byType(Text)).evaluate().length, lessThanOrEqualTo(2),
          reason: 'the word, and at most its blurred glow copy');
      expect(label(), findsOneWidget);
      expect(glyph(), findsOneWidget);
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
      expect(glyph(), findsNothing);
    });

    testWidgets('Semantics: one live region that says Mixing, only while it shows; the glyph is excluded',
        (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(scrubber());
      expect(find.bySemanticsLabel('Mixing'), findsNothing);
      await show(tester);
      await tester.pump(const Duration(milliseconds: 400));
      final node = tester.getSemantics(find.bySemanticsLabel('Mixing'));
      expect(node.label, 'Mixing');
      expect(node.flagsCollection.isLiveRegion, isTrue);
      // Mid-sweep too (the glow copy is a second Text: it must not speak).
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.bySemanticsLabel('Mixing'), findsOneWidget);
      handle.dispose();
    });
  });

  group('the glyph', () {
    testWidgets('comes before the word, no taller than the time digits, 4-5 dp gap', (tester) async {
      await tester.pumpWidget(scrubber());
      final times1 = tester.getRect(find.text('1:02'));
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final g = tester.getRect(glyph());
      final w = tester.getRect(label());

      expect(g.right, lessThan(w.left), reason: 'before the word');
      expect(w.left - g.right, inInclusiveRange(4.0, 5.0), reason: 'the gap');
      expect(g.height, lessThanOrEqualTo(times1.height + 0.01), reason: 'no taller than the times');
      expect(g.top, greaterThanOrEqualTo(times1.top - 0.01));
      expect(g.bottom, lessThanOrEqualTo(times1.bottom + 0.01));
      expect(g.center.dy, closeTo(w.center.dy, 0.5), reason: 'on the word\'s line');
    });

    testWidgets('it is the AutoMix glyph, in the text\'s colour', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final p = painterOf(tester);
      final text = labelText(tester).style!.color!;
      expect(p.color.toARGB32() & 0xFFFFFF, text.toARGB32() & 0xFFFFFF);
      expect(p.blurSigma, 0, reason: 'the sharp glyph is not blurred');
    });

    testWidgets('its waves follow the mix progress and hold their place while it leaves',
        (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester, progress: 0.2);
      await tester.pump(const Duration(milliseconds: 300));
      expect(painterOf(tester).overlapOf!(), closeTo(0.2, 1e-9));

      state.value = _fading(progress: 0.8);
      await tester.pump(const Duration(milliseconds: 30));
      expect(painterOf(tester).overlapOf!(), closeTo(0.8, 1e-9));

      state.value = TransitionUiState.idle;
      await tester.pump();
      await tester.pump(Motion.fast ~/ 2);
      expect(painterOf(tester).overlapOf!(), closeTo(0.8, 1e-9),
          reason: 'the rings do not snap apart while the label fades');
    });

    testWidgets('with reduced motion the glyph is static: resting overlap, no repaint feed',
        (tester) async {
      await tester.pumpWidget(scrubber(reduceMotion: true));
      await show(tester, progress: 0.2);
      final p = painterOf(tester);
      expect(p.overlapOf, isNull);
      expect(p.overlap, 1.0);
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
      final box = tester.getRect(whole());

      expect(box.top, greaterThanOrEqualTo(first.top), reason: 'not above the times');
      expect(box.bottom, lessThanOrEqualTo(first.bottom + 0.01), reason: 'not below the times');
      expect(box.top - trackRect.bottom, greaterThanOrEqualTo(first.top - trackRect.bottom),
          reason: 'at least the gap to the track that the times have');
      expect(box.overlaps(trackRect), isFalse);
      expect(box.left, greaterThan(first.right));
      expect(box.right, lessThan(second.left));
      expect(box.center.dx, closeTo(tester.getRect(find.byKey(host)).center.dx, 0.5));
    });

    testWidgets('the word shares the times\' baseline', (tester) async {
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
      final box = tester.getRect(whole());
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
      final glyphToWord = tester.getTopLeft(glyph()).dy - tester.getTopLeft(label()).dy;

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
      expect(tester.getTopLeft(glyph()).dy - tester.getTopLeft(label()).dy, closeTo(glyphToWord, 1e-6),
          reason: 'the glyph rises with the word');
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
      expect(alphaOf(tester), greaterThan(_restAlpha * 0.5));
    });

    testWidgets('with reduced motion it appears and disappears at once: glyph and word, static, no glow',
        (tester) async {
      await tester.pumpWidget(scrubber(reduceMotion: true));
      final rest = restTop(tester);
      await show(tester);
      expect(label(), findsOneWidget);
      expect(glyph(), findsOneWidget);
      expect(alphaOf(tester), closeTo(_restAlpha, 1e-9));
      expect(tester.getTopLeft(label()).dy, closeTo(rest, 0.01));
      expect(tester.binding.transientCallbackCount, 0, reason: 'no ticker');
      await tester.pump(const Duration(seconds: 3));
      expect(AmbientClock.instance.holders, 0, reason: 'no sweep: the ambient clock is not held');
      expect(glowWord(), findsNothing, reason: 'no glow');
      // Flat for good: the band never leaves the rest.
      expect(sweepNow(tester).stops, <double>[0.0, 0.0, 0.0]);

      state.value = TransitionUiState.idle;
      await tester.pump();
      expect(label(), findsNothing);
    });
  });

  group('the sweep and its glow', () {
    testWidgets('they start once the label has arrived: glyph and word together', (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(AmbientClock.instance.holders, 0, reason: 'not while it is still arriving');
      expect(glowWord(), findsNothing);

      await tester.pump(Motion.normal);
      await tester.pump(const Duration(milliseconds: 100));
      expect(AmbientClock.instance.holders, 1);
      expect(glowWord(), findsOneWidget);
      // One layer holds the sharp pair and its glow: a single RepaintBoundary.
      final boundary = inLabel(find.byType(RepaintBoundary));
      expect(boundary, findsOneWidget);
      expect(find.descendant(of: boundary, matching: label()), findsOneWidget);
      expect(find.descendant(of: boundary, matching: glyph()), findsOneWidget);
      expect(find.descendant(of: boundary, matching: glowWord()), findsOneWidget);

      // It is a loop: a sweep, a rest, a sweep.
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(AmbientClock.instance.holders, 1);
        expect(glowWord(), findsOneWidget);
      }
    });

    testWidgets('the band crosses glyph then word, left to right: sampled at three moments',
        (tester) async {
      await tester.pumpWidget(scrubber());
      await arrive(tester);
      // Sweep time since the loop began: ~0.5 s, ~0.7 s, ~0.9 s.
      await tester.pump(const Duration(milliseconds: 500));
      final a = sweepNow(tester).stops![1];
      await tester.pump(const Duration(milliseconds: 200));
      final b = sweepNow(tester).stops![1];
      await tester.pump(const Duration(milliseconds: 200));
      final c = sweepNow(tester).stops![1];
      expect(a, inExclusiveRange(0.0, 1.0));
      expect(c, inExclusiveRange(0.0, 1.0));
      expect(b, greaterThan(a));
      expect(c, greaterThan(b));

      // The glyph sits in the label's left part, the word to its right: the band reaches the
      // glyph's centre before the word's.
      final row = tester.getRect(whole());
      final glyphX = (tester.getRect(glyph()).center.dx - row.left) / row.width;
      final wordX = (tester.getRect(label()).center.dx - row.left) / row.width;
      expect(glyphX, lessThan(wordX));
    });

    testWidgets('the glow is the blurred copy of glyph and word, white, under the sharp pair, '
        'inside the label\'s bounds plus the blur radius', (tester) async {
      await tester.pumpWidget(scrubber());
      await arrive(tester);

      const blur = MaskFilter.blur(BlurStyle.normal, mixLabelGlowSigma);
      final word = tester.widget<Text>(glowWord());
      expect(word.style!.foreground!.maskFilter, blur);
      expect(word.data, 'Mixing');
      final glowGlyph = find.descendant(
          of: inLabel(find.byType(ShaderMask)).first, matching: find.byType(CustomPaint));
      final blurred = tester
          .widgetList<CustomPaint>(inLabel(find.byType(CustomPaint)))
          .map((c) => c.painter)
          .whereType<TransitionGlyphPainter>()
          .where((p) => p.blurSigma > 0)
          .toList();
      expect(glowGlyph, findsWidgets);
      expect(blurred, hasLength(1));
      expect(blurred.single.blurSigma, mixLabelGlowSigma);
      expect(mixLabelGlowSigma, inInclusiveRange(3.0, 4.0));

      // Same geometry as the sharp copy, plus the margin all round, and nothing beyond it.
      final sharp = tester.getRect(whole());
      final mask = find.ancestor(of: glowWord(), matching: find.byType(ShaderMask)).first;
      final box = tester.getRect(mask);
      expect(box.left, closeTo(sharp.left - mixLabelGlowMarginX, 0.01));
      expect(box.right, closeTo(sharp.right + mixLabelGlowMarginX, 0.01));
      expect(box.top, closeTo(sharp.top - mixLabelGlowMarginY, 0.01));
      expect(box.bottom, closeTo(sharp.bottom + mixLabelGlowMarginY, 0.01));
      expect(tester.getRect(glowWord()).size, tester.getRect(label()).size);
      expect(mixLabelGlowMarginX, greaterThanOrEqualTo(3 * mixLabelGlowSigma));

      // Underneath: the glow layer comes before the sharp one in paint order.
      final order = inLabel(find.byType(ShaderMask)).evaluate().map((e) => e.widget).toList();
      expect(order, hasLength(2));
      expect(find.descendant(of: find.byWidget(order.first), matching: glowWord()), findsOneWidget);
      expect(find.descendant(of: find.byWidget(order.last), matching: label()), findsOneWidget);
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
        state.value = _fading(progress: 0.3 + i / 100);
        await tester.pump(const Duration(milliseconds: 30));
      }
      expect(parentBuilds, before);
    });

    test('the band lifts the text to full alpha from its resting alpha, and crosses left to right', () {
      const rest = 0.55;
      final mid = mixLabelSweep(rest: rest, presence: 1.0, cycle: 0.5 * 1.6 / 2.8);
      expect(mid.colors.length, 3);
      expect(mid.colors[0].a, closeTo(rest, 1e-6));
      expect(mid.colors[1].a, closeTo(1.0, 1e-6), reason: 'the band is at full alpha');
      expect(mid.colors[2].a, closeTo(rest, 1e-6));
      expect(mid.stops![1], inExclusiveRange(0.3, 0.8), reason: 'halfway through it is mid-label');

      // While the label is arriving or leaving the band rides its presence.
      final half = mixLabelSweep(rest: rest, presence: 0.5, cycle: 0.5 * 1.6 / 2.8);
      expect(half.colors[0].a, closeTo(rest * 0.5, 1e-6));
      expect(half.colors[1].a, closeTo(0.5, 1e-6));

      double centre(double cycle) =>
          mixLabelSweep(rest: rest, presence: 1.0, cycle: cycle).stops![1];
      var last = -1.0;
      for (var c = 0.0; c <= 1.6 / 2.8; c += 0.01) {
        expect(centre(c), greaterThanOrEqualTo(last));
        last = centre(c);
      }
      // It starts off the left edge and, after the sweep, waits off the right edge.
      expect(mixLabelSweep(rest: rest, presence: 1.0, cycle: 0.0).stops, <double>[0.0, 0.0, 0.0]);
      for (final c in const [0.6, 0.8, 0.99]) {
        expect(mixLabelSweep(rest: rest, presence: 1.0, cycle: c).stops, <double>[1.0, 1.0, 1.0],
            reason: 'rest: plain label');
      }
      // The sweep takes 1.6 s of a 2.8 s cycle, on an ease-in-out (slow at both ends).
      expect(mixLabelSweepMs, 1600);
      expect(mixLabelSweepMs + mixLabelRestMs, 2800);
      final early = mixLabelBandCentre(0.1 * 1.6 / 2.8);
      final late = mixLabelBandCentre(0.9 * 1.6 / 2.8);
      final start = mixLabelBandCentre(0.0);
      final end = mixLabelBandCentre(1.6 / 2.8);
      expect(early - start, lessThan(0.1 * (end - start)), reason: 'eases in');
      expect(end - late, lessThan(0.1 * (end - start)), reason: 'eases out');
    });

    test('the glow follows the band: brightest at it, fading behind it over ~0.35, none ahead',
        () {
      const w = 60.0;
      const m = mixLabelGlowMarginX;
      LinearGradient glowAt(double cycle, [double presence = 1.0]) =>
          mixLabelGlow(presence: presence, cycle: cycle, labelWidth: w, marginX: m);

      for (final cycle in const [0.2, 0.26, 0.31]) {
        final c = mixLabelBandCentre(cycle);
        expect(c, inExclusiveRange(0.05, 0.95), reason: 'the band is inside the label');
        final g = glowAt(cycle);
        double at(double f) => _glowAt(g, f, width: w, margin: m);
        expect(at(c), closeTo(mixLabelGlowAlpha, 1e-6), reason: 'the peak is at the band');
        expect(mixLabelGlowAlpha, inInclusiveRange(0.35, 0.5));
        expect(at(c - 0.175), closeTo(mixLabelGlowAlpha / 2, 0.02), reason: 'halfway down behind');
        expect(at(c - 0.35), closeTo(0.0, 1e-6), reason: 'gone ~0.35 behind');
        expect(at(c - 0.5), 0.0);
        expect(at(c + 0.12), 0.0, reason: 'nothing ahead of the band');
        // And the peak is the maximum anywhere.
        for (var f = -0.2; f <= 1.2; f += 0.02) {
          expect(at(f), lessThanOrEqualTo(mixLabelGlowAlpha + 1e-9));
        }
      }

      // Its alpha follows the label's presence while it arrives or leaves.
      final c = mixLabelBandCentre(0.26);
      expect(_glowAt(glowAt(0.26, 0.5), c, width: w, margin: m), closeTo(mixLabelGlowAlpha / 2, 1e-6));

      // The glow moves with the band, left to right.
      double peakAt(double cycle) {
        final g = glowAt(cycle);
        var best = -1.0;
        var bestX = 0.0;
        for (var f = -0.3; f <= 1.3; f += 0.005) {
          final a = _glowAt(g, f, width: w, margin: m);
          if (a > best + 1e-12) {
            best = a;
            bestX = f;
          }
        }
        return bestX;
      }

      expect(peakAt(0.22), lessThan(peakAt(0.27)));
      expect(peakAt(0.27), lessThan(peakAt(0.31)));

      // None at the start of the sweep and none through the rest: no glow when no band.
      for (final cycle in const [0.0, 0.6, 0.8, 0.99]) {
        final g = glowAt(cycle);
        for (var x = 0.0; x <= 1.0; x += 0.01) {
          expect(_alphaAt(g, x), 0.0, reason: 'cycle $cycle, x $x');
        }
      }
    });

    testWidgets('the live glow follows the live band', (tester) async {
      await tester.pumpWidget(scrubber());
      await arrive(tester);
      for (final ms in const [500, 200, 200]) {
        await tester.pump(Duration(milliseconds: ms));
        final band = sweepNow(tester).stops![1];
        final g = glowNow(tester);
        final row = tester.getRect(whole());
        expect(g.stops, isNotNull);
        final peak = _glowAt(g, band, width: row.width, margin: mixLabelGlowMarginX);
        expect(peak, closeTo(mixLabelGlowAlpha * (alphaOf(tester) / _restAlpha), 0.03));
      }
    });

    testWidgets('it stops when the mix ends: the clock is let go, no ticker is left running',
        (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 700));
      expect(AmbientClock.instance.holders, 1);

      state.value = TransitionUiState.idle;
      await tester.pump();
      expect(AmbientClock.instance.holders, 0, reason: 'the sweep stops with the mix');
      await tester.pump(const Duration(milliseconds: 400));
      expect(label(), findsNothing);
      expect(AmbientClock.instance.holders, 0);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('it never uses a vsync ticker for the loop', (tester) async {
      await tester.pumpWidget(scrubber());
      await arrive(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(AmbientClock.instance.holders, 1);
      expect(tester.binding.transientCallbackCount, 0,
          reason: 'invariant 18: the loop rides the shared ambient clock');
    });

    testWidgets('it stops while the route is covered (TickerMode off) and resumes with it',
        (tester) async {
      await tester.pumpWidget(scrubber());
      await show(tester);
      await tester.pump(const Duration(milliseconds: 700));
      expect(AmbientClock.instance.holders, 1);

      await tester.pumpWidget(scrubber(tickers: false));
      await tester.pump(const Duration(milliseconds: 100));
      expect(AmbientClock.instance.holders, 0, reason: 'a covered player animates nothing');
      expect(tester.binding.transientCallbackCount, 0);

      await tester.pumpWidget(scrubber());
      await tester.pump(const Duration(milliseconds: 100));
      expect(AmbientClock.instance.holders, 1);
    });

    testWidgets('it is not a clock holder with no mix, and not before the first one', (tester) async {
      await tester.pumpWidget(scrubber());
      expect(AmbientClock.instance.holders, 0);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pump(const Duration(seconds: 5));
      expect(AmbientClock.instance.holders, 0);
    });

    testWidgets('each mix starts its sweep from the left edge', (tester) async {
      await tester.pumpWidget(scrubber());
      await arrive(tester);
      await tester.pump(const Duration(milliseconds: 1500));
      state.value = TransitionUiState.idle;
      await tester.pump(const Duration(milliseconds: 400));
      expect(AmbientClock.instance.holders, 0);

      await show(tester);
      await tester.pump(Motion.normal);
      await tester.pump(const Duration(milliseconds: 30));
      expect(sweepNow(tester).stops![1], lessThan(0.1), reason: 'the band begins off the left edge');
    });
  });

  testWidgets('disposing the label mid-mix leaves no ticker, no clock hold and no listener',
      (tester) async {
    await tester.pumpWidget(scrubber());
    await show(tester);
    await tester.pump(const Duration(milliseconds: 700));
    expect(AmbientClock.instance.holders, 1);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
    expect(tester.binding.transientCallbackCount, 0);
    expect(AmbientClock.instance.holders, 0);
    // The engine goes on publishing: nothing listens.
    state.value = TransitionUiState.idle;
    state.value = _fading();
  });

  testWidgets('the label leaves when the outgoing song is gone, though the mix is still on', (tester) async {
    await tester.pumpWidget(scrubber(reduceMotion: true));
    state.value = _fading(progress: 0.9);
    await tester.pump();
    expect(label(), findsOneWidget);
    state.value = _fading(progress: 1.0, gone: true);
    await tester.pump();
    expect(label(), findsNothing);
    state.value = TransitionUiState.idle;
    await tester.pump();
  });
}
