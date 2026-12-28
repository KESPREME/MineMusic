/// Pure frame-time arithmetic for the performance harness.
///
/// Shared by `perf_driver.dart` (host side, writes `<name>.over8.json`),
/// `tool/perf/perf_report.dart` (reads it back) and `test/perf_math_test.dart`.
/// No Flutter imports, so `dart run` can load it.
///
/// `TimelineSummary` counts "missed budget" against a hard-coded 16 ms and
/// reports no p50. At 120 Hz the budget is 8.33 ms, so the numbers here are
/// recomputed from the per-frame lists it does keep (`frame_build_times` and
/// `frame_rasterizer_times`, in microseconds).
library;

/// One frame at 120 Hz.
const double kBudget120 = 8.33;

/// One frame at 60 Hz: a drop a user sees even on a 60 Hz panel.
const double kBudget60 = 16.67;

/// The `reportData` key `integration_test/perf_scenarios_test.dart` uses for
/// run facts (frame policy, display rate, fixture) instead of a timeline.
/// `perf_driver.dart` writes it to `meta.json`.
const String kPerfMetaKey = 'perf_meta';

/// The `q`-quantile (0..1) of [values], nearest-rank. 0 for an empty list.
/// Same rule as `PerfTrace.percentile`, so on-device logs and these tables agree.
double percentile(List<double> values, double q) {
  if (values.isEmpty) return 0;
  final sorted = List<double>.of(values)..sort();
  final rank = (q * sorted.length).ceil().clamp(1, sorted.length);
  return sorted[rank - 1];
}

/// How many of [values] are strictly over [threshold].
int countOver(List<double> values, double threshold) {
  var n = 0;
  for (final v in values) {
    if (v > threshold) n++;
  }
  return n;
}

/// Frames where the build or the raster time (or both) is over [threshold].
///
/// Build and raster lists are paired by index, which is exact except for a frame
/// at either edge of the traced window. A list that is longer than the other
/// contributes its extra frames on their own.
int countEitherOver(List<double> build, List<double> raster, double threshold) {
  final n = build.length > raster.length ? build.length : raster.length;
  var count = 0;
  for (var i = 0; i < n; i++) {
    final b = i < build.length ? build[i] : 0.0;
    final r = i < raster.length ? raster[i] : 0.0;
    if (b > threshold || r > threshold) count++;
  }
  return count;
}

List<double> _toMillis(List<num> micros) => <double>[for (final m in micros) m / 1000.0];

/// The display rate the engine was driven at, from a timeline's
/// `VsyncProcessCallback` events (each carries the vsync and its deadline, in
/// nanoseconds). The median; null when there are none.
///
/// `FlutterView.display.refreshRate` cannot be trusted for this: on a phone that
/// switches rate when the app is in front it keeps the earlier one.
double? vsyncHz(List<dynamic> traceEvents) {
  final periods = <double>[];
  for (final e in traceEvents) {
    if (e is! Map || e['name'] != 'VsyncProcessCallback') continue;
    final args = e['args'];
    if (args is! Map) continue;
    final start = int.tryParse('${args['StartTime']}');
    final target = int.tryParse('${args['TargetTime']}');
    if (start == null || target == null || target <= start) continue;
    periods.add((target - start) / 1e9);
  }
  if (periods.isEmpty) return null;
  return 1 / percentile(periods, 0.5);
}

/// Percentiles and over-budget counts for one traced scenario.
class FrameStats {
  const FrameStats({
    required this.frames,
    required this.rasterFrames,
    required this.buildP50,
    required this.buildP90,
    required this.buildWorst,
    required this.rasterP50,
    required this.rasterP90,
    required this.rasterWorst,
    required this.over8Build,
    required this.over8Raster,
    required this.over8Either,
    required this.over16Build,
    required this.over16Raster,
    required this.over16Either,
  });

  /// From the microsecond lists of a timeline summary.
  factory FrameStats.fromMicros({
    required List<num> buildMicros,
    required List<num> rasterMicros,
  }) {
    final build = _toMillis(buildMicros);
    final raster = _toMillis(rasterMicros);
    double worst(List<double> v) => v.isEmpty ? 0 : v.reduce((a, b) => a > b ? a : b);
    return FrameStats(
      frames: build.length,
      rasterFrames: raster.length,
      buildP50: percentile(build, 0.5),
      buildP90: percentile(build, 0.9),
      buildWorst: worst(build),
      rasterP50: percentile(raster, 0.5),
      rasterP90: percentile(raster, 0.9),
      rasterWorst: worst(raster),
      over8Build: countOver(build, kBudget120),
      over8Raster: countOver(raster, kBudget120),
      over8Either: countEitherOver(build, raster, kBudget120),
      over16Build: countOver(build, kBudget60),
      over16Raster: countOver(raster, kBudget60),
      over16Either: countEitherOver(build, raster, kBudget60),
    );
  }

  factory FrameStats.fromJson(Map<String, dynamic> json) {
    final o8 = json['over_8_33'] as Map<String, dynamic>;
    final o16 = json['over_16_67'] as Map<String, dynamic>;
    return FrameStats(
      frames: json['frames'] as int,
      rasterFrames: json['raster_frames'] as int,
      buildP50: (json['build_p50_ms'] as num).toDouble(),
      buildP90: (json['build_p90_ms'] as num).toDouble(),
      buildWorst: (json['build_worst_ms'] as num).toDouble(),
      rasterP50: (json['raster_p50_ms'] as num).toDouble(),
      rasterP90: (json['raster_p90_ms'] as num).toDouble(),
      rasterWorst: (json['raster_worst_ms'] as num).toDouble(),
      over8Build: o8['build'] as int,
      over8Raster: o8['raster'] as int,
      over8Either: o8['either'] as int,
      over16Build: o16['build'] as int,
      over16Raster: o16['raster'] as int,
      over16Either: o16['either'] as int,
    );
  }

  /// Frames the framework built (`Frame` events).
  final int frames;

  /// Frames the rasterizer drew (`GPURasterizer::Draw` events).
  final int rasterFrames;

  final double buildP50;
  final double buildP90;
  final double buildWorst;
  final double rasterP50;
  final double rasterP90;
  final double rasterWorst;

  /// Over [kBudget120]: the build time, the raster time, either of the two.
  final int over8Build;
  final int over8Raster;
  final int over8Either;

  /// Over [kBudget60].
  final int over16Build;
  final int over16Raster;
  final int over16Either;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'frames': frames,
        'raster_frames': rasterFrames,
        'build_p50_ms': buildP50,
        'build_p90_ms': buildP90,
        'build_worst_ms': buildWorst,
        'raster_p50_ms': rasterP50,
        'raster_p90_ms': rasterP90,
        'raster_worst_ms': rasterWorst,
        'over_8_33': <String, int>{
          'build': over8Build,
          'raster': over8Raster,
          'either': over8Either,
        },
        'over_16_67': <String, int>{
          'build': over16Build,
          'raster': over16Raster,
          'either': over16Either,
        },
      };
}
