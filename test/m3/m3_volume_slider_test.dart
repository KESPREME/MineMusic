import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_slider.dart';
import 'package:music_streaming_app/m3/components/m3_volume_slider.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

Widget _app(double value,
        {ValueChanged<double>? onChanged,
        TextDirection direction = TextDirection.ltr}) =>
    MaterialApp(
      home: Directionality(
        textDirection: direction,
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: 204,
              child: M3VolumeSlider(value: value, onChanged: onChanged),
            ),
          ),
        ),
      ),
    );

/// Where along the canvas the icon's middle is painted.
double _iconAt(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(find.descendant(
      of: find.byType(M3Slider), matching: find.byType(CustomPaint)));
  final canvas = TestRecordingCanvas();
  paint.painter!.paint(canvas, const Size(204, 48));
  final calls = canvas.invocations.map((c) => c.invocation).toList();
  final glyph = calls.indexWhere((c) => c.memberName == #drawParagraph);
  return calls
      .sublist(0, glyph)
      .lastWhere((c) => c.memberName == #translate)
      .positionalArguments
      .first as double;
}

IconData _icon(WidgetTester tester) =>
    tester.widget<M3Slider>(find.byType(M3Slider)).icon!;

void main() {
  tearDown(M3Haptics.debugReset);

  testWidgets('the icon says how loud, inside the filled track while it fits',
      (tester) async {
    await tester.pumpWidget(_app(1, onChanged: (_) {}));
    expect(_icon(tester), Icons.volume_up_rounded);
    expect(_iconAt(tester), 15);
    expect(tester.widget<M3Slider>(find.byType(M3Slider)).trackThickness, 24);

    await tester.pumpWidget(_app(0.3, onChanged: (_) {}));
    expect(_icon(tester), Icons.volume_down_rounded);
    expect(_iconAt(tester), 15);

    await tester.pumpWidget(_app(0, onChanged: (_) {}));
    expect(_icon(tester), Icons.volume_off_rounded);
    expect(_iconAt(tester), greaterThan(15), reason: 'past the handle');

    await tester
        .pumpWidget(_app(0, onChanged: (_) {}, direction: TextDirection.rtl));
    expect(_iconAt(tester), greaterThan(150), reason: 'the right end');
  });

  testWidgets('is named, speaks a percentage and ticks on reaching silence',
      (tester) async {
    final handle = tester.ensureSemantics();
    final felt = <M3Haptic>[];
    M3Haptics.perform = felt.add;
    final asked = <double>[];
    await tester.pumpWidget(_app(0.4, onChanged: asked.add));
    expect(tester.getSemantics(find.byType(M3Slider)),
        isSemantics(label: 'Volume', value: '40%', isSlider: true));
    final rect = tester.getRect(find.byType(M3Slider));
    await tester.tapAt(Offset(rect.left + 1, rect.center.dy));
    expect(asked, [0]);
    expect(felt, [M3Haptic.step]);
    handle.dispose();
  });
}
