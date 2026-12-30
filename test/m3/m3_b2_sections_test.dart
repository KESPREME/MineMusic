import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/m3/gallery/gallery_tape.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_slider_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_volume_slider_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_wavy_seek_bar_section.dart';

void main() {
  const sections = <String, Widget>{
    'seek bar': M3WavySeekBarSection(),
    'slider': M3SliderSection(),
    'volume': M3VolumeSliderSection(),
  };

  for (final MapEntry(:key, :value) in sections.entries) {
    testWidgets('$key plays itself at 360 dp and large text, both directions',
        (tester) async {
      tester.view
        ..physicalSize = const Size(360, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final direction in TextDirection.values) {
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: Directionality(textDirection: direction, child: child!),
          ),
          home: GalleryTape(
            key: ValueKey(direction),
            every: const Duration(milliseconds: 400),
            child: Scaffold(body: SingleChildScrollView(child: value)),
          ),
        ));
        // Three beats.
        for (var i = 0; i < 52; i++) {
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      expect(AmbientClock.instance.holders, 0);
    });
  }
}
