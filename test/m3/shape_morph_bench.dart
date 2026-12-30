import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/shapes/m3_shapes.dart';

// Run by hand with flutter test test/m3/shape_morph_bench.dart -r expanded.
void main() {
  test('warm loader morphs, median microseconds per operation', () {
    final loader = [
      M3Shapes.softBurst,
      M3Shapes.cookie9Sided,
      M3Shapes.pentagon,
      M3Shapes.pill,
      M3Shapes.sunny,
      M3Shapes.cookie4Sided,
      M3Shapes.oval,
    ];
    const rect = Rect.fromLTWH(0, 0, 38, 38);
    final path = Path();
    for (var i = 0; i < loader.length; i++) {
      final a = loader[i], b = loader[(i + 1) % loader.length];
      var morph = M3Morph(a, b);
      final build = measure(200, (_) => morph = M3Morph(a, b));
      final write = measure(
          2000,
          (j) => morph.writePath(
                (j % 100) / 100,
                path,
                rect,
                rotation: j * .01,
              ));
      stdout.writeln(
          '${a.name} -> ${b.name}   build ${build.toStringAsFixed(2)} us   writePath ${write.toStringAsFixed(2)} us');
      expect(path.getBounds().isFinite, isTrue);
      expect(build, lessThan(1000));
      expect(write, lessThan(60));
    }
  });
}

double measure(int count, void Function(int) operation) {
  final samples = <double>[];
  final watch = Stopwatch();
  for (var batch = -2; batch < 7; batch++) {
    watch.reset();
    watch.start();
    for (var i = 0; i < count; i++) {
      operation(i);
    }
    watch.stop();
    if (batch >= 0) samples.add(watch.elapsedMicroseconds / count);
  }
  samples.sort();
  return samples[samples.length ~/ 2];
}
