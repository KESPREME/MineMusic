import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

const frame = Duration(milliseconds: 8);

final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF6750A4));

Widget app(
  Widget child, {
  bool reduced = false,
  bool rtl = false,
  double textScale = 1,
  double width = 360,
}) =>
    MaterialApp(
      theme: ThemeData(colorScheme: scheme),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: Center(child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    );

/// Haptics go to a list, not to the platform.
List<M3Haptic> catchHaptics() {
  final felt = <M3Haptic>[];
  setUp(() {
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);
  return felt;
}

Future<void> frames(WidgetTester tester, [int count = 100]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(frame);
  }
}

List<Invocation> _painted(WidgetTester tester, Finder finder) {
  final canvas = TestRecordingCanvas();
  tester
      .renderObject(finder)
      .paint(TestRecordingPaintingContext(canvas), Offset.zero);
  return [for (final call in canvas.invocations) call.invocation];
}

/// The containers [finder] is painting right now, in paint order.
List<RRect> rrects(WidgetTester tester, Finder finder) => [
      for (final call in _painted(tester, finder))
        if (call.memberName == #drawRRect) call.positionalArguments[0] as RRect,
    ];

List<Paint> rrectPaints(WidgetTester tester, Finder finder) => [
      for (final call in _painted(tester, finder))
        if (call.memberName == #drawRRect) call.positionalArguments[1] as Paint,
    ];

List<Path> paths(WidgetTester tester, Finder finder) => [
      for (final call in _painted(tester, finder))
        if (call.memberName == #drawPath) call.positionalArguments[0] as Path,
    ];

/// How many render objects are laid out while [body] runs.
Future<int> layoutsDuring(Future<void> Function() body) async {
  var count = 0;
  final print = debugPrint;
  debugPrint = (message, {wrapWidth}) {
    if (message != null && message.startsWith('Laying out')) count++;
  };
  debugPrintLayouts = true;
  try {
    await body();
  } finally {
    debugPrintLayouts = false;
    debugPrint = print;
  }
  return count;
}
