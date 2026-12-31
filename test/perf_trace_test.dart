import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/core/perf_trace.dart';

/// The on-device frame probe: the plan for the player's heat and battery is
/// judged by frames per second and raster time, so the summary that reports them
/// is worth being right about.
void main() {
  group('PerfTrace.percentile', () {
    test('nearest rank', () {
      final v = [10.0, 1.0, 5.0, 3.0, 8.0, 2.0, 9.0, 4.0, 7.0, 6.0];
      expect(PerfTrace.percentile(v, 0.5), 5.0);
      expect(PerfTrace.percentile(v, 0.9), 9.0);
      expect(PerfTrace.percentile(v, 1.0), 10.0);
      expect(PerfTrace.percentile(v, 0.0), 1.0);
    });

    test('an empty window is zero, not an error', () {
      expect(PerfTrace.percentile(const [], 0.9), 0);
    });

    test('does not reorder the caller\'s list', () {
      final v = [3.0, 1.0, 2.0];
      PerfTrace.percentile(v, 0.5);
      expect(v, [3.0, 1.0, 2.0]);
    });
  });

  group('PerfTrace.describeWindow', () {
    test('reports frames per second over the span', () {
      final line = PerfTrace.describeWindow(
        build: List.filled(300, 2.0),
        raster: List.filled(300, 4.0),
        total: List.filled(300, 6.0),
        span: const Duration(seconds: 5),
      );
      expect(line, contains('frames=300'));
      expect(line, contains('fps=60.0'));
      expect(line, contains('raster_p50=4.00'));
      expect(line, contains('total_p90=6.00'));
    });

    test('a quiet scene reads as a low frame rate', () {
      final line = PerfTrace.describeWindow(
        build: List.filled(20, 1.0),
        raster: List.filled(20, 1.0),
        total: List.filled(20, 2.0),
        span: const Duration(seconds: 5),
      );
      expect(line, contains('fps=4.0'));
    });

    test('a zero span does not divide by zero', () {
      final line = PerfTrace.describeWindow(
        build: const [],
        raster: const [],
        total: const [],
        span: Duration.zero,
      );
      expect(line, contains('fps=0.0'));
    });

    test('a 17 ms frame is over16 and a 9 ms frame is not', () {
      String over16Of(List<double> total) => PerfTrace.describeWindow(
            build: List.filled(total.length, 1.0),
            raster: List.filled(total.length, 1.0),
            total: total,
            span: const Duration(seconds: 5),
          );
      expect(over16Of(const [17.0]), contains('over16=1 '));
      expect(over16Of(const [9.0]), contains('over16=0 '));
      expect(over16Of(const [9.0, 17.0, 40.0, 8.0]), contains('over16=2 '));
    });

    test('a frame exactly on the 60 Hz budget is not over it', () {
      final line = PerfTrace.describeWindow(
        build: const [1.0],
        raster: const [1.0],
        total: const [PerfTrace.budget60],
        span: const Duration(seconds: 5),
      );
      expect(line, contains('over16=0 '));
    });
  });

  group('PerfTrace.describeMark', () {
    test('counts jank at 8.33 ms and over16 at 16.67 ms separately', () {
      final line = PerfTrace.describeMark(
        label: 'sheet-open',
        // 5 ms is on time, 9 ms missed a 120 Hz vsync, 17 ms and 30 ms missed 60 Hz.
        build: const [1.0, 2.0, 3.0, 4.0],
        raster: const [4.0, 7.0, 14.0, 26.0],
        total: const [5.0, 9.0, 17.0, 30.0],
      );
      expect(line, startsWith('PERF_END sheet-open '));
      expect(line, contains('frames=4'));
      expect(line, contains('jank=3'));
      expect(line, contains('over16=2'));
      expect(line, contains('worstTotal=30.00ms'));
      expect(line, contains('budget=8.33ms'));
    });

    test('carries per-mark build and raster p50 and p90', () {
      final line = PerfTrace.describeMark(
        label: 'tab-switch',
        build: [for (var i = 1; i <= 10; i++) i.toDouble()],
        raster: [for (var i = 1; i <= 10; i++) i * 2.0],
        total: [for (var i = 1; i <= 10; i++) i * 3.0],
      );
      expect(line, contains('build_p50=5.00'));
      expect(line, contains('build_p90=9.00'));
      expect(line, contains('raster_p50=10.00'));
      expect(line, contains('raster_p90=18.00'));
    });

    test('a mark with no frames reports zeros, not an error', () {
      final line = PerfTrace.describeMark(
        label: 'idle',
        build: const [],
        raster: const [],
        total: const [],
      );
      expect(line, contains('frames=0'));
      expect(line, contains('jank=0'));
      expect(line, contains('over16=0'));
      expect(line, contains('worstTotal=0.00ms'));
    });
  });

  group('PerfTrace defines', () {
    test('tracing and the per-frame log are both off without a define', () {
      expect(PerfTrace.enabled, isFalse);
      expect(PerfTrace.perFrameLog, isFalse);
    });
  });
}
