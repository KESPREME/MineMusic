import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/widgets/mix_overlays.dart';
import 'package:music_streaming_app/widgets/transition_glyph.dart';
import 'package:music_streaming_app/widgets/transition_visual_clock.dart';

/// THE RULE THIS FILE PINS.
///
/// The engine samples a mix every 30 ms (that tick sets the audio gains and
/// stays as it is). The pictures follow the display: between two samples they
/// move on at the rate the mix's length and the play speed imply, never more
/// than 120 ms past the last sample, never backwards, never beyond 1, and they
/// cost nothing while no mix runs.

/// One 120 Hz frame, in microseconds.
const int _frameUs = 8333;

/// The engine's own period, ms.
const double _engineMs = 30;

/// A 6 s overlap at normal speed, ms.
const int _spanMs = 6000;
const double _rate = 1 / _spanMs;

TransitionUiState _fading(
  double p, {
  int spanMs = _spanMs,
  bool mix = false,
  bool handedOff = false,
}) =>
    TransitionUiState(
      phase: TransitionPhase.fading,
      progress: p,
      outgoingId: 'a',
      incomingId: 'b',
      isMix: mix,
      handedOff: handedOff,
      spanMs: spanMs,
    );

List<double> _deltas(List<double> v) =>
    <double>[for (var i = 1; i < v.length; i++) v[i] - v[i - 1]];

/// A fake engine and a clock reading it, with the wall clock under test control.
class _Rig {
  _Rig() {
    clock = TransitionVisualClock(
      source: engine,
      vsync: const TestVSync(),
      wallMs: () => wallMs,
    );
  }

  final ValueNotifier<TransitionUiState> engine =
      ValueNotifier<TransitionUiState>(TransitionUiState.idle);
  late final TransitionVisualClock clock;

  /// Wall time, ms. The test moves it to where the next event happens.
  double wallMs = 0;

  /// The frame the next pump produces, ms.
  double frameMs = 0;

  /// When the engine's timer next fires, ms.
  double nextPublish = 0;

  /// Every sample the engine published: (time ms, progress).
  final List<({double at, double p})> samples = <({double at, double p})>[];

  /// What the picture showed on each frame.
  final List<double> shown = <double>[];

  /// One display frame. The engine publishes `rate * time` whenever its 30 ms
  /// timer falls inside the frame, at its own moment, not the frame's.
  Future<void> frame(WidgetTester tester, {bool engineRuns = true}) async {
    frameMs += _frameUs / 1000;
    while (engineRuns && nextPublish <= frameMs) {
      wallMs = nextPublish;
      final p = (_rate * nextPublish).clamp(0.0, 1.0);
      engine.value = _fading(p);
      samples.add((at: nextPublish, p: p));
      nextPublish += _engineMs;
    }
    wallMs = frameMs;
    await tester.pump(const Duration(microseconds: _frameUs));
    shown.add(clock.value);
  }

  void dispose() {
    clock.dispose();
    engine.dispose();
  }
}

/// A widget test with a [_Rig], disposed before the test ends (the framework
/// checks for a running ticker before tear-downs run).
void _clockTest(String name, Future<void> Function(WidgetTester t, _Rig r) body) {
  testWidgets(name, (tester) async {
    final r = _Rig();
    await body(tester, r);
    r.dispose();
  });
}

