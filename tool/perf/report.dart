// Builds the perf report from the files `test_driver/perf_driver.dart` wrote.
//
//   dart run tool/perf/report.dart [--in build/perf] [--label text]
//       [--baseline build/perf/report-<earlier>.json] [--out build/perf/report-<stamp>]
//
// Writes `<out>.json` (the data, what --baseline reads) and `<out>.md` (the
// tables), and prints the tables. Exit code 2 when there is nothing to report.
// `run_perf.ps1` calls this after `flutter drive`.

import 'dart:convert';
import 'dart:io';

import 'perf_report.dart';

Future<void> main(List<String> args) async {
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--') || i + 1 >= args.length) {
      stderr.writeln('Unexpected argument: $a');
      exit(64);
    }
    opts[a.substring(2)] = args[++i];
  }

  final dir = Directory(opts['in'] ?? 'build/perf');
  if (!dir.existsSync()) {
    stderr.writeln('No results folder at ${dir.path}. Run tool/perf/run_perf.ps1 first.');
    exit(2);
  }

  final report = await PerfReport.fromDirectory(dir, label: opts['label'] ?? '');
  if (report.scenarios.isEmpty) {
    stderr.writeln('No *.over8.json or *.skipped.json in ${dir.path}: the run produced no results.');
    exit(2);
  }

  PerfReport? baseline;
  final baselinePath = opts['baseline'];
  if (baselinePath != null && baselinePath.isNotEmpty) {
    final file = File(baselinePath);
    if (!file.existsSync()) {
      stderr.writeln('Baseline not found: $baselinePath');
      exit(2);
    }
    baseline = PerfReport.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
  }

  final stamp = _stamp(DateTime.now());
  final out = opts['out'] ?? '${dir.path}/report-$stamp';
  final markdown = renderMarkdown(report, baseline: baseline);
  await File('$out.json').writeAsString(const JsonEncoder.withIndent('  ').convert(report.toJson()));
  await File('$out.md').writeAsString(markdown);
  stdout
    ..writeln(markdown)
    ..writeln('Wrote $out.md and $out.json');
}

String _stamp(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
}
