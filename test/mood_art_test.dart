import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/m3/pages/home/m3_genres_page.dart';
import 'package:music_streaming_app/m3/theme/m3_theme.dart';
import 'package:music_streaming_app/m3/tokens/m3_motion.dart';
import 'package:music_streaming_app/models/discover_models.dart';
import 'package:music_streaming_app/widgets/home_sections.dart'
    show EditorialMoodTile;
import 'package:music_streaming_app/widgets/mood_art/mood_art_painter.dart';
import 'package:music_streaming_app/widgets/mood_art/mood_art_spec.dart';
import 'package:music_streaming_app/widgets/mood_art/mood_cover_art.dart';

double _linearize(int channel) {
  final s = channel / 255.0;
  return s <= 0.03928 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
}

double _relativeLuminance(int r, int g, int b) =>
    0.2126 * _linearize(r) + 0.7152 * _linearize(g) + 0.0722 * _linearize(b);

double _wcagContrast(Color fg, int bgR, int bgG, int bgB) {
  final l1 = _relativeLuminance(
    (fg.r * 255).round(),
    (fg.g * 255).round(),
    (fg.b * 255).round(),
  );
  final l2 = _relativeLuminance(bgR, bgG, bgB);
  final hi = math.max(l1, l2);
  final lo = math.min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}

