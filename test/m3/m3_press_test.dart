import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_press.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

const _frame = Duration(milliseconds: 8);

class _Probe {
  final values = <double>[];
  Set<WidgetState> states = {};
  int taps = 0;
  int longs = 0;

  double get last => values.last;
  double get peak => values.reduce(math.max);

  Widget builder(BuildContext context, double pressed, Set<WidgetState> s) {
    values.add(pressed);
    states = s;
    return Transform.scale(
      scale: 1 - 0.05 * pressed,
      child: const SizedBox(width: 80, height: 56, child: Text('go')),
    );
  }
}

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

Widget _press(_Probe probe,
        {bool enabled = true,
        M3PressController? controller,
        M3Haptic? haptic = M3Haptic.tap,
        bool? toggled,
        String? label}) =>
    M3Press(
      onTap: enabled ? () => probe.taps++ : null,
      controller: controller,
      haptic: haptic,
      toggled: toggled,
      semanticLabel: label,
      builder: probe.builder,
    );

Future<void> _frames(WidgetTester tester, [int count = 100]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(_frame);
  }
}

/// Alpha the state layer is painting right now, 0 when it paints nothing.
double _layerAlpha(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(find
      .descendant(of: find.byType(M3Press), matching: find.byType(CustomPaint))
      .first);
  final canvas = TestRecordingCanvas();
  paint.foregroundPainter!.paint(canvas, const Size(80, 56));
  for (final call in canvas.invocations) {
    if (call.invocation.memberName == #drawPath) {
      return (call.invocation.positionalArguments[1] as Paint).color.a;
    }
  }
  return 0;
}

