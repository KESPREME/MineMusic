import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ratchet on raw motion literals.
///
/// Durations and curves belong in `lib/design/tokens/motion.dart` (`Motion.*`),
/// so a reskin or a reduced-motion rule touches one file. The code predates the
/// tokens, so the literals that exist today are tolerated and counted here; the
/// count may fall but never rise. Files are migrated only when a change touches
/// them anyway, and the baseline is lowered in the same commit.
///
/// Counted over `lib/**/*.dart`, text occurrences (comments included), outside:
/// `lib/design/` and `lib/m3/tokens/` (the tokens themselves), `lib/m3/gallery/`
/// (a separate entry point, not in the app), the lyric engine
/// (`lib/services/lyrics/`, `lib/widgets/lyric_line/`) and Material You files.
const int _durationLiteralBaseline = 248;
const int _curvesLiteralBaseline = 108;

final RegExp _durationLiteral = RegExp(r'Duration\(\s*milliseconds\s*:');
final RegExp _curvesLiteral = RegExp(r'\bCurves\.');

/// Whether the file at [path] (forward slashes, relative to the repo root) is
/// counted.
@visibleForTesting
bool isGuarded(String path) {
  if (!path.endsWith('.dart')) return false;
  if (path.startsWith('lib/design/')) return false;
  if (path.startsWith('lib/m3/tokens/')) return false;
  if (path.startsWith('lib/m3/gallery/')) return false;
  if (path.startsWith('lib/services/lyrics/')) return false;
  if (path.startsWith('lib/widgets/lyric_line/')) return false;
  if (path.contains('material_you')) return false;
  return true;
}

@visibleForTesting
int countDurationLiterals(String source) =>
    _durationLiteral.allMatches(source).length;

@visibleForTesting
int countCurvesLiterals(String source) =>
    _curvesLiteral.allMatches(source).length;

void main() {
  group('literal counter', () {
    test('counts a raw Duration, with or without const and spacing', () {
      expect(countDurationLiterals('x(const Duration(milliseconds: 200))'), 1);
      expect(countDurationLiterals('Duration(milliseconds:1)'), 1);
      expect(countDurationLiterals('Duration(\n  milliseconds: 90)'), 1);
      expect(countDurationLiterals('Duration(seconds: 2)'), 0);
      expect(countDurationLiterals('Motion.fast'), 0);
    });

    test('counts Curves. but not a lookalike name', () {
      expect(countCurvesLiterals('curve: Curves.easeOut, c: Curves.linear'), 2);
      expect(countCurvesLiterals('MyCurves.easeOut'), 0);
      expect(countCurvesLiterals('Motion.enter'), 0);
    });

    test('an added literal raises the count', () {
      const before = 'a(Motion.fast);';
      const after = 'a(Motion.fast); b(const Duration(milliseconds: 250));';
      expect(
        countDurationLiterals(after),
        greaterThan(countDurationLiterals(before)),
      );
    });
  });

  group('guarded paths', () {
    test('counts ordinary lib files', () {
      expect(isGuarded('lib/screens/home_screen.dart'), isTrue);
      expect(isGuarded('lib/widgets/glass_card.dart'), isTrue);
    });

    test('skips tokens, the lyric engine and Material You files', () {
      expect(isGuarded('lib/design/tokens/motion.dart'), isFalse);
      expect(isGuarded('lib/design/motion/anything.dart'), isFalse);
      expect(isGuarded('lib/services/lyrics/lyrics_service.dart'), isFalse);
      expect(isGuarded('lib/widgets/lyric_line/lyric_sub_line.dart'), isFalse);
      expect(isGuarded('lib/screens/material_you_screen.dart'), isFalse);
      expect(isGuarded('lib/material_you/chip.dart'), isFalse);
    });

    test('ignores non-Dart files', () {
      expect(isGuarded('lib/readme.md'), isFalse);
    });
  });

  group('motion literal ratchet', () {
    late int durations;
    late int curves;

    setUpAll(() {
      final root = Directory('lib');
      expect(root.existsSync(), isTrue,
          reason: 'run from the repo root: flutter test');
      durations = 0;
      curves = 0;
      for (final entity in root.listSync(recursive: true)) {
        if (entity is! File) continue;
        final path = entity.path.replaceAll('\\', '/');
        if (!isGuarded(path)) continue;
        // allowMalformed: a stray non-UTF-8 byte in a comment must not hide a file.
        final source = utf8.decode(entity.readAsBytesSync(), allowMalformed: true);
        durations += countDurationLiterals(source);
        curves += countCurvesLiterals(source);
      }
    });

    test('raw Duration(milliseconds:) literals do not rise', () {
      expect(
        durations,
        lessThanOrEqualTo(_durationLiteralBaseline),
        reason: 'Duration(milliseconds:) literals in lib/ rose to $durations '
            '(baseline $_durationLiteralBaseline). Use a Motion.* duration from '
            'lib/design/tokens/motion.dart (Motion.fast, normal, emphasized, '
            'sheet, page, ...), or add a token there.',
      );
      if (durations < _durationLiteralBaseline) {
        debugPrint('Duration literals fell to $durations: lower '
            '_durationLiteralBaseline from $_durationLiteralBaseline to $durations.');
      }
    });

    test('raw Curves.* literals do not rise', () {
      expect(
        curves,
        lessThanOrEqualTo(_curvesLiteralBaseline),
        reason: 'Curves.* literals in lib/ rose to $curves '
            '(baseline $_curvesLiteralBaseline). Use a Motion.* curve from '
            'lib/design/tokens/motion.dart (Motion.enter, exit, standard, '
            'pageCurve, ...), or add a token there.',
      );
      if (curves < _curvesLiteralBaseline) {
        debugPrint('Curves literals fell to $curves: lower '
            '_curvesLiteralBaseline from $_curvesLiteralBaseline to $curves.');
      }
    });
  });
}
