import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/m3/components/m3_loading_indicator.dart';
import 'package:music_streaming_app/m3/components/m3_play_pause.dart';
import 'package:music_streaming_app/m3/components/m3_press.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

import 'b1_harness.dart';

Widget _button({
  bool playing = false,
  bool loading = false,
  VoidCallback? onPressed = _noop,
}) =>
    M3PlayPause(
      playing: playing,
      loading: loading,
      onPressed: onPressed,
    );

void _noop() {}

final _all = find.byType(M3PlayPause);
final _glyph = find.byType(M3PlayPauseGlyph);

/// The node a screen reader lands on.
final _node = find.descendant(of: _all, matching: find.byType(M3Press));

double _radius(WidgetTester tester) => rrects(tester, _all).first.tlRadiusX;

/// The glyph as painted, in its own box.
Path _path(WidgetTester tester) => paths(tester, _glyph).single;

Offset _glyphMiddle(WidgetTester tester) =>
    tester.getSize(_glyph).center(Offset.zero);

void main() {
  final felt = catchHaptics();

  testWidgets('a circle when paused, a rounded square when playing', (
    tester,
  ) async {
    await tester.pumpWidget(app(_button()));
    expect(tester.getSize(_all), const Size(96, 96));
    expect(_radius(tester), 48);

    await tester.pumpWidget(app(_button(playing: true)));
    final seen = <double>[];
    for (var i = 0; i < 100; i++) {
      await tester.pump(frame);
      seen.add(_radius(tester));
    }
    expect(seen.first, greaterThan(40), reason: 'it travels');
    expect(
      seen.reduce((a, b) => a < b ? a : b),
      lessThan(27.5),
      reason: 'a spatial spring overshoots',
    );
    expect(seen.last, 28);
  });

  testWidgets('a press tightens the corner further', (tester) async {
    await tester.pumpWidget(app(_button(playing: true)));
    final gesture = await tester.startGesture(tester.getCenter(_all));
    await frames(tester);
    expect(_radius(tester), 16);
    await gesture.up();
    await frames(tester);
    expect(_radius(tester), 28);
  });

  // The glyph used to morph its path; it now shrinks, swaps and grows back.
  testWidgets('the glyph shrinks to 46 %, swaps there and grows back', (
    tester,
  ) async {
    final at = ValueNotifier(0.0);
    addTearDown(at.dispose);
    await tester.pumpWidget(app(M3PlayPauseGlyph(
        progress: at, color: const Color(0xFFFFFFFF), size: 100)));
    const middle = Offset(50, 50);
    final play = _path(tester);
    expect(play.contains(middle), isTrue, reason: 'a triangle is solid');
    at.value = 1;
    final pause = _path(tester);
    expect(pause.contains(middle), isFalse, reason: 'two bars');

    double height(double t) {
      at.value = t;
      return _path(tester).getBounds().height;
    }

    final whole = play.getBounds().height, bars = pause.getBounds().height;
    expect(height(.4999), closeTo(whole * .46, .1));
    expect(_path(tester).contains(middle), isTrue, reason: 'still play');
    expect(height(.5001), closeTo(bars * .46, .1));
    expect(_path(tester).contains(middle), isFalse, reason: 'now pause');
    expect(height(.25), closeTo(whole * .73, .1));
    expect(height(1.1), greaterThan(bars), reason: 'it springs');
    for (var t = -0.2; t <= 1.2; t += 0.02) {
      at.value = t;
      final box = _path(tester).getBounds();
      expect(box.height, greaterThanOrEqualTo(bars * .459), reason: 't $t');
      expect(box.center.dy, closeTo(50, .1), reason: 'no turn, no drift');
    }
  });

  testWidgets('turned back midway the glyph carries on, never blank', (
    tester,
  ) async {
    await tester.pumpWidget(app(_button()));
    final whole = _path(tester).getBounds().height;
    var last = whole, low = whole;
    Future<void> watch(int count) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(frame);
        final now = _path(tester).getBounds().height;
        expect(now, greaterThanOrEqualTo(whole * .42));
        expect((now - last).abs(), lessThan(whole * .2), reason: 'no jump');
        low = now < low ? now : low;
        last = now;
      }
    }

    await tester.pumpWidget(app(_button(playing: true)));
    await watch(7);
    await tester.pumpWidget(app(_button()));
    await watch(100);
    expect(low, lessThan(whole * .65));
    expect(last, closeTo(whole, .1));
    expect(_path(tester).contains(_glyphMiddle(tester)), isTrue);
  });

  testWidgets('reduced motion cross-fades the glyph at its full size', (
    tester,
  ) async {
    await tester.pumpWidget(app(_button(), reduced: true));
    final play = _path(tester).getBounds();
    await tester.pumpWidget(app(_button(playing: true), reduced: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 24));
    final both = paths(tester, _glyph);
    expect(both, hasLength(2));
    expect(both.first.getBounds(), play);
    await frames(tester);
    expect(paths(tester, _glyph), hasLength(1));
    expect(_path(tester).contains(_glyphMiddle(tester)), isFalse);
  });

  testWidgets('morphing and pressing paint, they never lay out', (
    tester,
  ) async {
    await tester.pumpWidget(app(_button()));
    final gesture = await tester.startGesture(tester.getCenter(_all));
    await tester.pumpWidget(app(_button(playing: true)));
    await tester.pump();
    final count = await layoutsDuring(() async {
      await frames(tester, 30);
      await gesture.up();
      await frames(tester, 30);
    });
    expect(count, 0);
  });

  testWidgets('a short wait shows nothing', (tester) async {
    await tester.pumpWidget(app(_button(loading: true)));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpWidget(app(_button()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(M3LoadingIndicator), findsNothing);
    expect(_glyph, findsOneWidget);
  });

  testWidgets('a long wait swaps the glyph for the loader at the same size', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(app(_button(playing: true, loading: true)));
    await tester.pump(const Duration(milliseconds: 199));
    expect(find.byType(M3LoadingIndicator), findsNothing);
    await tester.pump(const Duration(milliseconds: 2));
    expect(find.byType(M3LoadingIndicator), findsOneWidget);
    expect(_glyph, findsNothing);
    expect(tester.getSize(_all), const Size(96, 96));
    expect(tester.getSemantics(_node), isSemantics(label: 'Loading'));
    expect(
      tester.widget<M3LoadingIndicator>(find.byType(M3LoadingIndicator)).color,
      scheme.onPrimary,
    );

    await tester.pumpWidget(app(_button(playing: true)));
    await tester.pump();
    expect(find.byType(M3LoadingIndicator), findsNothing);
    expect(AmbientClock.instance.holders, 0);
    semantics.dispose();
  });

  testWidgets('named Play or Pause, calls back and feels like a switch', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await tester.pumpWidget(app(_button(onPressed: () => taps++)));
    expect(
      tester.getSemantics(_node),
      isSemantics(
        label: 'Play',
        isButton: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(_all);
    await frames(tester);
    await tester.pumpWidget(
      app(_button(playing: true, onPressed: () => taps++)),
    );
    expect(tester.getSemantics(_node), isSemantics(label: 'Pause'));
    await tester.tap(_all);
    await frames(tester);
    expect(taps, 2);
    expect(felt, [M3Haptic.toggleOn, M3Haptic.toggleOff]);
    semantics.dispose();
  });

  testWidgets('reduced motion changes shape at once', (tester) async {
    await tester.pumpWidget(app(_button(), reduced: true));
    await tester.pumpWidget(app(_button(playing: true), reduced: true));
    await tester.pump();
    expect(_radius(tester), 28);
  });

  testWidgets('disabled is dimmed and does not move', (tester) async {
    await tester.pumpWidget(app(_button(onPressed: null)));
    expect(rrectPaints(tester, _all).first.color.a, closeTo(0.12, 0.005));
    await tester.tap(_all);
    await frames(tester);
    expect(_radius(tester), 48);
    expect(felt, isEmpty);
  });

  testWidgets('a small one still has a 48 dp target', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      app(M3PlayPause(playing: false, size: 40, onPressed: () => taps++)),
    );
    expect(tester.getSize(_all), const Size(48, 48));
    expect(rrects(tester, _all).first.width, 40);
  });
}
