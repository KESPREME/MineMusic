/// Turns the files `test_driver/perf_driver.dart` wrote into a report, and a
/// report plus an earlier report into a before/after table.
///
/// Pure except for [PerfReport.fromDirectory]. The command line wrapper is
/// `tool/perf/report.dart`; `run_perf.ps1` calls it.
library;

import 'dart:convert';
import 'dart:io';

import '../../test_driver/perf_math.dart';

/// What happened to one scenario: measured, skipped, or failed.
class ScenarioResult {
  const ScenarioResult.measured(this.name, FrameStats this.stats, this.hz120)
      : skipped = null,
        error = false;

  const ScenarioResult.skipped(this.name, String this.skipped, {this.error = false})
      : stats = null,
        hz120 = null;

  factory ScenarioResult.fromJson(Map<String, dynamic> json) {
    final name = json['name'] as String;
    final skipped = json['skipped'] as String?;
    if (skipped != null) {
      return ScenarioResult.skipped(name, skipped, error: json['error'] == true);
    }
    return ScenarioResult.measured(
      name,
      FrameStats.fromJson(json['stats'] as Map<String, dynamic>),
      (json['120hz_frame_percentage'] as num?)?.toDouble(),
    );
  }

  /// `<scenario>_<paused|playing>`.
  final String name;

  /// Null when the scenario was skipped or failed.
  final FrameStats? stats;

  /// `120hz_frame_percentage` from the timeline summary: the share of vsyncs
  /// the engine processed at a 120 Hz cadence. Null when it was not recorded.
  final double? hz120;

  /// Why nothing was measured; null when [stats] is set.
  final String? skipped;

  /// True when the scenario threw, as opposed to finding nothing to drive.
  final bool error;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        if (skipped != null) 'skipped': skipped,
        if (error) 'error': true,
        if (stats != null) 'stats': stats!.toJson(),
        if (hz120 != null) '120hz_frame_percentage': hz120,
      };
}

/// One run of the harness.
class PerfReport {
  const PerfReport({
    required this.generated,
    required this.scenarios,
    this.label = '',
    this.meta = const <String, dynamic>{},
  });

  factory PerfReport.fromJson(Map<String, dynamic> json) => PerfReport(
        generated: json['generated'] as String? ?? '',
        label: json['label'] as String? ?? '',
        meta: (json['meta'] as Map<String, dynamic>?) ?? const <String, dynamic>{},
        scenarios: <ScenarioResult>[
          for (final s in json['scenarios'] as List<dynamic>)
            ScenarioResult.fromJson(s as Map<String, dynamic>),
        ],
      );

  /// Reads `*.over8.json`, `*.skipped.json` and `meta.json` from [dir].
  static Future<PerfReport> fromDirectory(
    Directory dir, {
    DateTime? now,
    String label = '',
  }) async {
    Future<Map<String, dynamic>> read(File f) async =>
        jsonDecode(await f.readAsString()) as Map<String, dynamic>;

    final rows = <ScenarioResult>[];
    var meta = const <String, dynamic>{};
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final file = entity.uri.pathSegments.last;
      if (file == 'meta.json') {
        meta = await read(entity);
      } else if (file.endsWith('.over8.json')) {
        final json = await read(entity);
        rows.add(ScenarioResult.measured(
          file.substring(0, file.length - '.over8.json'.length),
          FrameStats.fromJson(json),
          (json['120hz_frame_percentage'] as num?)?.toDouble(),
        ));
      } else if (file.endsWith('.skipped.json')) {
        final json = await read(entity);
        rows.add(ScenarioResult.skipped(
          file.substring(0, file.length - '.skipped.json'.length),
          json['skipped'] as String? ?? 'unknown',
          error: json['error'] == true,
        ));
      }
    }
    rows.sort((a, b) => a.name.compareTo(b.name));
    return PerfReport(
      generated: (now ?? DateTime.now()).toIso8601String(),
      label: label,
      meta: meta,
      scenarios: rows,
    );
  }

  final String generated;
  final String label;

  /// Free-form run facts the test wrote (device frame policy, fixture, notes).
  final Map<String, dynamic> meta;
  final List<ScenarioResult> scenarios;

  ScenarioResult? find(String name) {
    for (final s in scenarios) {
      if (s.name == name) return s;
    }
    return null;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'generated': generated,
        'label': label,
        'meta': meta,
        'scenarios': <Map<String, dynamic>>[for (final s in scenarios) s.toJson()],
      };
}

