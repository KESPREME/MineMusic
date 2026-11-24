import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/screens/song_transitions_screen.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';
import 'package:music_streaming_app/widgets/liquid_glass_pill.dart';
import 'package:music_streaming_app/widgets/liquid_switch.dart';
import 'package:music_streaming_app/widgets/mix_overlays.dart';
import 'package:music_streaming_app/widgets/thin_slider.dart';
import 'package:music_streaming_app/widgets/transition_chip.dart';
import 'package:music_streaming_app/widgets/transition_diagram.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// THE SCREENS THIS FILE PINS.
///
/// Song Transitions (the settings screen), the queue's chip, and what Now
/// Playing does while a mix runs. The motion rule is tested as a rule: every
/// visual is a function of the engine's progress, so it cannot drift from the
/// audio.

Future<TransitionSettings> _settings({
  bool enabled = false,
  TransitionStyle style = TransitionStyle.crossfade,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final s = TransitionSettings();
  await s.load();
  if (enabled) await s.setEnabled(true);
  await s.setStyle(style);
  return s;
}

Widget _app(Widget child) => MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: child,
    );

Future<void> _tall(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Track _track(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist',
      albumName: 'Album',
      previewUrl: '',
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('Song Transitions screen', () {
    testWidgets('transitions off: everything below the switch is asleep',
        (tester) async {
      await _tall(tester);
      final s = await _settings();
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));

      final style = find.text('AutoMix').first;
      await tester.tap(style, warnIfMissed: false);
      await tester.pump();
      expect(s.style, TransitionStyle.crossfade,
          reason: 'a dimmed control does not respond');

      await tester.tap(find.byType(LiquidSwitch).first);
      await tester.pump();
      expect(s.enabled, isTrue);
    });

    testWidgets('choosing AutoMix reveals its options and renames the length',
        (tester) async {
      await _tall(tester);
      final s = await _settings(enabled: true);
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));

      expect(find.text('Crossfade length'), findsOneWidget);
      expect(find.text('Match tempo'), findsNothing);

      await tester.tap(find.text('AutoMix').first);
      await tester.pump(const Duration(milliseconds: 400)); // the preview loops forever

      expect(s.style, TransitionStyle.automix);
      expect(find.text('Match tempo'), findsOneWidget);
      expect(find.text('Analyse on mobile data'), findsOneWidget);
      expect(find.text('Fallback length'), findsOneWidget,
          reason: 'in AutoMix the length is only a fallback');

      await tester.tap(find.text('Crossfade').first);
      await tester.pump(const Duration(milliseconds: 400)); // the preview loops forever
      expect(find.text('Match tempo'), findsNothing);
      expect(find.text('Crossfade length'), findsOneWidget);
    });

    testWidgets('the slider moves the length one whole second at a time',
        (tester) async {
      await _tall(tester);
      final s = await _settings(enabled: true);
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));
      expect(find.text('6 s'), findsOneWidget);

      await tester.drag(find.byType(ThinSlider), const Offset(2000, 0));
      await tester.pump(const Duration(milliseconds: 400)); // the preview loops forever
      expect(s.crossfadeSeconds, 12, reason: 'Apple Music\'s upper bound');
      expect(find.text('12 s'), findsWidgets);

      await tester.drag(find.byType(ThinSlider), const Offset(-4000, 0));
      await tester.pump(const Duration(milliseconds: 400)); // the preview loops forever
      expect(s.crossfadeSeconds, 1, reason: 'and its lower bound');
    });

    testWidgets('the independent options work with transitions off',
        (tester) async {
      await _tall(tester);
      final s = await _settings();
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));

      expect(s.sleepFade, isTrue);
      await tester.tap(find.text('Fade out for the sleep timer'));
      await tester.pump();
      expect(s.sleepFade, isFalse);

      expect(s.skipSilence, isFalse);
      await tester.tap(find.text('Skip silence'));
      await tester.pump();
      expect(s.skipSilence, isTrue);
    });

    testWidgets('album gapless is a visible, explained option', (tester) async {
      await _tall(tester);
      final s = await _settings(enabled: true);
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));
      expect(find.text('Transition between album tracks'), findsOneWidget);
      await tester.tap(find.text('Transition between album tracks'));
      await tester.pump();
      expect(s.crossfadeAlbums, isTrue);
    });

    test('the row summary names the state', () async {
      final s = await _settings();
      expect(SongTransitionsScreen.summary(s), 'Off');
      await s.setEnabled(true);
      expect(SongTransitionsScreen.summary(s), 'Crossfade · 6 s');
      await s.setStyle(TransitionStyle.automix);
      expect(SongTransitionsScreen.summary(s), 'AutoMix');
    });
  });

  group('Mix length (AutoMix)', () {
    testWidgets('Crossfade has no mix length; AutoMix has Quick, Balanced and Long',
        (tester) async {
      await _tall(tester);
      final s = await _settings(enabled: true);
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));
      expect(find.text('Mix length'), findsNothing);

      await tester.tap(find.text('AutoMix').first);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Mix length'), findsOneWidget);
      for (final l in const ['Quick', 'Balanced', 'Long']) {
        expect(find.text(l), findsOneWidget);
      }
      expect(s.mixLength, MixLength.balanced, reason: 'the default and the migration');
    });

    testWidgets('choosing one is stored and explained', (tester) async {
      await _tall(tester);
      final s = await _settings(enabled: true, style: TransitionStyle.automix);
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('16 beats, or 8-12 seconds'), findsOneWidget);

      await tester.tap(find.text('Quick'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(s.mixLength, MixLength.quick);
      expect(find.textContaining('8 beats, or 4-6 seconds'), findsOneWidget);
      final p = await SharedPreferences.getInstance();
      expect(p.getString(TransitionSettings.keyMixLength), 'quick');

      await tester.tap(find.text('Long'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(s.mixLength, MixLength.long);
      expect(find.textContaining('Otherwise Balanced'), findsOneWidget);
    });

    testWidgets('picking one never moves what is below it', (tester) async {
      await _tall(tester);
      final s = await _settings(enabled: true, style: TransitionStyle.automix);
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));
      await tester.pump(const Duration(milliseconds: 400));
      final before = tester.getTopLeft(find.text('Fallback length')).dy;
      for (final l in const ['Long', 'Quick', 'Balanced']) {
        await tester.tap(find.text(l));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.getTopLeft(find.text('Fallback length')).dy, before, reason: l);
      }
    });

    testWidgets('the slider stays, as the fallback', (tester) async {
      await _tall(tester);
      final s = await _settings(enabled: true, style: TransitionStyle.automix);
      await tester.pumpWidget(_app(SongTransitionsScreen(settings: s)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ThinSlider), findsOneWidget);
      expect(find.text('Fallback length'), findsOneWidget);
    });
  });

  group('the queue\'s AutoMix switch', () {
    test('is a fourth segment, only when asked for', () async {
      final s = await _settings();
      List<GlassSegment> segments({TransitionSettings? automix}) => queueControlSegments(
            shuffleActive: false,
            repeatActive: false,
            repeatOne: false,
            autoplayActive: false,
            onShuffle: () {},
            onRepeat: () {},
            onAutoplay: () {},
            automix: automix,
          );
      expect(segments().map((g) => g.semanticLabel), ['Shuffle', 'Repeat', 'Autoplay']);
      expect(segments(automix: s).map((g) => g.semanticLabel),
          ['Shuffle', 'Repeat', 'Autoplay', 'AutoMix']);
    });

    test('reads and writes the Song Transitions setting, nothing else', () async {
      final s = await _settings();
      List<GlassSegment> segments() => queueControlSegments(
            shuffleActive: false,
            repeatActive: false,
            repeatOne: false,
            autoplayActive: false,
            onShuffle: () {},
            onRepeat: () {},
            onAutoplay: () {},
            automix: s,
          );
      expect(segments().last.isActive, isFalse);

      segments().last.onTap();
      await pumpEventQueue();
      expect(s.isAutomix, isTrue);
      expect(segments().last.isActive, isTrue, reason: 'it reads the same setting back');
      final p = await SharedPreferences.getInstance();
      expect(p.getBool(TransitionSettings.keyEnabled), isTrue);
      expect(p.getString(TransitionSettings.keyStyle), 'automix');

      segments().last.onTap();
      await pumpEventQueue();
      expect(s.isAutomix, isFalse);
      expect(s.enabled, isFalse);
    });

    test('Settings and the queue agree whichever changes it', () async {
      final s = await _settings(enabled: true, style: TransitionStyle.automix);
      final seg = queueControlSegments(
        shuffleActive: false,
        repeatActive: false,
        repeatOne: false,
        autoplayActive: false,
        onShuffle: () {},
        onRepeat: () {},
        onAutoplay: () {},
        automix: s,
      ).last;
      expect(seg.isActive, isTrue, reason: 'AutoMix chosen in Settings shows in the queue');
      await s.setStyle(TransitionStyle.crossfade);
      final after = queueControlSegments(
        shuffleActive: false,
        repeatActive: false,
        repeatOne: false,
        autoplayActive: false,
        onShuffle: () {},
        onRepeat: () {},
        onAutoplay: () {},
        automix: s,
      ).last;
      expect(after.isActive, isFalse);
    });

    testWidgets('tapping it in the pill toggles AutoMix and the pill follows', (tester) async {
      final s = await _settings();
      await tester.pumpWidget(_app(Scaffold(
        body: Center(
          child: SizedBox(
            width: 320,
            child: ListenableBuilder(
              listenable: s,
              builder: (context, _) => LiquidGlassSegmented(
                height: 44,
                segments: queueControlSegments(
                  shuffleActive: false,
                  repeatActive: false,
                  repeatOne: false,
                  autoplayActive: false,
                  onShuffle: () {},
                  onRepeat: () {},
                  onAutoplay: () {},
                  automix: s,
                ),
              ),
            ),
          ),
        ),
      )));
      final label = find.bySemanticsLabel('AutoMix');
      expect(label, findsOneWidget);
      final before = tester.getSize(find.byType(LiquidGlassSegmented));

      await tester.tap(label);
      await tester.pump(const Duration(milliseconds: 400));
      expect(s.isAutomix, isTrue);
      expect(tester.getSize(find.byType(LiquidGlassSegmented)), before, reason: 'no layout shift');

      await tester.tap(label);
      await tester.pump(const Duration(milliseconds: 400));
      expect(s.isAutomix, isFalse);
    });
  });
  group('the preview', () {
    testWidgets('sweeps only while transitions are on', (tester) async {
      Widget diagram(bool enabled) => _app(Scaffold(
            body: TransitionDiagram(
                seconds: 6, style: TransitionStyle.crossfade, enabled: enabled),
          ));

      await tester.pumpWidget(diagram(false));
      expect(tester.hasRunningAnimations, isFalse,
          reason: 'a screen at rest costs nothing');

      await tester.pumpWidget(diagram(true));
      expect(tester.hasRunningAnimations, isTrue);

      await tester.pumpWidget(diagram(false));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('respects reduced motion', (tester) async {
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _app(const Scaffold(
          body: TransitionDiagram(
              seconds: 6, style: TransitionStyle.automix, enabled: true),
        )),
      ));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('the queue chip', () {
    test('steps Off -> Crossfade -> AutoMix -> Off', () async {
      final s = await _settings();
      var n = TransitionChip.next(s);
      expect((n.enabled, n.style), (true, TransitionStyle.crossfade));

      await s.setEnabled(true);
      n = TransitionChip.next(s);
      expect((n.enabled, n.style), (true, TransitionStyle.automix));

      await s.setStyle(TransitionStyle.automix);
      n = TransitionChip.next(s);
      expect(n.enabled, isFalse);
    });

    testWidgets('names its state and cycles on tap', (tester) async {
      final s = await _settings();
      await tester.pumpWidget(
          _app(Scaffold(body: Center(child: TransitionChip(settings: s)))));

      expect(find.text('Transitions'), findsOneWidget);
      await tester.tap(find.byType(TransitionChip));
      await tester.pumpAndSettle();
      expect(find.text('Crossfade · 6s'), findsOneWidget);
      await tester.tap(find.byType(TransitionChip));
      await tester.pumpAndSettle();
      expect(find.text('AutoMix'), findsOneWidget);
      await tester.tap(find.byType(TransitionChip));
      await tester.pumpAndSettle();
      expect(find.text('Transitions'), findsOneWidget);
      expect(s.enabled, isFalse);
    });

    testWidgets('a long press opens the full screen', (tester) async {
      await _tall(tester);
      final s = await _settings();
      await tester.pumpWidget(
          _app(Scaffold(body: Center(child: TransitionChip(settings: s)))));
      await tester.longPress(find.byType(TransitionChip));
      await tester.pumpAndSettle();
      expect(find.byType(SongTransitionsScreen), findsOneWidget);
    });
  });

  group('while a mix runs', () {
    final state = ValueNotifier<TransitionUiState>(TransitionUiState.idle);
    tearDown(() => state.value = TransitionUiState.idle);

    TransitionUiState fading(double p,
            {bool mix = false, bool handedOff = false, int spanMs = 6000}) =>
        TransitionUiState(
          phase: TransitionPhase.fading,
          progress: p,
          outgoingId: 'a',
          incomingId: 'b',
          isMix: mix,
          handedOff: handedOff,
          spanMs: spanMs,
        );

    double opacityOfArt(WidgetTester tester) =>
        tester.widget<Opacity>(find.descendant(
            of: find.byType(MixOutgoingArt), matching: find.byType(Opacity))).opacity;

    Widget art({bool reduceMotion = false}) => MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: _app(Scaffold(
            body: Stack(children: [
              MixOutgoingArt(
                state: state,
                trackFor: (id) => id == 'a' ? _track('a') : null,
                buildArt: (t) => Text('art ${t.id}'),
              ),
            ]),
          )),
        );

    // AM2: Apple's clip has the title switch in one step and the art and colour cross over in
    // the ~4 s after it. The old curve finished AT the handoff; this one starts there.
    test('the crossover starts at the handoff and takes ~4 s after it', () {
      expect(dissolveAt(0), 0);
      expect(dissolveAt(0.3), 0, reason: 'nothing before the title switches');
      expect(dissolveAt(0.5), 0);
      // A 20 s overlap: the handoff is at 10 s, 4 s later (0.7) the crossover is done.
      expect(dissolveAt(0.6, 20000), closeTo(0.5, 1e-9));
      expect(dissolveAt(0.7, 20000), closeTo(1, 1e-5));
      expect(dissolveAt(0.9, 20000), 1);
      // A 6 s overlap has 3 s after the handoff, so it takes those (it ends with the mix).
      expect(dissolveAt(0.75, 6000), closeTo(0.5, 1e-9));
      expect(dissolveAt(1, 6000), 1);
      // Without a length it takes the second half of the overlap.
      expect(dissolveAt(0.75), closeTo(0.5, 1e-9));
    });

    test('it never overshoots, never goes back, and is done by the end of any overlap', () {
      for (final span in <int>[0, 3000, 4000, 8000, 12000, 20000]) {
        var prev = -1.0;
        for (var i = 0; i <= 100; i++) {
          final v = dissolveAt(i / 100, span);
          expect(v, inInclusiveRange(0, 1));
          expect(v, greaterThanOrEqualTo(prev));
          prev = v;
        }
        expect(dissolveAt(1, span), 1, reason: 'span $span');
      }
    });

    testWidgets('nothing shows when nothing is mixing', (tester) async {
      await tester.pumpWidget(art());
      expect(find.text('art a'), findsNothing);
    });

    testWidgets('nothing shows before the handoff: the base layer still holds the outgoing song',
        (tester) async {
      await tester.pumpWidget(art());
      state.value = fading(0.3);
      await tester.pump();
      expect(find.text('art a'), findsNothing);
      state.value = fading(0.49);
      await tester.pump();
      expect(find.text('art a'), findsNothing);
    });

    testWidgets('from the handoff the outgoing art covers the base, then fades on the audio\'s progress',
        (tester) async {
      await tester.pumpWidget(art());
      state.value = fading(0.5, handedOff: true);
      await tester.pump();
      expect(find.text('art a'), findsOneWidget);
      expect(opacityOfArt(tester), closeTo(1.0, 0.01), reason: 'the swap underneath is not seen');

      state.value = fading(0.62, handedOff: true);
      await tester.pump();
      final early = opacityOfArt(tester);
      state.value = fading(0.8, handedOff: true);
      await tester.pump();
      final later = opacityOfArt(tester);
      expect(early, lessThan(1.0));
      expect(later, lessThan(early));

      state.value = fading(1.0, handedOff: true);
      await tester.pump();
      expect(opacityOfArt(tester), closeTo(0.0, 1e-6), reason: 'gone by the end of the mix');
    });

    testWidgets('and goes the moment the mix is over', (tester) async {
      await tester.pumpWidget(art());
      state.value = fading(0.7, handedOff: true);
      await tester.pump();
      state.value = TransitionUiState.idle;
      await tester.pump();
      expect(find.text('art a'), findsNothing);
    });

    testWidgets('a bailed mix removes it (no half-faded ghost)', (tester) async {
      await tester.pumpWidget(art());
      state.value = fading(0.6, handedOff: true);
      await tester.pump();
      state.value = const TransitionUiState(
          phase: TransitionPhase.bailing, outgoingId: 'a', progress: 0.6, handedOff: true);
      await tester.pump();
      expect(find.text('art a'), findsNothing);
    });

    testWidgets('an unknown outgoing track draws nothing, quietly', (tester) async {
      await tester.pumpWidget(_app(Scaffold(
        body: Stack(children: [
          MixOutgoingArt(
              state: state, trackFor: (_) => null, buildArt: (t) => Text(t.id)),
        ]),
      )));
      state.value = fading(0.6, handedOff: true);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('with reduced motion the art simply changes at the handoff', (tester) async {
      await tester.pumpWidget(art(reduceMotion: true));
      state.value = fading(0.6, handedOff: true);
      await tester.pump();
      expect(find.text('art a'), findsNothing);
    });

    group('the Mixing label', () {
      // The two times of the scrubber and the label in the space between them, as the player
      // lays them out.
      final host = GlobalKey();
      Widget scrubber({bool reduceMotion = false}) => MediaQuery(
            data: MediaQueryData(disableAnimations: reduceMotion),
            child: _app(Scaffold(
              body: Center(
                child: SizedBox(
                  width: 300,
                  child: Stack(
                    key: host,
                    alignment: Alignment.center,
                    children: [
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [Text('1:02'), Text('-2:48')],
                      ),
                      Positioned.fill(child: MixBadge(state: state)),
                    ],
                  ),
                ),
              ),
            )),
          );

      testWidgets('shows for a real mix during the overlap only, not for a plain fade',
          (tester) async {
        await tester.pumpWidget(scrubber());
        expect(find.text('Mixing'), findsNothing);

        state.value = fading(0.3, mix: false);
        await tester.pumpAndSettle();
        expect(find.text('Mixing'), findsNothing, reason: 'a crossfade needs no announcement');

        state.value = const TransitionUiState(
            phase: TransitionPhase.arming, outgoingId: 'a', incomingId: 'b', isMix: true);
        await tester.pumpAndSettle();
        expect(find.text('Mixing'), findsNothing, reason: 'not before the overlap begins');

        state.value = fading(0.0, mix: true);
        await tester.pumpAndSettle();
        expect(find.text('Mixing'), findsOneWidget, reason: 'from its first moment');

        state.value = fading(0.9, mix: true, handedOff: true);
        await tester.pumpAndSettle();
        expect(find.text('Mixing'), findsOneWidget, reason: 'to its last');

        state.value = TransitionUiState.idle;
        await tester.pumpAndSettle();
        expect(find.text('Mixing'), findsNothing);
      });

      testWidgets('takes no layout: the scrubber row is the same size with and without it',
          (tester) async {
        await tester.pumpWidget(scrubber());
        final rest = tester.getSize(find.byKey(host));
        final timeAt = tester.getTopLeft(find.text('1:02'));

        state.value = fading(0.3, mix: true);
        await tester.pumpAndSettle();
        expect(find.text('Mixing'), findsOneWidget);
        expect(tester.getSize(find.byKey(host)), rest);
        expect(tester.getTopLeft(find.text('1:02')), timeAt);
        // It sits between the two times, not over them.
        final box = tester.getRect(find.text('Mixing'));
        expect(box.left, greaterThan(tester.getRect(find.text('1:02')).right));
        expect(box.right, lessThan(tester.getRect(find.text('-2:48')).left));
      });

      testWidgets('fades in with Motion.fast', (tester) async {
        await tester.pumpWidget(scrubber());
        state.value = fading(0.3, mix: true);
        await tester.pump();
        await tester.pump(Motion.fast ~/ 2);
        final half = tester
            .widget<FadeTransition>(find.ancestor(
                of: find.text('Mixing'), matching: find.byType(FadeTransition)).first)
            .opacity
            .value;
        expect(half, inExclusiveRange(0.0, 1.0));
        await tester.pump(Motion.fast);
        final full = tester
            .widget<FadeTransition>(find.ancestor(
                of: find.text('Mixing'), matching: find.byType(FadeTransition)).first)
            .opacity
            .value;
        expect(full, 1.0);
      });

      testWidgets('with reduced motion it simply appears', (tester) async {
        await tester.pumpWidget(scrubber(reduceMotion: true));
        state.value = fading(0.3, mix: true);
        await tester.pump();
        await tester.pump();
        final fade = tester
            .widget<FadeTransition>(find.ancestor(
                of: find.text('Mixing'), matching: find.byType(FadeTransition)).first)
            .opacity
            .value;
        expect(fade, 1.0, reason: 'no animation: it is there at once');
      });
    });
  });
  group('JumpSmoother', () {
    Widget host(double v, {bool enabled = true, required List<double> seen}) =>
        _app(JumpSmoother(
          value: v,
          enabled: enabled,
          builder: (context, s) {
            seen.add(s);
            return const SizedBox();
          },
        ));

    testWidgets('ordinary progress passes straight through', (tester) async {
      final seen = <double>[];
      await tester.pumpWidget(host(0.10, seen: seen));
      await tester.pumpWidget(host(0.11, seen: seen));
      await tester.pumpWidget(host(0.12, seen: seen));
      expect(seen.last, 0.12);
    });

    testWidgets('a jump glides rather than snaps', (tester) async {
      final seen = <double>[];
      await tester.pumpWidget(host(0.97, seen: seen));
      await tester.pumpWidget(host(0.03, seen: seen));
      expect(seen.last, greaterThan(0.5),
          reason: 'the first frame is still near where it was');

      await tester.pump(const Duration(milliseconds: 120));
      final mid = seen.last;
      expect(mid, inExclusiveRange(0.03, 0.97));

      await tester.pump(const Duration(milliseconds: 400));
      expect(seen.last, closeTo(0.03, 1e-6));
    });

    testWidgets('a drag is never smoothed: the finger is the animation',
        (tester) async {
      final seen = <double>[];
      await tester.pumpWidget(host(0.1, enabled: false, seen: seen));
      await tester.pumpWidget(host(0.9, enabled: false, seen: seen));
      expect(seen.last, 0.9);
    });

    testWidgets('reduced motion jumps', (tester) async {
      final seen = <double>[];
      Widget h(double v) => MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: host(v, seen: seen),
          );
      await tester.pumpWidget(h(0.97));
      await tester.pumpWidget(h(0.03));
      expect(seen.last, 0.03);
    });
  });
}
