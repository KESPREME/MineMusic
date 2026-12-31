import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../test_driver/perf_driver.dart';
import '../test_driver/perf_math.dart';
import '../tool/perf/perf_report.dart';

/// A timeline in the shape `binding.traceAction` reports it: `Frame` begin/end
/// pairs for the build and `GPURasterizer::Draw` pairs for the raster, in
/// microseconds, plus a 120 Hz and a 60 Hz vsync event.
Map<String, dynamic> _timeline({
  required List<int> buildMicros,
  required List<int> rasterMicros,
}) {
  final events = <Map<String, dynamic>>[];
  void pair(String name, String cat, List<int> durations) {
    var t = 1000;
    for (final d in durations) {
      events
        ..add(<String, dynamic>{'name': name, 'cat': cat, 'ph': 'B', 'pid': 1, 'tid': 1, 'ts': t})
        ..add(<String, dynamic>{'name': name, 'cat': cat, 'ph': 'E', 'pid': 1, 'tid': 1, 'ts': t + d});
      t += 50000;
    }
  }

  pair('Frame', 'Dart', buildMicros);
  pair('GPURasterizer::Draw', 'Embedder', rasterMicros);
  // Refresh rate = 1e6 / (target - start): 8333 us is 120 Hz.
  for (final (start, target) in <(int, int)>[(100, 8433), (20000, 28333), (40000, 56666)]) {
    events.add(<String, dynamic>{
      'name': 'VsyncProcessCallback',
      'cat': 'Embedder',
      'ph': 'X',
      'pid': 1,
      'tid': 1,
      'ts': start,
      'dur': 100,
      'args': <String, dynamic>{
        'StartTime': '$start',
        'TargetTime': '$target',
      },
    });
  }
  return <String, dynamic>{'traceEvents': events};
}

void main() {
  late Directory out;

  setUp(() async {
    out = await Directory.systemTemp.createTemp('perf_driver_test');
  });
  tearDown(() => out.delete(recursive: true));

  test('writes a summary, the over-budget counts and a skip marker per reported key', () async {
    await writePerfResults(
      <String, dynamic>{
        'tabs_paused': _timeline(
          buildMicros: <int>[5000, 9000, 20000, 3000],
          rasterMicros: <int>[4000, 8330, 17000, 1000],
        ),
        'skip5_playing': <String, dynamic>{'skipped': 'no fixture'},
        kPerfMetaKey: <String, dynamic>{'display_refresh_rate_hz': 120.0},
      },
      outputDir: out.path,
    );

    File file(String name) => File('${out.path}/$name');
    expect(file('tabs_paused.timeline.json').existsSync(), isTrue);
    expect(file('tabs_paused.timeline_summary.json').existsSync(), isTrue);

    final over8 = jsonDecode(await file('tabs_paused.over8.json').readAsString())
        as Map<String, dynamic>;
    final stats = FrameStats.fromJson(over8);
    expect(stats.frames, 4);
    expect(stats.over8Either, 2);
    expect(stats.over16Either, 1);
    expect(stats.buildP90, 20.0);
    expect(over8.containsKey('120hz_frame_percentage'), isTrue);

    final report = await PerfReport.fromDirectory(out);
    expect(report.scenarios.map((s) => s.name), <String>['skip5_playing', 'tabs_paused']);
    expect(report.scenarios.first.skipped, 'no fixture');
    expect(report.scenarios.last.stats!.over16Either, 1);
    expect(report.meta['display_refresh_rate_hz'], 120.0);
  });

  test('a trace with no frames becomes an error marker, not a crash', () async {
    await writePerfResults(
      <String, dynamic>{
        'empty_paused': <String, dynamic>{'traceEvents': <Object>[]},
      },
      outputDir: out.path,
    );
    final report = await PerfReport.fromDirectory(out);
    expect(report.scenarios.single.name, 'empty_paused');
    expect(report.scenarios.single.error, isTrue);
    expect(report.scenarios.single.skipped, contains('no frames'));
  });

  test('a run that reported nothing writes nothing', () async {
    await writePerfResults(null, outputDir: out.path);
    expect(out.listSync(), isEmpty);
  });
}
