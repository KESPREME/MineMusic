import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/gallery/gallery_tape.dart';
import 'package:music_streaming_app/m3/gallery/sections/chip_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/empty_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/search_field_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/switch_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/track_row_section.dart';

import 'm3_host.dart';

void main() {
  const sections = <Widget>[
    TrackRowSection(),
    ChipSection(),
    SwitchSection(),
    SearchFieldSection(),
    EmptySection(),
  ];
  for (final section in sections) {
    testWidgets('${section.runtimeType} plays itself at 360 dp and x1.3',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host(
        GalleryTape(
          every: const Duration(milliseconds: 100),
          child: SingleChildScrollView(child: section),
        ),
        scale: 1.3,
        brightness: Brightness.light,
      ));
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
