import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/m3/components/m3_loading_indicator.dart';

const _frame = Duration(milliseconds: 16);

Widget _app(Widget child, {bool reduced = false, bool tickers = true}) =>
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: TickerMode(
            enabled: tickers,
            child: Scaffold(body: Center(child: child)),
          ),
        ),
      ),
    );

int get _tickers => SchedulerBinding.instance.transientCallbackCount;
int get _clock => AmbientClock.instance.holders;

/// The shape the indicator is painting right now: its path and its alpha.
({Rect bounds, List<bool> fill, double alpha}) _painted(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(find.descendant(
      of: find.byType(M3LoadingIndicator), matching: find.byType(CustomPaint)));
  final canvas = TestRecordingCanvas();
  paint.painter!.paint(canvas, const Size(48, 48));
  final call = canvas.invocations
      .lastWhere((c) => c.invocation.memberName == #drawPath)
      .invocation
      .positionalArguments;
  final path = call[0] as Path;
  return (
    bounds: path.getBounds(),
    fill: [
      for (var x = 6.0; x < 44; x += 3)
        for (var y = 6.0; y < 44; y += 3) path.contains(Offset(x, y)),
    ],
    alpha: (call[1] as Paint).color.a,
  );
}

void main() {
  test('one morph per 650 ms, a quarter turn each, over a slow global turn',
      () {
    final start = M3LoadingIndicator.poseAt(Duration.zero);
    expect((start.shape, start.morph, start.rotation), (0, 0, 0));

    final end = M3LoadingIndicator.poseAt(const Duration(milliseconds: 649));
    expect(end.shape, 0);
    expect(end.morph, closeTo(1, 0.01));

    final next = M3LoadingIndicator.poseAt(const Duration(milliseconds: 650));
    expect(next.shape, 1);
    expect(next.morph, closeTo(0, 1e-6));
    expect(next.rotation,
        closeTo(math.pi / 2 + 2 * math.pi * 650 / 4666, 1e-6));

    // Seven shapes, then round again.
    expect(
        M3LoadingIndicator.poseAt(const Duration(milliseconds: 650 * 7)).shape,
        0);

    final peak = [
      for (var ms = 0; ms < 650; ms += 10)
        M3LoadingIndicator.poseAt(Duration(milliseconds: ms)).morph,
    ].reduce(math.max);
    expect(peak, greaterThan(1.05), reason: 'a spatial spring overshoots');
  });

  testWidgets('is 48 dp, named, and runs on a ticker while it is new',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(const M3LoadingIndicator()));
    expect(tester.getSize(find.byType(M3LoadingIndicator)), const Size(48, 48));
    expect(tester.getSemantics(find.byType(M3LoadingIndicator)),
        isSemantics(label: 'Loading'));
    expect(_tickers, 1);
    expect(_clock, 0);

    final before = _painted(tester);
    await tester.pump(_frame);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_painted(tester).fill, isNot(before.fill));
    handle.dispose();
  });

  testWidgets('the ticker stops while it is hidden and resumes after',
      (tester) async {
    await tester.pumpWidget(_app(const M3LoadingIndicator()));
    await tester.pump(_frame);
    await tester.pumpWidget(_app(const M3LoadingIndicator(), tickers: false));
    await tester.pump(_frame);
    expect(_tickers, 0);
    expect(_clock, 0);
    final held = _painted(tester).fill;
    await tester.pump(const Duration(seconds: 1));
    expect(_painted(tester).fill, held);

    await tester.pumpWidget(_app(const M3LoadingIndicator()));
    expect(_tickers, 1);
  });

  testWidgets('the ticker stops while the app is in the background',
      (tester) async {
    await tester.pumpWidget(_app(const M3LoadingIndicator()));
    addTearDown(() => tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(_tickers, 0);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_tickers, 1);
  });

  testWidgets('after 10 s it moves to the ambient clock and keeps going',
      (tester) async {
    await tester.pumpWidget(_app(const M3LoadingIndicator()));
    await tester.pump(_frame);
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(_frame);
    expect(_tickers, 0);
    expect(_clock, 1);
    final before = _painted(tester).fill;
    await tester.pump(const Duration(milliseconds: 300));
    expect(_painted(tester).fill, isNot(before));

    await tester.pumpWidget(_app(const SizedBox()));
    expect(_clock, 0);
  });

  testWidgets('reduced motion pulses in place on the ambient clock',
      (tester) async {
    await tester
        .pumpWidget(_app(const M3LoadingIndicator(), reduced: true));
    expect(_tickers, 0);
    expect(_clock, 1);
    final first = _painted(tester);
    await tester.pump(const Duration(milliseconds: 900));
    final later = _painted(tester);
    expect(later.fill, first.fill, reason: 'no rotation, no morph');
    expect(later.alpha, lessThan(first.alpha - 0.3));
    await tester.pumpWidget(_app(const SizedBox()));
    expect(_clock, 0);
  });

  testWidgets('determinate stands still and says how far', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(const M3LoadingIndicator(progress: 0)));
    expect(_tickers, 0);
    expect(_clock, 0);
    final empty = _painted(tester).fill;

    await tester.pumpWidget(_app(const M3LoadingIndicator(progress: 1)));
    await tester.pumpAndSettle();
    expect(_painted(tester).fill, isNot(empty));
    expect(tester.getSemantics(find.byType(M3LoadingIndicator)),
        isSemantics(label: 'Loading', value: '100'));
    expect(_clock, 0);
    handle.dispose();
  });

  testWidgets('one that never moved goes away cleanly', (tester) async {
    await tester.pumpWidget(_app(const M3LoadingIndicator(progress: 0.5)));
    await tester.pumpWidget(_app(const SizedBox()));
    expect(tester.takeException(), isNull);
  });

  testWidgets('contained sits on a primary container disc', (tester) async {
    await tester
        .pumpWidget(_app(const M3LoadingIndicator(contained: true)));
    final scheme =
        Theme.of(tester.element(find.byType(M3LoadingIndicator))).colorScheme;
    final paint = tester.widget<CustomPaint>(find.descendant(
        of: find.byType(M3LoadingIndicator),
        matching: find.byType(CustomPaint)));
    expect(
        (Canvas c) => paint.painter!.paint(c, const Size(48, 48)),
        paints
          ..circle(color: scheme.primaryContainer, radius: 24)
          ..path(color: scheme.onPrimaryContainer));
  });

  group('gate', () {
    Widget gate(bool loading) => _app(M3LoadingGate(
          loading: loading,
          child: const Text('songs'),
        ));
    final loader = find.byType(M3LoadingIndicator);
    final songs = find.text('songs');

    testWidgets('a short wait never shows the loader', (tester) async {
      await tester.pumpWidget(gate(true));
      expect(loader, findsNothing);
      expect(songs, findsNothing);
      await tester.pump(const Duration(milliseconds: 199));
      await tester.pumpWidget(gate(false));
      expect(songs, findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(loader, findsNothing);
    });

    testWidgets('a loader that showed stays 400 ms', (tester) async {
      await tester.pumpWidget(gate(true));
      await tester.pump(const Duration(milliseconds: 200));
      expect(loader, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(gate(false));
      expect(loader, findsOneWidget);
      expect(songs, findsNothing);
      await tester.pump(const Duration(milliseconds: 349));
      expect(loader, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(loader, findsNothing);
      expect(songs, findsOneWidget);
    });

    testWidgets('keeps what is on screen until the loader is due',
        (tester) async {
      await tester.pumpWidget(gate(false));
      await tester.pumpWidget(gate(true));
      await tester.pump(const Duration(milliseconds: 199));
      expect(songs, findsOneWidget);
      expect(loader, findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(songs, findsNothing);
      expect(loader, findsOneWidget);
      await tester.pumpWidget(_app(const SizedBox()));
    });
  });
}
