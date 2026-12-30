import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';

/// The theme on a phone of a given size. Everything is put back after the test.
Future<void> pumpHost(
  WidgetTester tester,
  Widget home, {
  Size size = const Size(360, 640),
  double top = 0,
  double bottom = 0,
  double textScale = 1,
  bool rtl = false,
  bool reduced = false,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1
    ..padding = FakeViewPadding(top: top, bottom: bottom)
    ..viewPadding = FakeViewPadding(top: top, bottom: bottom);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      FakeAccessibilityFeatures(disableAnimations: reduced);
  addTearDown(
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(MaterialApp(
    theme: M3Theme.build(
        scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
        black: false),
    builder: (context, child) => Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: child!,
    ),
    home: home,
  ));
}

/// What [finder]'s custom painter draws, as (method, first argument).
List<(Symbol, Object?)> paintCalls(WidgetTester tester, Finder finder) {
  final paint = tester.widget<CustomPaint>(finder);
  final box = tester.renderObject<RenderBox>(finder);
  final canvas = TestRecordingCanvas();
  paint.painter!.paint(canvas, box.size);
  return [
    for (final call in canvas.invocations)
      (
        call.invocation.memberName,
        call.invocation.positionalArguments.isEmpty
            ? null
            : call.invocation.positionalArguments.first,
      )
  ];
}

/// The rounded rectangles [finder]'s painter draws.
List<RRect> paintedRRects(WidgetTester tester, Finder finder) => [
      for (final (method, arg) in paintCalls(tester, finder))
        if (method == #drawRRect) arg! as RRect,
    ];
