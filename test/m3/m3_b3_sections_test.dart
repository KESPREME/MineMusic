import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_carousel.dart';
import 'package:music_streaming_app/m3/components/m3_shaped_art.dart';
import 'package:music_streaming_app/m3/gallery/gallery_tape.dart';
import 'package:music_streaming_app/m3/gallery/sections/carousel_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/loading_indicator_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/pull_refresh_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/shaped_art_section.dart';

const _beat = Duration(milliseconds: 1600);

ThemeData _theme(Brightness brightness, {bool black = false}) {
  var scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF6750A4), brightness: brightness);
  if (black) scheme = scheme.copyWith(surface: const Color(0xFF000000));
  return ThemeData(colorScheme: scheme);
}

void main() {
  const sections = <String, Widget>{
    'loading indicator': LoadingIndicatorSection(),
    'carousel': CarouselSection(),
    'shaped art': ShapedArtSection(),
    'pull refresh': PullRefreshSection(),
  };
  final themes = {
    'light': _theme(Brightness.light),
    'dark': _theme(Brightness.dark),
    'black': _theme(Brightness.dark, black: true),
  };

  Future<void> show(
      WidgetTester tester, Widget section, ThemeData theme) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 1200);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: GalleryTape(
            child: Scaffold(body: SingleChildScrollView(child: section)),
          ),
        ),
      ),
    ));
  }

  /// One beat of the tape, then long enough for what it started.
  Future<void> beat(WidgetTester tester) async {
    await tester.pump(_beat);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> end(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  for (final MapEntry(key: name, value: section) in sections.entries) {
    for (final MapEntry(key: mode, value: theme) in themes.entries) {
      testWidgets('$name fits 360 dp at text x1.3, $mode', (tester) async {
        await show(tester, section, theme);
        await beat(tester);
        await beat(tester);
        expect(tester.takeException(), isNull);
        await end(tester);
      });
    }
  }

  testWidgets('the tape moves the carousels and plays the art', (tester) async {
    await show(tester, const CarouselSection(), themes['light']!);
    final list = find.descendant(
        of: find.byType(M3Carousel).first, matching: find.byType(Scrollable));
    await beat(tester);
    expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(0));
    await end(tester);

    await show(tester, const ShapedArtSection(), themes['light']!);
    bool playing() =>
        tester.widget<M3ShapedArt>(find.byType(M3ShapedArt).first).active;
    expect(playing(), isFalse);
    await beat(tester);
    expect(playing(), isTrue);
    await end(tester);
  });

  testWidgets('the tape starts a refresh and ends it', (tester) async {
    await show(tester, const PullRefreshSection(), themes['light']!);
    expect(find.text('Refreshed 0 times'), findsOneWidget);
    await beat(tester);
    await beat(tester);
    expect(find.text('Refreshed 1 times'), findsOneWidget);
    await end(tester);
  });
}
