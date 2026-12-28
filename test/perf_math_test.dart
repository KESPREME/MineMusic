import 'package:flutter_test/flutter_test.dart';

import '../test_driver/perf_math.dart';

void main() {
  group('percentile', () {
    test('is nearest-rank, like PerfTrace.percentile', () {
      final v = <double>[for (var i = 10; i >= 1; i--) i.toDouble()];
      expect(percentile(v, 0.5), 5);
      expect(percentile(v, 0.9), 9);
      expect(percentile(v, 1.0), 10);
      expect(percentile(v, 0.0), 1, reason: 'rank is clamped to the first value');
    });

    test('is 0 for an empty list and does not reorder its input', () {
      expect(percentile(const <double>[], 0.9), 0);
      final v = <double>[3, 1, 2];
      percentile(v, 0.5);
      expect(v, <double>[3, 1, 2]);
    });
  });

  group('countOver', () {
    test('counts strictly over the threshold', () {
      expect(countOver(<double>[8.33, 8.34, 20, 1], kBudget120), 2);
      expect(countOver(<double>[16.67, 16.68], kBudget60), 1);
      expect(countOver(const <double>[], kBudget60), 0);
    });
  });

  group('FrameStats.fromMicros', () {
    test('counts build and raster separately and a frame once when either is over', () {
      // Frame:   0      1      2       3
      // build:   5.0    9.0    20.0    3.0   ms
      // raster:  4.0    8.33   17.0    1.0   ms
      final stats = FrameStats.fromMicros(
        buildMicros: <int>[5000, 9000, 20000, 3000],
        rasterMicros: <int>[4000, 8330, 17000, 1000],
      );
      expect(stats.frames, 4);
      expect(stats.rasterFrames, 4);
      expect(stats.over8Build, 2); // 9.0 and 20.0
      expect(stats.over8Raster, 1); // 17.0; 8.33 is not strictly over 8.33
      expect(stats.over8Either, 2); // frames 1 and 2
      expect(stats.over16Build, 1);
      expect(stats.over16Raster, 1);
      expect(stats.over16Either, 1); // frame 2 only: counted once, not twice
      expect(stats.buildP50, 5.0);
      expect(stats.buildP90, 20.0);
      expect(stats.rasterP50, 4.0);
      expect(stats.buildWorst, 20.0);
      expect(stats.rasterWorst, 17.0);
    });

    test('lists of different length still count every frame over budget', () {
      final stats = FrameStats.fromMicros(
        buildMicros: <int>[1000, 2000, 30000],
        rasterMicros: <int>[1000, 2000],
      );
      expect(stats.frames, 3);
      expect(stats.rasterFrames, 2);
      expect(stats.over16Either, 1, reason: 'the unpaired third build counts');
    });

    test('an empty timeline gives zeros, not an exception', () {
      final stats = FrameStats.fromMicros(buildMicros: <int>[], rasterMicros: <int>[]);
      expect(stats.frames, 0);
      expect(stats.buildP90, 0);
      expect(stats.over8Either, 0);
    });

    test('round-trips through JSON', () {
      final stats = FrameStats.fromMicros(
        buildMicros: <int>[5000, 9000, 20000],
        rasterMicros: <int>[4000, 8330, 17000],
      );
      final back = FrameStats.fromJson(stats.toJson());
      expect(back.toJson(), stats.toJson());
      expect(back.over16Either, stats.over16Either);
      expect(back.buildP90, stats.buildP90);
    });
  });

  test('the display rate is read from the vsync deadlines in the trace', () {
    Map<String, dynamic> vsync(int start, int period) => <String, dynamic>{
          'name': 'VsyncProcessCallback',
          'args': <String, dynamic>{'StartTime': '$start', 'TargetTime': '${start + period}'},
        };
    expect(vsyncHz(const <dynamic>[]), isNull);
    expect(
      vsyncHz(<dynamic>[
        vsync(0, 8333333),
        vsync(16666666, 8333333),
        vsync(40000000, 11111111),
        <String, dynamic>{'name': 'Frame'},
      ]),
      closeTo(120, 0.1),
    );
  });

}