void main() {
  group('the visual clock', () {
    _clockTest('moves in even steps on every frame while the engine ticks at 30 ms',
        (tester, r) async {
      for (var i = 0; i < 240; i++) {
        await r.frame(tester);
      }

      final deltas = _deltas(r.shown);
      final mean = (r.shown.last - r.shown.first) / (r.shown.length - 1);
      expect(mean, closeTo(_rate * _frameUs / 1000, 1e-6),
          reason: 'the picture runs at the mix\'s own rate');
      for (var i = 0; i < deltas.length; i++) {
        expect(deltas[i], inInclusiveRange(mean * 0.75, mean * 1.25),
            reason: 'frame ${i + 1} stepped ${deltas[i]} against a mean of $mean: '
                'a step this uneven is the 33 Hz look');
      }
    });

    _clockTest('the engine\'s own numbers step in bursts (what the pictures used to show)',
        (tester, r) async {
      // Documents the problem the clock removes: read straight from the engine,
      // most frames do not move at all.
      final raw = <double>[];
      for (var i = 0; i < 60; i++) {
        await r.frame(tester);
        raw.add(r.engine.value.progress);
      }
      final still = _deltas(raw).where((d) => d == 0).length;
      expect(still, greaterThan(20));
    });

    _clockTest('never goes backwards, never runs past the last sample by more than 120 ms',
        (tester, r) async {
      for (var i = 0; i < 120; i++) {
        await r.frame(tester);
      }
      // The engine goes quiet (a pause: positions stop, so nothing is published).
      for (var i = 0; i < 60; i++) {
        await r.frame(tester, engineRuns: false);
      }

      for (var i = 1; i < r.shown.length; i++) {
        expect(r.shown[i], greaterThanOrEqualTo(r.shown[i - 1]),
            reason: 'frame $i went backwards');
      }
      final last = r.samples.last.p;
      final ceiling = last + _rate * TransitionVisualClock.maxLeadMs;
      expect(r.shown.last, closeTo(ceiling, 1e-9),
          reason: 'it ran on for exactly 120 ms of the mix and held');
      for (final v in r.shown) {
        expect(v, lessThanOrEqualTo(ceiling + 1e-9));
      }
    });

    _clockTest('stops its ticker out of lead, and starts again on the next sample',
        (tester, r) async {
      for (var i = 0; i < 30; i++) {
        await r.frame(tester);
      }
      expect(r.clock.isRunning, isTrue);

      for (var i = 0; i < 40; i++) {
        await r.frame(tester, engineRuns: false);
      }
      expect(r.clock.isRunning, isFalse,
          reason: 'nothing more to show until the engine speaks');
      expect(tester.binding.transientCallbackCount, 0);

      r.nextPublish = r.frameMs + 1;
      await r.frame(tester);
      await r.frame(tester);
      expect(r.clock.isRunning, isTrue);
    });

    _clockTest('a sample behind the extrapolation does not pull the picture back',
        (tester, r) async {
      for (var i = 0; i < 60; i++) {
        await r.frame(tester);
      }
      final before = r.clock.value;

      // The engine reports a position 20 ms of mix behind where the picture is.
      r.wallMs = r.frameMs;
      r.engine.value = _fading(before - _rate * 20);
      expect(r.clock.value, greaterThanOrEqualTo(before),
          reason: 'a late sample must not move it back');

      final held = <double>[before];
      for (var i = 0; i < 6; i++) {
        r.frameMs += _frameUs / 1000;
        r.wallMs = r.frameMs;
        await tester.pump(const Duration(microseconds: _frameUs));
        held.add(r.clock.value);
      }
      for (var i = 1; i < held.length; i++) {
        expect(held[i], greaterThanOrEqualTo(held[i - 1]), reason: 'frame $i');
      }
      // It catches up: after 50 ms the new line (20 ms behind) is ahead again.
      expect(held.last, greaterThan(before));
    });

    _clockTest('a sample ahead of the extrapolation is taken at once', (tester, r) async {
      for (var i = 0; i < 10; i++) {
        await r.frame(tester);
      }
      final ahead = r.clock.value + _rate * 25;
      r.wallMs = r.frameMs;
      r.engine.value = _fading(ahead);
      expect(r.clock.value, ahead);
    });

    _clockTest('never exceeds 1', (tester, r) async {
      r.engine.value = _fading(0.999);
      for (var i = 0; i < 60; i++) {
        r.frameMs += _frameUs / 1000;
        r.wallMs = r.frameMs;
        await tester.pump(const Duration(microseconds: _frameUs));
        expect(r.clock.value, lessThanOrEqualTo(1.0));
      }
      expect(r.clock.value, 1.0);
      expect(r.clock.isRunning, isFalse);
    });

    _clockTest('does nothing while idle, or when the length is unknown', (tester, r) async {
      expect(r.clock.isRunning, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(r.clock.value, 0);

      r.engine.value = _fading(0.3, spanMs: 0);
      expect(r.clock.value, 0.3, reason: 'no length, no extrapolation: the sample as is');
      expect(r.clock.isRunning, isFalse);

      r.engine.value = _fading(0.4);
      expect(r.clock.isRunning, isTrue);
      r.engine.value = TransitionUiState.idle;
      expect(r.clock.isRunning, isFalse, reason: 'the mix is over');
      expect(tester.binding.transientCallbackCount, 0);
    });

    _clockTest('a new mix starts from its own first sample, not the last one\'s end',
        (tester, r) async {
      r.engine.value = _fading(0.95);
      expect(r.clock.value, 0.95);
      r.engine.value = TransitionUiState.idle;
      r.engine.value = _fading(0.0);
      expect(r.clock.value, 0.0);
    });

    _clockTest('tells its listeners when the picture moves', (tester, r) async {
      var heard = 0;
      r.clock.addListener(() => heard++);
      r.engine.value = _fading(0.1);
      final afterSample = heard;
      expect(afterSample, greaterThan(0));
      for (var i = 0; i < 2; i++) {
        r.frameMs += _frameUs / 1000;
        r.wallMs = r.frameMs;
        await tester.pump(const Duration(microseconds: _frameUs));
      }
      expect(heard, greaterThan(afterSample));
    });
  });

  group('what the screen draws', () {
    final engine = ValueNotifier<TransitionUiState>(TransitionUiState.idle);
    tearDown(() => engine.value = TransitionUiState.idle);

    Widget app(Widget child) => MaterialApp(home: Scaffold(body: child));

    Track track(String id) => Track(
          id: id,
          trackName: 'Song $id',
          artistName: 'Artist',
          albumName: 'Album',
          previewUrl: '',
        );

    double artOpacity(WidgetTester tester) => tester
        .widget<Opacity>(find.descendant(
            of: find.byType(MixOutgoingArt), matching: find.byType(Opacity)))
        .opacity;

    Widget art() => app(Stack(children: [
          MixOutgoingArt(
            state: engine,
            trackFor: (id) => id == 'a' ? track('a') : null,
            buildArt: (t) => Text('art ${t.id}'),
          ),
        ]));

    testWidgets('the outgoing art keeps fading away between two engine samples',
        (tester) async {
      await tester.pumpWidget(art());
      engine.value = _fading(0.6, handedOff: true);
      await tester.pump();
      final seen = <double>[artOpacity(tester)];
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(microseconds: _frameUs));
        seen.add(artOpacity(tester));
      }
      for (var i = 1; i < seen.length; i++) {
        expect(seen[i], lessThan(seen[i - 1]),
            reason: 'frame $i did not move: the picture is waiting for the next '
                'engine sample');
      }
    });

    testWidgets('without a length from the engine the art is exactly the sample\'s',
        (tester) async {
      await tester.pumpWidget(art());
      engine.value = _fading(0.6, spanMs: 0, handedOff: true);
      await tester.pump();
      final atSample = artOpacity(tester);
      await tester.pump(const Duration(microseconds: _frameUs));
      expect(artOpacity(tester), atSample);
      expect(atSample, closeTo(1 - dissolveAt(0.6), 1e-9));
    });

    testWidgets('the art follows a new sample when one arrives, as before',
        (tester) async {
      await tester.pumpWidget(art());
      engine.value = _fading(0.55, handedOff: true);
      await tester.pump();
      engine.value = _fading(0.75, handedOff: true);
      await tester.pump();
      expect(artOpacity(tester), closeTo(1 - dissolveAt(0.75, _spanMs), 1e-9));
      expect(artOpacity(tester), closeTo(0.5, 1e-9),
          reason: 'a 6 s overlap: the crossover takes its second half, 0.5..1.0');
    });

    testWidgets('the art leaves with the mix and nothing keeps ticking', (tester) async {
      await tester.pumpWidget(art());
      engine.value = _fading(0.6, handedOff: true);
      await tester.pump();
      expect(find.text('art a'), findsOneWidget);
      engine.value = TransitionUiState.idle;
      await tester.pump();
      expect(find.text('art a'), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('a mix that goes quiet settles: the ticker is not left running',
        (tester) async {
      await tester.pumpWidget(art());
      engine.value = _fading(0.6, handedOff: true);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('the badge\'s glyph slides on between samples', (tester) async {
      await tester.pumpWidget(app(Center(child: MixBadge(state: engine))));
      engine.value = _fading(0.1, mix: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400)); // the badge arrives

      double overlap() => tester
          .widgetList<CustomPaint>(find.descendant(
              of: find.byKey(const ValueKey<String>('mix-badge')),
              matching: find.byType(CustomPaint)))
          .map((c) => c.painter)
          .whereType<TransitionGlyphPainter>()
          .single
          .overlap;

      // The 400 ms above ran the picture out to its 120 ms lead; the engine's
      // next sample sets it going again.
      engine.value = _fading(0.15, mix: true);
      await tester.pump();
      final atSample = overlap();
      await tester.pump(const Duration(microseconds: _frameUs));
      await tester.pump(const Duration(microseconds: _frameUs));
      expect(overlap(), greaterThan(atSample));
    });

    testWidgets('swapping the engine notifier hands the builder a clock on the new one',
        (tester) async {
      final a = ValueNotifier<TransitionUiState>(TransitionUiState.idle);
      final b = ValueNotifier<TransitionUiState>(TransitionUiState.idle);
      addTearDown(a.dispose);
      addTearDown(b.dispose);

      Widget host(ValueNotifier<TransitionUiState> source) => app(
            MixProgressBuilder(
              state: source,
              builder: (context, state, progress) =>
                  ValueListenableBuilder<double>(
                valueListenable: progress,
                builder: (_, p, __) => Text('shown ${p.toStringAsFixed(2)}'),
              ),
            ),
          );

      await tester.pumpWidget(host(a));
      a.value = _fading(0.2);
      await tester.pump();
      expect(find.text('shown 0.20'), findsOneWidget);

      // A second ticker from the same State: the first clock must be gone.
      await tester.pumpWidget(host(b));
      expect(tester.takeException(), isNull);

      b.value = _fading(0.6);
      await tester.pump();
      expect(find.text('shown 0.60'), findsOneWidget);

      // The old source no longer moves what is shown.
      a.value = _fading(0.9);
      await tester.pump();
      expect(find.text('shown 0.60'), findsOneWidget);

      b.value = TransitionUiState.idle;
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0,
          reason: 'neither clock may leave a ticker running');
    });
    testWidgets('a mix badge with no length behaves as it always did', (tester) async {
      await tester.pumpWidget(app(Center(child: MixBadge(state: engine))));
      engine.value = _fading(0.3, mix: true, spanMs: 0);
      await tester.pumpAndSettle();
      expect(find.text('Mixing'), findsOneWidget);
      engine.value = TransitionUiState.idle;
      await tester.pumpAndSettle();
      expect(find.text('Mixing'), findsNothing);
    });
  });
}
