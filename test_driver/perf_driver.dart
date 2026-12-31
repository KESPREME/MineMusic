// Host side of the performance harness. Run through `tool/perf/run_perf.ps1`,
// or directly:
//
//   flutter drive --profile --no-dds \
//     --driver=test_driver/perf_driver.dart \
//     --target=integration_test/perf_scenarios_test.dart \
//     --dart-define=PERF_TRACE=true
//
// `integration_test/perf_scenarios_test.dart` records one timeline per scenario
// with `binding.traceAction(..., reportKey: <name>)`. This driver receives them
// all when the run ends and writes, into build/perf/:
//
//   <name>.timeline.json          the raw trace (open in Perfetto / chrome://tracing)
//   <name>.timeline_summary.json  flutter_driver's own summary. Its "missed
//                                 budget" counts are hard-coded to 16 ms; read
//                                 frame_build_times, frame_rasterizer_times and
//                                 120hz_frame_percentage instead.
//   <name>.over8.json             p50/p90 and the counts over 8.33 and 16.67 ms
//                                 (see perf_math.dart), plus 120hz_frame_percentage
//   <name>.skipped.json           why a scenario measured nothing
//   meta.json                     run facts the test recorded
//
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

import 'perf_math.dart';

/// Where results go, relative to the directory `flutter drive` runs in.
const String kPerfOutputDir = 'build/perf';

const JsonEncoder _pretty = JsonEncoder.withIndent('  ');

Future<void> main() {
  return integrationDriver(
    timeout: const Duration(minutes: 40),
    // A failed test still has timelines worth keeping.
    writeResponseOnFailure: true,
    responseDataCallback: writePerfResults,
  );
}

/// Writes what the test reported (see the file list at the top) into [outputDir].
Future<void> writePerfResults(
  Map<String, dynamic>? data, {
  String outputDir = kPerfOutputDir,
}) async {
  if (data == null) {
    print('perf_driver: the test reported no data.');
    return;
  }
  await Directory(outputDir).create(recursive: true);
  var measured = 0;
  var skipped = 0;
  final rates = <double>[];
  for (final entry in data.entries) {
    final name = entry.key;
    final value = entry.value;
    if (value is! Map<String, dynamic>) continue;
    if (name == kPerfMetaKey) {
      await _writeJson(outputDir, 'meta', value);
    } else if (value['skipped'] != null) {
      await _writeJson(outputDir, '$name.skipped', value);
      skipped++;
    } else if (await _writeScenario(outputDir, name, value)) {
      measured++;
      final hz = vsyncHz((value['traceEvents'] as List<dynamic>?) ?? const <dynamic>[]);
      if (hz != null) rates.add(hz);
    } else {
      skipped++;
    }
  }
  final meta = data[kPerfMetaKey];
  if (meta is Map<String, dynamic> && rates.isNotEmpty) {
    await _writeJson(outputDir, 'meta', <String, dynamic>{
      ...meta,
      'vsync_hz_in_traces': percentile(rates, 0.5).toStringAsFixed(1),
    });
  }
  print('perf_driver: $measured scenarios measured, $skipped skipped, in $outputDir/');
}

/// Summarises one timeline. Returns false (after writing a `.skipped.json`)
/// when it holds no frames or cannot be summarised.
Future<bool> _writeScenario(
  String outputDir,
  String name,
  Map<String, dynamic> timelineJson,
) async {
  try {
    final summary = driver.TimelineSummary.summarize(driver.Timeline.fromJson(timelineJson));
    await summary.writeTimelineToFile(
      name,
      destinationDirectory: outputDir,
      pretty: false,
      includeSummary: true,
    );
    final json = summary.summaryJson;
    final stats = FrameStats.fromMicros(
      buildMicros: (json['frame_build_times'] as List<dynamic>).cast<num>(),
      rasterMicros: (json['frame_rasterizer_times'] as List<dynamic>).cast<num>(),
    );
    await _writeJson(outputDir, '$name.over8', <String, dynamic>{
      ...stats.toJson(),
      '120hz_frame_percentage': json['120hz_frame_percentage'],
    });
    return true;
  } on StateError catch (e) {
    // TimelineSummary throws this for a trace with no frames in it.
    await _writeJson(outputDir, '$name.skipped', <String, dynamic>{
      'skipped': 'no frames in the trace (${e.message.split('\n').first})',
      'error': true,
    });
    return false;
  } catch (e) {
    await _writeJson(outputDir, '$name.skipped', <String, dynamic>{
      'skipped': 'could not summarise the trace: $e',
      'error': true,
    });
    return false;
  }
}

Future<void> _writeJson(String outputDir, String name, Map<String, dynamic> json) =>
    File('$outputDir/$name.json').writeAsString(_pretty.convert(json));