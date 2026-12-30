import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

/// Like pumpHost, with the providers above the app so pushed pages see them.
Future<void> pumpScreen(
  WidgetTester tester,
  Widget home, {
  List<SingleChildWidget> providers = const [],
  Size size = const Size(360, 640),
  double textScale = 1,
  bool rtl = false,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final app = MaterialApp(
    theme: M3Theme.build(
        scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
        black: false),
    builder: (context, child) => Directionality(
      textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
      child: child!,
    ),
    home: home,
  );
  await tester.pumpWidget(providers.isEmpty
      ? app
      : MultiProvider(providers: providers, child: app));
  await settle(tester);
}

/// Long enough for springs and route changes; loaders never stop, so no
/// pumpAndSettle.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}
