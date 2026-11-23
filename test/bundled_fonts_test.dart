import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:music_streaming_app/theme/app_font.dart';

/// Every face the app draws with by default is bundled in `assets/google_fonts/`,
/// so none is fetched at runtime: a fetched face arrives after the text is laid
/// out (a visible jump) and is missing offline (docs/PLAN-motion-120fps.md 7.3).
/// Runtime fetching itself stays on: the font picker needs it for other families.
///
/// google_fonts looks a face up by file name, `<Family>-<Weight><Italic>.ttf`
/// (a regular italic is `-Italic`), anywhere in the asset manifest.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late bool fetching;
  setUpAll(() {
    fetching = GoogleFonts.config.allowRuntimeFetching;
    GoogleFonts.config.allowRuntimeFetching = false;
  });
  tearDownAll(() => GoogleFonts.config.allowRuntimeFetching = fetching);
  setUp(AppFont.debugReset);
  tearDown(AppFont.debugReset);

  /// Completes only if every font requested so far came out of the bundle (with
  /// fetching off, a missing face throws).
  Future<void> allFromBundle() => expectLater(GoogleFonts.pendingFonts(), completes);

  group('the files', () {
    const expected = [
      // Caveat, the Library hero's handwritten note (upright: it has no italic).
      'Caveat-SemiBold.ttf',
      // Plus Jakarta Sans Light, the default family one weight step lighter.
      'PlusJakartaSans-Light.ttf',
      // The italic caption in Settings, at the default weight and one step
      // lighter and bolder.
      'PlusJakartaSans-LightItalic.ttf',
      'PlusJakartaSans-Italic.ttf',
      'PlusJakartaSans-MediumItalic.ttf',
      // Their licences.
      'OFL.txt',
      'OFL-Caveat.txt',
    ];

    for (final name in expected) {
      test('assets/google_fonts/$name is bundled', () {
        final file = File('assets/google_fonts/$name');
        expect(file.existsSync(), isTrue, reason: 'google_fonts would fetch it at runtime');
        expect(file.lengthSync(), greaterThan(1000));
      });
    }
  });

  group('the faces resolve from the bundle with runtime fetching off', () {
    test('Caveat as the Library hero asks for it (italic w600: Caveat has no italic)', () async {
      final style = GoogleFonts.caveat(fontStyle: FontStyle.italic, fontWeight: FontWeight.w600);
      expect(style.fontFamily, 'Caveat_600');
      await allFromBundle();
    });

    test('the Settings caption (italic) at every weight setting', () async {
      expect(AppFont.style(fontSize: 12, fontStyle: FontStyle.italic).fontFamily, 'PlusJakartaSans_italic');
      AppFont.apply(weightDelta: -1);
      expect(AppFont.style(fontSize: 12, fontStyle: FontStyle.italic).fontFamily, 'PlusJakartaSans_300italic');
      AppFont.apply(weightDelta: 1);
      expect(AppFont.style(fontSize: 12, fontStyle: FontStyle.italic).fontFamily, 'PlusJakartaSans_500italic');
      await allFromBundle();
    });

    test('every upright weight the app draws, at every weight setting', () async {
      final families = <String?>{};
      for (final delta in [-1, 0, 1]) {
        AppFont.apply(weightDelta: delta);
        for (final w in [null, ...FontWeight.values.sublist(3)]) {
          // w400 .. w900, and no weight at all (regular).
          families.add(AppFont.style(fontWeight: w).fontFamily);
        }
      }
      expect(families, contains('PlusJakartaSans_300'), reason: 'Lighter turns regular into Light');
      await allFromBundle();
    });
  });
}
