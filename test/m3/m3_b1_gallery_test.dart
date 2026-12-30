import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_play_pause.dart';
import 'package:music_streaming_app/m3/gallery/gallery_finger.dart';
import 'package:music_streaming_app/m3/gallery/gallery_tape.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_button_group_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_buttons_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_connected_group_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_play_pause_section.dart';

import 'b1_harness.dart';

const _sections = [
  M3PlayPauseSection(),
  M3ButtonGroupSection(),
  M3ConnectedGroupSection(),
  M3ButtonsSection(),
];

void main() {
  catchHaptics();

  for (final section in _sections) {
    testWidgets(
        '${section.runtimeType} fits 360 dp at large text and runs '
        'its tape', (tester) async {
      tester.view.physicalSize = const Size(360, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final rtl in [false, true]) {
        await tester.pumpWidget(app(
          GalleryTape(child: SingleChildScrollView(child: section)),
          rtl: rtl,
          textScale: 1.3,
        ));
        for (var i = 0; i < 70; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the finger presses for real, on its beats only', (tester) async {
    var taps = 0;
    await tester.pumpWidget(app(GalleryTape(
      every: const Duration(seconds: 1),
      child: GalleryFinger(
        period: 2,
        child: M3PlayPause(playing: false, onPressed: () => taps++),
      ),
    )));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(taps, 0, reason: 'beat 1 is not its turn');
    await tester.pump(const Duration(milliseconds: 600));
    await frames(tester);
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a section can leave with a finger still down', (tester) async {
    await tester.pumpWidget(
      app(
        GalleryTape(
          every: const Duration(seconds: 1),
          child: GalleryFinger(
            child: M3PlayPause(playing: false, onPressed: () {}),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