String _ms(double v) => v.toStringAsFixed(2);
String _pct(double? v) => v == null ? '-' : v.toStringAsFixed(1);

String _count(int any, int build, int raster) => '$any ($build/$raster)';

/// `before -> after (delta)`, with an explicit sign on the delta.
String _change(num before, num after, int decimals) {
  final d = (after - before).toStringAsFixed(decimals);
  final signed = double.parse(d) == 0
      ? (0.0).toStringAsFixed(decimals)
      : (d.startsWith('-') ? d : '+$d');
  return '${before.toStringAsFixed(decimals)} -> ${after.toStringAsFixed(decimals)} ($signed)';
}

/// Markdown for [report], plus a before/after table when [baseline] is given.
String renderMarkdown(PerfReport report, {PerfReport? baseline}) {
  final out = StringBuffer()
    ..writeln('# Perf report')
    ..writeln()
    ..writeln('- generated: ${report.generated}');
  if (report.label.isNotEmpty) out.writeln('- label: ${report.label}');
  for (final e in report.meta.entries) {
    if (e.value != null) out.writeln('- ${e.key}: ${e.value}');
  }
  out
    ..writeln()
    ..writeln('Times are milliseconds. `>8.33` and `>16.67` count frames over that '
        'budget: any (build/raster). 120 Hz % is `120hz_frame_percentage`.')
    ..writeln()
    ..writeln('| scenario | frames | build p50 | build p90 | raster p50 | raster p90 | '
        '120 Hz % | >8.33 ms | >16.67 ms |')
    ..writeln('|---|---:|---:|---:|---:|---:|---:|---:|---:|');
  for (final s in report.scenarios) {
    final st = s.stats;
    if (st == null) {
      out.writeln('| ${s.name} | ${s.error ? 'ERROR' : 'skipped'}: ${s.skipped} |'
          ' - | - | - | - | - | - | - |');
      continue;
    }
    out.writeln('| ${s.name} | ${st.frames} | ${_ms(st.buildP50)} | ${_ms(st.buildP90)} | '
        '${_ms(st.rasterP50)} | ${_ms(st.rasterP90)} | ${_pct(s.hz120)} | '
        '${_count(st.over8Either, st.over8Build, st.over8Raster)} | '
        '${_count(st.over16Either, st.over16Build, st.over16Raster)} |');
  }

  if (baseline != null) {
    out
      ..writeln()
      ..writeln('## vs baseline'
          '${baseline.label.isEmpty ? '' : ' (${baseline.label})'}'
          ' ${baseline.generated}')
      ..writeln()
      ..writeln('| scenario | build p90 | raster p90 | 120 Hz % | >8.33 ms any | >16.67 ms any |')
      ..writeln('|---|---:|---:|---:|---:|---:|');
    final names = <String>{
      for (final s in report.scenarios) s.name,
      for (final s in baseline.scenarios) s.name,
    }.toList()
      ..sort();
    for (final name in names) {
      final now = report.find(name);
      final then = baseline.find(name);
      if (then == null) {
        out.writeln('| $name | new | - | - | - | - |');
      } else if (now == null) {
        out.writeln('| $name | only in baseline | - | - | - | - |');
      } else if (now.stats == null || then.stats == null) {
        out.writeln('| $name | not measured in both runs | - | - | - | - |');
      } else {
        final a = then.stats!;
        final b = now.stats!;
        out.writeln('| $name | ${_change(a.buildP90, b.buildP90, 2)} | '
            '${_change(a.rasterP90, b.rasterP90, 2)} | '
            '${then.hz120 == null || now.hz120 == null ? '-' : _change(then.hz120!, now.hz120!, 1)} | '
            '${_change(a.over8Either, b.over8Either, 0)} | '
            '${_change(a.over16Either, b.over16Either, 0)} |');
      }
    }
  }
  return out.toString();
}
