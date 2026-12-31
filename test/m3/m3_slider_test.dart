import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_slider.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

/// Along the slider: the handle's middle keeps 2 dp at each end, so these give
/// a travel of 200 dp.
const double _long = 204;

class _Value {
  _Value(this.value);

  double value;
  final starts = <double>[];
  final ends = <double>[];
  final changes = <double>[];
}

Widget _app(
  _Value v, {
  double min = 0,
  double max = 1,
  bool centred = false,
  Axis axis = Axis.horizontal,
  bool enabled = true,
  TextDirection direction = TextDirection.ltr,
  bool reduced = false,
  double textScale = 1,
  Widget Function(Widget slider)? around,
}) {
  final Widget slider = StatefulBuilder(
    builder: (context, setState) => SizedBox(
      width: axis == Axis.horizontal ? _long : null,
      height: axis == Axis.vertical ? _long : null,
      child: M3Slider(
        value: v.value,
        min: min,
        max: max,
        centred: centred,
        axis: axis,
        semanticLabel: 'Bass',
        onChangeStart: v.starts.add,
        onChangeEnd: v.ends.add,
        onChanged: enabled
            ? (value) {
                v.changes.add(value);
                setState(() => v.value = value);
              }
            : null,
      ),
    ),
  );
  return MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: direction,
          child: Scaffold(body: around?.call(slider) ?? Center(child: slider)),
        ),
      ),
    ),
  );
}

