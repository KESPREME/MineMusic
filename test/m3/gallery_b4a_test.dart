import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/gallery/gallery_tape.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_app_bar_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_dialog_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_fab_menu_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_mini_player_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_nav_bar_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_sheet_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_snack_section.dart';
import 'package:music_streaming_app/m3/gallery/sections/m3_toolbar_section.dart';

import 'host.dart';

const _sections = <Widget>[
  M3NavBarSection(),
  M3MiniPlayerSection(),
  M3SheetSection(),
  M3DialogSection(),
  M3SnackSection(),
  M3FabMenuSection(),
  M3ToolbarSection(),
  M3AppBarSection(),
];

void main() {
  for (final section in _sections) {
    testWidgets('${section.runtimeType} plays by itself at 360 dp, text x1.3',
        (tester) async {
      await pumpHost(
        tester,
        GalleryTape(
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: section,
            ),
          ),
        ),
        textScale: 1.3,
      );
      for (var beat = 0; beat < 5; beat++) {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 80));
          expect(tester.takeException(), isNull, reason: 'beat $beat');
        }
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });
  }
}
