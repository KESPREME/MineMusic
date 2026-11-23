import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../test_driver/perf_math.dart';
import '../tool/perf/perf_report.dart';

FrameStats _stats({
  List<int> build = const <int>[5000, 9000, 20000, 3000],
  List<int> raster = const <int>[4000, 8330, 17000, 1000],
}) =>
    FrameStats.fromMicros(buildMicros: build, rasterMicros: raster);

PerfReport _report(List<ScenarioResult> rows, {String label = ''}) => PerfReport(
      generated: '2026-01-02T03:04:05.000',
      label: label,
      meta: const <String, dynamic>{'device': 'Pixel 9'},
      scenarios: rows,
    );

void main() {
  group('renderMarkdown', () {
    test('prints one row per scenario with the percentiles and over-budget counts', () {
      final md = renderMarkdown(_report(<ScenarioResult>[
        ScenarioResult.measured('tabs_paused', _stats(), 97.5),
      ]));
      expect(md, contains('| scenario | frames |'));
      // frames 4, build p50 5.00 p90 20.00, raster p50 4.00 p90 17.00, 97.5 %,
      // over 8.33: any 2 (build 2 / raster 1), over 16.67: any 1 (1 / 1).
      expect(
        md,
        contains('| tabs_paused | 4 | 5.00 | 20.00 | 4.00 | 17.00 | 97.5 | 2 (2/1) | 1 (1/1) |'),
      );
      expect(md, contains('Pixel 9'));
    });

    test('shows why a scenario was skipped and flags an error', () {
      final md = renderMarkdown(_report(<ScenarioResult>[
        const ScenarioResult.skipped('queue_toggle_playing', 'no fixture'),
        const ScenarioResult.skipped('tabs_paused', 'StateError: boom', error: true),
      ]));
      expect(md, contains('| queue_toggle_playing | skipped: no fixture |'));
      expect(md, contains('| tabs_paused | ERROR: StateError: boom |'));
    });

    test('adds a before to after table when a baseline is given', () {
      final before = _report(<ScenarioResult>[
        ScenarioResult.measured(
          'tabs_paused',
          _stats(build: <int>[7100], raster: <int>[6000]),
          80,
        ),
        ScenarioResult.measured('gone', _stats(), 50),
      ], label: 'master');
      final after = _report(<ScenarioResult>[
        ScenarioResult.measured(
          'tabs_paused',
          _stats(build: <int>[4200], raster: <int>[6500]),
          95,
        ),
        ScenarioResult.measured('new_one', _stats(), 99),
      ]);
      final md = renderMarkdown(after, baseline: before);
      expect(md, contains('vs baseline'));
      expect(md, contains('master'));
      // build p90 7.10 -> 4.20, raster p90 6.00 -> 6.50, 120 Hz 80.0 -> 95.0.
      expect(md, contains('| tabs_paused | 7.10 -> 4.20 (-2.90) | 6.00 -> 6.50 (+0.50) | 80.0 -> 95.0 (+15.0) |'));
      expect(md, contains('| new_one | new |'));
      expect(md, contains('| gone | only in baseline |'));
    });
    test('every row of a table has as many cells as its header', () {
      final md = renderMarkdown(
        _report(<ScenarioResult>[
          ScenarioResult.measured('a', _stats(), 90),
          const ScenarioResult.skipped('b', 'nothing to tap'),
          const ScenarioResult.skipped('c', 'oops', error: true),
          ScenarioResult.measured('only_now', _stats(), 90),
        ]),
        baseline: _report(<ScenarioResult>[
          ScenarioResult.measured('a', _stats(), 80),
          const ScenarioResult.skipped('b', 'nothing to tap'),
          ScenarioResult.measured('gone', _stats(), 80),
        ]),
      );
      var header = 0;
      for (final line in md.split('\n')) {
        if (!line.startsWith('|')) {
          header = 0;
          continue;
        }
        final cells = '|'.allMatches(line).length;
        if (header == 0) header = cells;
        expect(cells, header, reason: line);
      }
    });
  });

  group('PerfReport', () {
    test('round-trips through JSON, including skipped rows', () {
      final report = _report(<ScenarioResult>[
        ScenarioResult.measured('a', _stats(), 91.2),
        const ScenarioResult.skipped('b', 'nothing to tap'),
        const ScenarioResult.skipped('c', 'oops', error: true),
      ], label: 'branch');
      final back = PerfReport.fromJson(
        jsonDecode(jsonEncode(report.toJson())) as Map<String, dynamic>,
      );
      expect(back.label, 'branch');
      expect(back.meta['device'], 'Pixel 9');
      expect(back.scenarios.map((s) => s.name), <String>['a', 'b', 'c']);
      expect(back.scenarios[0].hz120, 91.2);
      expect(back.scenarios[0].stats!.over16Either, 1);
      expect(back.scenarios[1].skipped, 'nothing to tap');
      expect(back.scenarios[2].error, isTrue);
    });

    test('is read from the files the driver wrote', () async {
      final dir = await Directory.systemTemp.createTemp('perf_report_test');
      addTearDown(() => dir.delete(recursive: true));
      Future<void> write(String name, Object json) =>
          File('${dir.path}/$name').writeAsString(jsonEncode(json));

      await write('zeta_paused.over8.json', <String, dynamic>{
        ..._stats().toJson(),
        '120hz_frame_percentage': 88.0,
      });
      await write('alpha_paused.over8.json', <String, dynamic>{
        ..._stats().toJson(),
        '120hz_frame_percentage': 99.0,
      });
      await write('mid_playing.skipped.json', <String, dynamic>{'skipped': 'no fixture'});
      await write('bad_playing.skipped.json', <String, dynamic>{'skipped': 'boom', 'error': true});
      await write('meta.json', <String, dynamic>{'device': 'Pixel 9', 'fixture': null});
      // Not a result: the raw timeline and the summary are ignored.
      await write('alpha_paused.timeline.json', <String, dynamic>{'traceEvents': <Object>[]});

      final report = await PerfReport.fromDirectory(
        dir,
        now: DateTime.utc(2026, 1, 2, 3, 4, 5),
        label: 'x',
      );
      expect(
        report.scenarios.map((s) => s.name),
        <String>['alpha_paused', 'bad_playing', 'mid_playing', 'zeta_paused'],
      );
      expect(report.scenarios.first.hz120, 99.0);
      expect(report.scenarios[1].error, isTrue);
      expect(report.scenarios[2].skipped, 'no fixture');
      expect(report.meta['device'], 'Pixel 9');
      expect(report.label, 'x');
    });
  });
}
