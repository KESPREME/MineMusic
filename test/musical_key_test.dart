import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/musical_key.dart';

/// THE KEY OF A SONG AND THE CAMELOT WHEEL (AM3).
///
/// Camelot codes are checked against the wheel as DJs print it (C major 8B, A minor 8A, one step
/// clockwise = a fifth up). The key finder is checked on chord loops built here: the answer is
/// known by construction. How it does on recordings is not measured.

const int rate = 11025;

double hz(int midi) => 440 * math.pow(2, (midi - 69) / 12).toDouble();

/// A chord loop: each chord is a list of MIDI notes (4 harmonics each), [chordSeconds] long,
/// repeated to [seconds].
Int16List loop(List<List<int>> chords, {double chordSeconds = 1.5, double seconds = 40}) {
  final n = (seconds * rate).round();
  final out = Float64List(n);
  for (var i = 0; i < n; i++) {
    final chord = chords[(i / (chordSeconds * rate)).floor() % chords.length];
    var s = 0.0;
    for (final note in chord) {
      for (var h = 1; h <= 4; h++) {
        s += math.sin(2 * math.pi * hz(note) * h * i / rate) / h;
      }
    }
    out[i] = s;
  }
  var peak = 0.0;
  for (final v in out) {
    peak = math.max(peak, v.abs());
  }
  final pcm = Int16List(n);
  for (var i = 0; i < n; i++) {
    pcm[i] = (out[i] / peak * 20000).round();
  }
  return pcm;
}

void main() {
  group('Camelot', () {
    test('codes of the 24 keys match the wheel', () {
      const major = {
        0: '8B', 7: '9B', 2: '10B', 9: '11B', 4: '12B', 11: '1B', //
        6: '2B', 1: '3B', 8: '4B', 3: '5B', 10: '6B', 5: '7B',
      };
      const minor = {
        9: '8A', 4: '9A', 11: '10A', 6: '11A', 1: '12A', 8: '1A', //
        3: '2A', 10: '3A', 5: '4A', 0: '5A', 7: '6A', 2: '7A',
      };
      major.forEach((tonic, code) {
        expect(MusicalKey(tonic: tonic, minor: false, strength: 1).camelot, code, reason: 'major $tonic');
      });
      minor.forEach((tonic, code) {
        expect(MusicalKey(tonic: tonic, minor: true, strength: 1).camelot, code, reason: 'minor $tonic');
      });
    });

    test('a code reads back to its key, for all 24', () {
      for (final minor in [false, true]) {
        for (var tonic = 0; tonic < 12; tonic++) {
          final k = MusicalKey(tonic: tonic, minor: minor, strength: 0.7);
          final back = MusicalKey.fromCamelot(k.camelot, 0.7)!;
          expect((back.tonic, back.minor), (tonic, minor), reason: k.camelot);
        }
      }
      expect(MusicalKey.fromCamelot('13A', 1), isNull);
      expect(MusicalKey.fromCamelot('0B', 1), isNull);
      expect(MusicalKey.fromCamelot('8C', 1), isNull);
      expect(MusicalKey.fromCamelot('', 1), isNull);
      expect(MusicalKey.fromCamelot('A8', 1), isNull);
    });

    test('names', () {
      expect(const MusicalKey(tonic: 9, minor: true, strength: 1).name, 'A minor');
      expect(const MusicalKey(tonic: 0, minor: false, strength: 1).name, 'C major');
    });

    test('distance: same code 0, neighbours and the relative 1, opposite side of the wheel 6-7', () {
      expect(camelotDistance('8A', '8A'), 0);
      expect(camelotDistance('8A', '9A'), 1);
      expect(camelotDistance('8A', '7A'), 1);
      expect(camelotDistance('8A', '8B'), 1, reason: 'the relative major');
      expect(camelotDistance('8A', '9B'), 2);
      expect(camelotDistance('8A', '10A'), 2);
      expect(camelotDistance('8A', '11A'), 3);
      expect(camelotDistance('8A', '12A'), 4);
      expect(camelotDistance('8A', '2A'), 6);
      expect(camelotDistance('8A', '2B'), 7);
      expect(camelotDistance('12B', '1B'), 1, reason: 'the wheel closes');
      expect(camelotDistance('1A', '12A'), 1);
      expect(camelotDistance('1A', '12B'), 2);
      expect(camelotDistance('8A', 'x'), 8, reason: 'not a code: as far as it gets');
    });

    test('distance is symmetric over every pair', () {
      final codes = [for (var n = 1; n <= 12; n++) ...['${n}A', '${n}B']];
      for (final a in codes) {
        for (final b in codes) {
          expect(camelotDistance(a, b), camelotDistance(b, a), reason: '$a $b');
          expect(camelotDistance(a, b), lessThanOrEqualTo(7));
        }
      }
    });
  });

  group('key finder', () {
    test('an A minor chord loop (Am, Dm, E, Am) is 8A', () {
      final k = KeyFinder.of(
          loop([
            [57, 60, 64], // A C E
            [62, 65, 69], // D F A
            [52, 56, 59], // E G# B
            [57, 60, 64],
          ]),
          rate)!;
      expect(k.camelot, '8A');
      expect(k.name, 'A minor');
      expect(k.isConfident, isTrue);
    });

    test('a C major chord loop (C, F, G, C) is 8B', () {
      final k = KeyFinder.of(
          loop([
            [48, 52, 55],
            [53, 57, 60],
            [55, 59, 62],
            [48, 52, 55],
          ]),
          rate)!;
      expect(k.camelot, '8B');
    });

    test('the same loop a fifth higher is one step clockwise (E minor, 9A)', () {
      final k = KeyFinder.of(
          loop([
            [64, 67, 71], // E G B
            [57, 60, 64], // A C E
            [59, 63, 66], // B D# F#
            [64, 67, 71],
          ]),
          rate)!;
      expect(k.camelot, '9A');
    });

    test('a key found in loud and in quiet audio is the same, and its strength is not the level', () {
      final chords = [
        [57, 60, 64],
        [62, 65, 69],
        [52, 56, 59],
        [57, 60, 64],
      ];
      final loud = loop(chords);
      final quiet = Int16List.fromList([for (final v in loud) v ~/ 20]);
      final a = KeyFinder.of(loud, rate)!;
      final b = KeyFinder.of(quiet, rate)!;
      expect(b.camelot, a.camelot);
      expect(b.strength, closeTo(a.strength, 0.05));
    });

    test('noise has no key worth believing', () {
      final rng = math.Random(3);
      final noise = Int16List.fromList([for (var i = 0; i < rate * 30; i++) rng.nextInt(20000) - 10000]);
      final k = KeyFinder.of(noise, rate);
      expect(k == null || !k.isConfident, isTrue);
    });

    test('silence and very short audio have no key', () {
      expect(KeyFinder.of(Int16List(rate * 30), rate), isNull);
      expect(KeyFinder.of(Int16List(100), rate), isNull);
      expect(KeyFinder.fromChroma(List<double>.filled(12, 0.1)), isNull, reason: 'flat chroma');
      expect(KeyFinder.fromChroma(const <double>[1, 2, 3]), isNull);
    });

    test('chroma sums to one and puts the notes of the chord on their pitch classes', () {
      final c = KeyFinder.chroma(loop([[57, 60, 64]]), rate);
      expect(c.reduce((a, b) => a + b), closeTo(1, 1e-9));
      // A, C and E carry more than half of it between them.
      expect(c[9] + c[0] + c[4], greaterThan(0.5));
    });
  });
}
