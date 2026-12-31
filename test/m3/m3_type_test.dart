import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_color.dart';
import 'package:music_streaming_app/m3/tokens/m3_type.dart';
import 'package:music_streaming_app/theme/app_font.dart';

List<TextStyle> all(TextTheme t) => [
      t.displayLarge!, t.displayMedium!, t.displaySmall!, //
      t.headlineLarge!, t.headlineMedium!, t.headlineSmall!,
      t.titleLarge!, t.titleMedium!, t.titleSmall!,
      t.bodyLarge!, t.bodyMedium!, t.bodySmall!,
      t.labelLarge!, t.labelMedium!, t.labelSmall!,
    ];

double? axis(TextStyle s, String tag) =>
    s.fontVariations?.where((v) => v.axis == tag).firstOrNull?.value;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(AppFont.debugReset);
  tearDown(AppFont.debugReset);

  const ink = Color(0xFF123456);

  test('the Material 3 sizes, line heights, tracking and weights', () {
    final t = M3Type.build(color: ink);
    const sizes = [57, 45, 36, 32, 28, 24, 22, 16, 14, 16, 14, 12, 14, 12, 11];
    const lines = [64, 52, 44, 40, 36, 32, 28, 24, 20, 24, 20, 16, 20, 16, 16];
    const tracking = [
      -0.25, 0, 0, 0, 0, 0, 0, 0.15, 0.1, 0.5, 0.25, 0.4, 0.1, 0.5, 0.5 //
    ];
    const weights = [
      400, 400, 400, 400, 400, 400, 400, 500, 500, 400, 400, 400, 500, 500, 500 //
    ];
    for (final (name, theme, heavier) in [
      ('baseline', t.baseline, false),
      ('emphasized', t.emphasized, true),
    ]) {
      final styles = all(theme);
      for (var i = 0; i < styles.length; i++) {
        final s = styles[i];
        // Display and headline: 600, and tighter.
        final loud = heavier && i < 6;
        final weight = !heavier
            ? weights[i]
            : loud
                ? 600
                : (weights[i] == 400 ? 500 : 700);
        expect(s.fontSize, sizes[i], reason: '$name $i');
        expect(s.fontSize! * s.height!, closeTo(lines[i], 0.01));
        expect(s.letterSpacing, loud ? -0.5 : tracking[i]);
        expect(s.fontWeight!.value, weight, reason: '$name $i');
        expect(axis(s, 'wght'), weight, reason: 'the variable axis');
        expect(axis(s, 'opsz'), sizes[i]);
        expect(s.fontFamily, 'Google Sans Flex');
        expect(s.color, ink);
      }
    }
  });

  test('only the emphasized display and headline styles are round', () {
    final t = M3Type.build(color: ink);
    final loud = all(t.emphasized);
    for (var i = 0; i < loud.length; i++) {
      expect(axis(loud[i], 'ROND'), i < 6 ? 100 : 0, reason: '$i');
      expect(axis(all(t.baseline)[i], 'ROND'), 0);
    }
  });

  test('the text weight setting moves face and axis together', () {
    AppFont.apply(weightDelta: 1);
    final s = M3Type.build(color: ink).baseline.bodyLarge!;
    expect(s.fontWeight, FontWeight.w500);
    expect(axis(s, 'wght'), 500);
  });

  test('a font picked in Settings is used', () {
    AppFont.apply(family: 'Manrope');
    GoogleFonts.config.allowRuntimeFetching = false;
    addTearDown(() => GoogleFonts.config.allowRuntimeFetching = true);
    // The face itself cannot be loaded in a test; only the choice matters.
    late M3Type t;
    runZonedGuarded(() => t = M3Type.build(color: ink), (e, s) {});
    for (final s in [...all(t.baseline), ...all(t.emphasized)]) {
      expect(s.fontFamily, contains('Manrope'));
      expect(s.fontVariations, isNull);
    }
  });

  test('times do not jump', () {
    final s = M3Type.tabular(const TextStyle());
    expect(s.fontFeatures, contains(const FontFeature.tabularFigures()));
  });

  testWidgets('of(context) hands out both sets', (tester) async {
    late M3Type type;
    await tester.pumpWidget(MaterialApp(
      theme: M3Theme.build(
          scheme: schemeFromSeed(M3Color.fallbackSeed, Brightness.dark),
          black: false),
      home: Builder(builder: (context) {
        type = M3Type.of(context);
        return const SizedBox();
      }),
    ));
    expect(type.baseline.titleLarge!.fontSize, 22);
    expect(type.baseline.titleLarge!.fontWeight, FontWeight.w400);
    expect(type.emphasized.titleLarge!.fontWeight, FontWeight.w500);
  });

  test('a short last word stays with the one before it', () {
    expect(m3NoOrphan('Dark Horse (feat. Juicy J)'),
        'Dark Horse (feat. Juicy\u00A0J)');
    expect(m3NoOrphan('The Less I Know the Better'),
        'The Less I Know the Better');
    expect(m3NoOrphan('Song A'), 'Song A');
    expect(m3NoOrphan('Supercalifragilistic'), 'Supercalifragilistic');
  });

  test('the face and its licence ship with the app', () async {
    final font = await rootBundle.load('assets/m3_fonts/GoogleSansFlex.ttf');
    expect(font.lengthInBytes, greaterThan(1 << 20));
    expect(await rootBundle.loadString('assets/m3_fonts/OFL-GoogleSansFlex.txt'),
        contains('SIL Open Font License'));
    expect(await rootBundle.loadString('FontManifest.json'),
        contains('Google Sans Flex'));
  });
}