Future<void> _frames(WidgetTester tester, [int count = 40]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// [along] from the min end of a left to right slider, or from the top of a
/// vertical one.
Offset _at(WidgetTester tester, double along, {Axis axis = Axis.horizontal}) {
  final rect = tester.getRect(find.byType(M3Slider));
  return axis == Axis.horizontal
      ? Offset(rect.left + along, rect.center.dy)
      : Offset(rect.center.dx, rect.top + along);
}

/// Width of the handle the slider is painting, along the track.
double _handleWidth(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(find.descendant(
      of: find.byType(M3Slider), matching: find.byType(CustomPaint)));
  final canvas = TestRecordingCanvas();
  paint.painter!.paint(canvas, const Size(_long, 48));
  return canvas.invocations
      .where((c) => c.invocation.memberName == #drawRRect)
      .map((c) => c.invocation.positionalArguments.first as RRect)
      .firstWhere((r) => r.height == 44)
      .width;
}

void main() {
  final felt = <M3Haptic>[];
  setUp(() {
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  testWidgets('drag follows the finger and lands exactly on both ends',
      (tester) async {
    final v = _Value(0.5);
    await tester.pumpWidget(_app(v));
    final gesture = await tester.startGesture(_at(tester, 100));
    await gesture.moveTo(_at(tester, 130));
    await gesture.moveTo(_at(tester, 52));
    expect(v.value, 0.25);
    await gesture.moveTo(_at(tester, -90));
    expect(v.value, 0);
    await gesture.moveTo(_at(tester, _long + 90));
    expect(v.value, 1);
    await gesture.up();
    expect(v.starts, [0.5]);
    expect(v.ends, [1]);
  });

  testWidgets('right to left and vertical run the other way', (tester) async {
    final rtl = _Value(0.5);
    await tester.pumpWidget(_app(rtl, direction: TextDirection.rtl));
    await tester.tapAt(_at(tester, 52));
    expect(rtl.value, 0.75);

    final up = _Value(0.5);
    await tester.pumpWidget(_app(up, axis: Axis.vertical));
    expect(tester.getSize(find.byType(M3Slider)), const Size(48, _long));
    final gesture =
        await tester.startGesture(_at(tester, 100, axis: Axis.vertical));
    await gesture.moveTo(_at(tester, 60, axis: Axis.vertical));
    await gesture.moveTo(_at(tester, -40, axis: Axis.vertical));
    expect(up.value, 1);
    await gesture.moveTo(_at(tester, _long + 40, axis: Axis.vertical));
    expect(up.value, 0);
    await gesture.up();
  });

  testWidgets('a centred slider catches at zero, with one tick each time',
      (tester) async {
    var now = Duration.zero;
    M3Haptics.clock = () => now;
    final v = _Value(6);
    await tester.pumpWidget(_app(v, min: -12, max: 12, centred: true));
    final gesture = await tester.startGesture(_at(tester, 150));
    // 102 is the middle; within 6 dp of it the value is exactly zero.
    for (final along in [130.0, 107.0, 103.0, 99.0]) {
      now += const Duration(milliseconds: 100);
      await gesture.moveTo(_at(tester, along));
    }
    expect(v.value, 0);
    expect(felt, [M3Haptic.step]);
    now += const Duration(milliseconds: 100);
    await gesture.moveTo(_at(tester, 52));
    expect(v.value, -6);
    expect(felt, [M3Haptic.step]);
    now += const Duration(milliseconds: 100);
    // Straight across, without stopping in the detent.
    await gesture.moveTo(_at(tester, 152));
    expect(felt, [M3Haptic.step, M3Haptic.step]);
    await gesture.up();
  });

  testWidgets('the handle narrows from 4 to 2 while held', (tester) async {
    final v = _Value(0.5);
    await tester.pumpWidget(_app(v));
    expect(_handleWidth(tester), 4);
    final gesture = await tester.startGesture(_at(tester, 100));
    await _frames(tester);
    expect(_handleWidth(tester), closeTo(2, 1e-9));
    await gesture.up();
    await _frames(tester);
    expect(_handleWidth(tester), closeTo(4, 1e-9));
  });

  testWidgets('a cancelled drag puts the value back', (tester) async {
    final v = _Value(0.5);
    await tester.pumpWidget(_app(v));
    final gesture = await tester.startGesture(_at(tester, 100));
    await gesture.moveTo(_at(tester, 140));
    await gesture.moveTo(_at(tester, 180));
    expect(v.value, isNot(0.5));
    await gesture.cancel();
    await tester.pump();
    expect(v.value, 0.5);
    expect(v.ends, [0.5]);
  });

  testWidgets('a swipe across a slider scrolls the page', (tester) async {
    final v = _Value(0.5);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_app(v,
        around: (slider) => ListView(
              controller: scroll,
              children: [
                Center(child: slider),
                const SizedBox(height: 2000),
              ],
            )));
    final gesture = await tester.startGesture(_at(tester, 60));
    await gesture.moveBy(const Offset(6, -30));
    await gesture.moveBy(const Offset(6, -30));
    await gesture.up();
    expect(scroll.offset, greaterThan(0));
    expect(v.changes, isEmpty);
  });

  testWidgets('screen reader and arrow keys step the value', (tester) async {
    final handle = tester.ensureSemantics();
    final v = _Value(0.5);
    await tester.pumpWidget(_app(v));
    final node = tester.getSemantics(find.byType(M3Slider));
    expect(
        node,
        isSemantics(
          label: 'Bass',
          value: '50%',
          increasedValue: '55%',
          decreasedValue: '45%',
          isSlider: true,
          isEnabled: true,
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ));
    final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
    owner.performAction(node.id, SemanticsAction.increase);
    expect(v.value, closeTo(0.55, 1e-9));
    await tester.pump();
    owner.performAction(node.id, SemanticsAction.decrease);
    expect(v.value, closeTo(0.5, 1e-9));
    expect(v.starts, hasLength(2));
    expect(v.ends, hasLength(2));

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(v.value, closeTo(0.55, 1e-9));
    await tester.pumpWidget(_app(v, direction: TextDirection.rtl));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(v.value, closeTo(0.5, 1e-9));
    handle.dispose();
  });

  testWidgets('a piece of track too short for its corners is not drawn',
      (tester) async {
    // 0.035 of 200 dp of travel leaves 1 dp before the handle's gap.
    await tester.pumpWidget(_app(_Value(0.035)));
    final paint = tester.widget<CustomPaint>(find.descendant(
        of: find.byType(M3Slider), matching: find.byType(CustomPaint)));
    final canvas = TestRecordingCanvas();
    paint.painter!.paint(canvas, const Size(_long, 48));
    final pieces = canvas.invocations
        .where((c) => c.invocation.memberName == #drawRRect)
        .map((c) => c.invocation.positionalArguments.first as RRect)
        .where((r) => r.height == 16);
    expect(pieces, hasLength(1), reason: 'only what is left to fill');
  });

  testWidgets('disabled takes nothing', (tester) async {
    final handle = tester.ensureSemantics();
    final v = _Value(0.5);
    await tester.pumpWidget(_app(v, enabled: false));
    await tester.tapAt(_at(tester, 180));
    await tester.drag(find.byType(M3Slider), const Offset(60, 0));
    expect(v.changes, isEmpty);
    expect(v.starts, isEmpty);
    expect(
        tester.getSemantics(find.byType(M3Slider)),
        isSemantics(
            isSlider: true, isEnabled: false, hasIncreaseAction: false));
    handle.dispose();
  });

  testWidgets('the value shows while held, in any direction and text size',
      (tester) async {
    for (final axis in Axis.values) {
      for (final direction in TextDirection.values) {
        final v = _Value(0.5);
        await tester.pumpWidget(_app(v,
            axis: axis, direction: direction, textScale: 1.3, reduced: true));
        expect(tester.getSize(find.byType(M3Slider)).shortestSide, 48);
        final gesture =
            await tester.startGesture(tester.getCenter(find.byType(M3Slider)));
        await gesture.moveBy(axis == Axis.horizontal
            ? const Offset(30, 0)
            : const Offset(0, 30));
        await tester.pump();
        expect(find.byType(M3Slider), paints..paragraph());
        await gesture.up();
        await tester.pump();
        expect(find.byType(M3Slider), isNot(paints..paragraph()));
      }
    }
    expect(tester.takeException(), isNull);
  });
}