Future<double> _minLabelZoneContrast({
  required MoodArtSpec spec,
  required Brightness brightness,
  required double phase,
  int width = 160,
  int height = 100,
  double labelProtectionScale = 1.0,
  double labelWidthFraction = 0.56,
  double labelTopFraction = 0.64,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final painter = MoodArtPainter(
    spec: spec,
    brightness: brightness,
    staticPhase: phase,
    labelProtectionScale: labelProtectionScale,
  );
  painter.paint(canvas, Size(width.toDouble(), height.toDouble()));
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();

  final data = bytes!.buffer.asUint8List();
  final ink = spec.paletteFor(brightness).ink;

  // Lower-left typography zone (matches actual Text bounds, not right-side art).
  final yStart = (height * labelTopFraction).round();
  final yEnd = (height * 0.92).round();
  final xStart = 12;
  final xEnd = (width * labelWidthFraction).round();

  var minRatio = double.infinity;
  for (var y = yStart; y < yEnd; y += 2) {
    for (var x = xStart; x < xEnd; x += 2) {
      final offset = (y * width + x) * 4;
      final r = data[offset];
      final g = data[offset + 1];
      final b = data[offset + 2];
      final ratio = _wcagContrast(ink, r, g, b);
      if (ratio < minRatio) minRatio = ratio;
    }
  }
  return minRatio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MoodArt WCAG 4.5:1 contrast over actual rendered art', () {
    const phases = [0.0, 0.16, 0.33, 0.50, 0.67, 0.84];

    for (final brightness in Brightness.values) {
      test(
          'every motif maintains >= 4.5:1 in lower-left label zone at 160x100 (${brightness.name})',
          () async {
        for (final entry in MoodArtCatalog.specs.entries) {
          for (final phase in phases) {
            final minRatio = await _minLabelZoneContrast(
              spec: entry.value,
              brightness: brightness,
              phase: phase,
            );
            expect(
              minRatio,
              greaterThanOrEqualTo(4.5),
              reason:
                  '${entry.key.name} (${brightness.name}) at phase=$phase dipped to ${minRatio.toStringAsFixed(2)}:1',
            );
          }
        }
      });

      test(
          'every motif maintains >= 4.5:1 with long names and 1.8x large text (${brightness.name})',
          () async {
        for (final entry in MoodArtCatalog.specs.entries) {
          for (final phase in phases) {
            final minRatio = await _minLabelZoneContrast(
              spec: entry.value,
              brightness: brightness,
              phase: phase,
              width: 170,
              height: 134,
              labelProtectionScale: 1.55,
              labelWidthFraction: 0.72,
              labelTopFraction: 0.52,
            );
            expect(
              minRatio,
              greaterThanOrEqualTo(4.5),
              reason:
                  '${entry.key.name} large-text (${brightness.name}) at phase=$phase dipped to ${minRatio.toStringAsFixed(2)}:1',
            );
          }
        }
      });
    }
  });

  group('MoodCoverArt motion gating and shared clock', () {
    testWidgets(
        'shared clock runs for visible cards, stops on reduced motion, hidden page, and background',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final spec = MoodArtCatalog.resolve('Chill');

      // 1. Visible card holds the shared clock.
      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 160,
          height: 110,
          child: MoodCoverArt(spec: spec, clock: clock),
        ),
      ));
      await tester.pump();
      expect(clock.holders, 1);
      expect(clock.isRunning, isTrue);
      expect(
        tester.state<MoodCoverArtState>(find.byType(MoodCoverArt)).isAnimating,
        isTrue,
      );

      // 2. App backgrounded -> clock stops immediately.
      clock.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(clock.isRunning, isFalse);
      clock.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(clock.isRunning, isTrue);

      // 3. System "remove animations" (disableAnimations) -> completely still.
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: SizedBox(
            width: 160,
            height: 110,
            child: MoodCoverArt(spec: spec, clock: clock),
          ),
        ),
      ));
      await tester.pump();
      expect(clock.holders, 0);
      expect(clock.isRunning, isFalse);
      expect(
        tester.state<MoodCoverArtState>(find.byType(MoodCoverArt)).isAnimating,
        isFalse,
      );

      // 4. App M3MotionScope reduced motion -> completely still.
      final reducedMotion = M3Motion(
        spatialFast: M3Motion.expressive.spatialFast,
        spatialDefault: M3Motion.expressive.spatialDefault,
        spatialSlow: M3Motion.expressive.spatialSlow,
        effectsFast: M3Motion.expressive.effectsFast,
        effectsDefault: M3Motion.expressive.effectsDefault,
        effectsSlow: M3Motion.expressive.effectsSlow,
        reduced: true,
      );
      await tester.pumpWidget(MaterialApp(
        home: M3MotionScope(
          motion: reducedMotion,
          child: SizedBox(
            width: 160,
            height: 110,
            child: MoodCoverArt(spec: spec, clock: clock),
          ),
        ),
      ));
      await tester.pump();
      expect(clock.holders, 0);

      // 5. Hidden page (TickerMode disabled) -> releases the clock.
      await tester.pumpWidget(MaterialApp(
        home: TickerMode(
          enabled: false,
          child: SizedBox(
            width: 160,
            height: 110,
            child: MoodCoverArt(spec: spec, clock: clock),
          ),
        ),
      ));
      await tester.pump();
      expect(clock.holders, 0);
    });

    testWidgets('stops moving when scrolled off screen vertically or horizontally',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final vController = ScrollController();
      final hController = ScrollController();
      addTearDown(() {
        vController.dispose();
        hController.dispose();
      });

      final cardKey = GlobalKey<MoodCoverArtState>();
      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 360,
          height: 600,
          child: SingleChildScrollView(
            controller: vController,
            child: Column(
              children: [
                SizedBox(
                  height: 120,
                  child: SingleChildScrollView(
                    controller: hController,
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 160,
                          height: 110,
                          child: MoodCoverArt(
                            key: cardKey,
                            spec: MoodArtCatalog.resolve('Electronic'),
                            clock: clock,
                          ),
                        ),
                        const SizedBox(width: 900),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 1200),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(cardKey.currentState!.isAnimating, isTrue);
      expect(clock.holders, 1);

      // Scroll horizontally past the card -> stops.
      hController.jumpTo(400);
      await tester.pump();
      await tester.pump();
      expect(cardKey.currentState!.isAnimating, isFalse);
      expect(clock.holders, 0);

      // Scroll back into horizontal view -> resumes.
      hController.jumpTo(0);
      await tester.pump();
      await tester.pump();
      expect(cardKey.currentState!.isAnimating, isTrue);

      // Scroll vertically past the rail -> stops.
      vController.jumpTo(500);
      await tester.pump();
      await tester.pump();
      expect(cardKey.currentState!.isAnimating, isFalse);
      expect(clock.holders, 0);
    });
  });

  group('Large system text & TalkBack semantics in both themes', () {
    const sampleMoods = [
      DiscoverMood(title: 'Feel Good', params: 'fg'),
      DiscoverMood(title: 'Dance & electronic', params: 'de'),
      DiscoverMood(title: 'Country & Americana', params: 'ca'),
      DiscoverMood(title: 'Hindi', params: 'hi'),
    ];

    for (final brightness in Brightness.values) {
      testWidgets('Glass EditorialMoodTile fits 1.8x text in ${brightness.name}',
          (tester) async {
        var tapped = false;
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: MediaQuery(
            data: const MediaQueryData(
              textScaler: TextScaler.linear(1.8),
              disableAnimations: true,
            ),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 170,
                  child: EditorialMoodTile(
                    label: 'Country & Americana',
                    onTap: () => tapped = true,
                  ),
                ),
              ),
            ),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.bySemanticsLabel('Country & Americana'), findsOneWidget);
        await tester.tap(find.text('Country & Americana'));
        expect(tapped, isTrue);
      });

      testWidgets('M3MoodTiles fits 1.8x text in ${brightness.name}',
          (tester) async {
        final theme = M3Theme.build(
          scheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF6750A4),
            brightness: brightness,
          ),
          black: false,
        );
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: MediaQuery(
            data: const MediaQueryData(
              textScaler: TextScaler.linear(1.8),
              disableAnimations: true,
            ),
            child: const Scaffold(
              body: SingleChildScrollView(
                child: M3MoodTiles(moods: sampleMoods),
              ),
            ),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        for (final m in sampleMoods) {
          expect(find.bySemanticsLabel(m.title), findsOneWidget);
        }
      });
    }
  });
}
