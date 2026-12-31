import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';

/// A themed page for one control, shared by the tests of these components.
Widget host(Widget child,
        {bool rtl = false,
        bool reduced = false,
        double scale = 1,
        double width = 360,
        Brightness brightness = Brightness.dark,
        bool black = false}) =>
    MaterialApp(
      theme: M3Theme.build(
          scheme: schemeFromSeed(M3Color.fallbackSeed, brightness),
          black: black),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              disableAnimations: reduced, textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: Scaffold(
              body: Center(child: SizedBox(width: width, child: child)),
            ),
          ),
        ),
      ),
    );

Future<void> frames(WidgetTester tester, [int count = 150]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 8));
  }
}