void main() {
  final felt = <M3Haptic>[];
  setUp(() {
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  testWidgets('a held press dips past rest, overshoots, and comes back',
      (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(_press(probe)));
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('go')));
    await _frames(tester);
    expect(probe.peak, greaterThan(1));
    expect(probe.last, 1);
    expect(probe.states, contains(WidgetState.pressed));

    await gesture.up();
    await _frames(tester);
    expect(probe.last, 0);
    expect(probe.states, isNot(contains(WidgetState.pressed)));
    expect(probe.taps, 1);
    expect(felt, [M3Haptic.tap]);
  });

  testWidgets('a quick tap still shows a full dip', (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(_press(probe)));
    await tester.tap(find.text('go'));
    await _frames(tester);
    expect(probe.taps, 1);
    expect(probe.peak, greaterThanOrEqualTo(0.75));
    expect(probe.last, 0);
  });

  testWidgets('dips at once inside a scroll view, and lets go when it scrolls',
      (tester) async {
    final probe = _Probe();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_app(ListView(
      controller: scroll,
      children: [_press(probe), const SizedBox(height: 2000)],
    )));
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('go')));
    await tester.pump(_frame);
    await tester.pump(_frame);
    await tester.pump(_frame);
    expect(probe.last, greaterThan(0), reason: 'before kPressTimeout');

    await gesture.moveBy(const Offset(0, -30));
    await gesture.moveBy(const Offset(0, -30));
    await _frames(tester);
    expect(probe.last, 0);
    expect(probe.states, isNot(contains(WidgetState.pressed)));
    await gesture.up();
    expect(probe.taps, 0);
    expect(scroll.offset, greaterThan(0));
    expect(felt, isEmpty);
  });

  testWidgets('disabled does not dip, tap or take focus', (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(_press(probe, enabled: false)));
    await tester.tap(find.text('go'));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _frames(tester);
    expect(probe.values.every((v) => v == 0), isTrue);
    expect(probe.states, {WidgetState.disabled});
    expect(felt, isEmpty);
  });

  testWidgets('keyboard focus and activation', (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(_press(probe)));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await _frames(tester);
    expect(probe.states, contains(WidgetState.focused));
    expect(_layerAlpha(tester), closeTo(0.10, 1e-3));

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _frames(tester);
    expect(probe.taps, 1);
    expect(probe.peak, greaterThanOrEqualTo(0.75));
    expect(probe.last, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await _frames(tester);
    expect(probe.taps, 2);
  });

  testWidgets('hover fades the state layer in and out without overshoot',
      (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(_press(probe)));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    expect(_layerAlpha(tester), 0);

    await mouse.moveTo(tester.getCenter(find.text('go')));
    await tester.pump();
    final seen = <double>[];
    for (var i = 0; i < 60; i++) {
      await tester.pump(_frame);
      seen.add(_layerAlpha(tester));
    }
    expect(probe.states, contains(WidgetState.hovered));
    expect(seen.first, lessThan(0.07), reason: 'it fades, not jumps');
    expect(seen.reduce(math.max), lessThanOrEqualTo(0.0801));
    expect(seen.last, closeTo(0.08, 1e-3));

    await mouse.moveTo(Offset.zero);
    await _frames(tester);
    expect(_layerAlpha(tester), 0);
  });

  testWidgets('long press calls back and feels like a commit', (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(M3Press(
      onTap: () => probe.taps++,
      onLongPress: () => probe.longs++,
      builder: probe.builder,
    )));
    await tester.longPress(find.text('go'));
    await _frames(tester);
    expect((probe.longs, probe.taps), (1, 0));
    expect(felt, [M3Haptic.commit]);
    expect(probe.last, 0);
  });

  testWidgets('the haptic can be changed or turned off', (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(_press(probe, haptic: M3Haptic.toggleOn)));
    await tester.tap(find.text('go'));
    await _frames(tester);
    expect(felt, [M3Haptic.toggleOn]);

    felt.clear();
    await tester.pumpWidget(_app(_press(probe, haptic: null)));
    await tester.tap(find.text('go'));
    await _frames(tester);
    expect(felt, isEmpty);
    expect(probe.taps, 2);
  });

  testWidgets('a controller lets a parent follow the press', (tester) async {
    final probe = _Probe();
    final controller = M3PressController();
    addTearDown(controller.dispose);
    final heard = <double>[];
    controller.addListener(() => heard.add(controller.value));
    await tester.pumpWidget(_app(_press(probe, controller: controller)));
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('go')));
    await _frames(tester);
    expect(controller.value, 1);
    await gesture.up();
    await _frames(tester);
    expect(controller.value, 0);
    expect(heard.length, greaterThan(4));
  });

  testWidgets('pressing never lays the child out again', (tester) async {
    var layouts = 0;
    final child = _LayoutCounter(onLayout: () => layouts++);
    await tester.pumpWidget(_app(M3Press(
      onTap: () {},
      builder: (context, pressed, states) =>
          Transform.scale(scale: 1 - pressed / 10, child: child),
    )));
    final first = layouts;
    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(M3Press)));
    await _frames(tester);
    await gesture.up();
    await _frames(tester);
    expect(layouts, first);
  });

  testWidgets('a small child still gets a 48 dp target', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_app(M3Press(
      onTap: () => taps++,
      builder: (context, pressed, states) =>
          const SizedBox(width: 20, height: 20),
    )));
    expect(tester.getSize(find.byType(M3Press)), const Size(48, 48));
    await tester
        .tapAt(tester.getTopLeft(find.byType(M3Press)) + const Offset(2, 2));
    await _frames(tester);
    expect(taps, 1);
  });

  testWidgets('reads as a named button with its state', (tester) async {
    final handle = tester.ensureSemantics();
    final probe = _Probe();
    await tester
        .pumpWidget(_app(_press(probe, label: 'Shuffle', toggled: true)));
    expect(
        tester.getSemantics(find.byType(M3Press)),
        isSemantics(
          label: 'Shuffle',
          isButton: true,
          isEnabled: true,
          isToggled: true,
          isFocusable: true,
          hasTapAction: true,
        ));
    await tester
        .pumpWidget(_app(_press(probe, enabled: false, label: 'Shuffle')));
    expect(
        tester.getSemantics(find.byType(M3Press)),
        isSemantics(
            label: 'Shuffle',
            isButton: true,
            isEnabled: false,
            hasTapAction: false));
    handle.dispose();
  });

  testWidgets('a button inside a button dips only itself', (tester) async {
    final outer = _Probe();
    final inner = _Probe();
    await tester.pumpWidget(_app(M3Press(
      onTap: () => outer.taps++,
      builder: (context, pressed, states) {
        outer.values.add(pressed);
        return SizedBox(
          width: 300,
          height: 80,
          child: Align(alignment: Alignment.centerRight, child: _press(inner)),
        );
      },
    )));
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('go')));
    await _frames(tester);
    expect(inner.last, 1);
    expect(outer.peak, 0);
    await gesture.up();
    await _frames(tester);
    expect((inner.taps, outer.taps), (1, 0));
  });

  testWidgets('reduced motion presses without overshoot', (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(_press(probe), reduced: true));
    final gesture =
        await tester.startGesture(tester.getCenter(find.text('go')));
    await _frames(tester);
    await gesture.up();
    await _frames(tester);
    expect(probe.peak, 1);
    expect(probe.last, 0);
  });

  testWidgets('going away mid-press leaves nothing running', (tester) async {
    final probe = _Probe();
    await tester.pumpWidget(_app(_press(probe)));
    await tester.startGesture(tester.getCenter(find.text('go')));
    await tester.pump(_frame);
    await tester.pumpWidget(_app(const SizedBox()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

class _LayoutCounter extends SingleChildRenderObjectWidget {
  const _LayoutCounter({required this.onLayout})
      : super(child: const SizedBox(width: 60, height: 60));

  final VoidCallback onLayout;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLayoutCounter(onLayout);
}

class _RenderLayoutCounter extends RenderProxyBox {
  _RenderLayoutCounter(this.onLayout);

  final VoidCallback onLayout;

  @override
  void performLayout() {
    onLayout();
    super.performLayout();
  }
}
