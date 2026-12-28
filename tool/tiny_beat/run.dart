// TinyBeat over a folder of mono 11 025 Hz .s16 files, the way the app runs it:
//   dart compile exe tool/tiny_beat/run.dart -o run.exe && run.exe <folder> <out.json>
// {stem: {bpm, conf, beats: [ms], downs: [ms], meter}}; read by ev_ball.py.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:music_streaming_app/services/transition/tiny_beat.dart';
import 'package:music_streaming_app/services/transition/tiny_beat_net.dart';

Map<String, Object?> _one(List<String> files) {
  final out = <String, Object?>{};
  for (final path in files) {
    final b = File(path).readAsBytesSync();
    final a = TinyBeatNet.run(Int16List.view(b.buffer, b.offsetInBytes, b.length ~/ 2));
    final g = a == null ? null : TinyBeat.grid(a);
    out[File(path).uri.pathSegments.last.replaceAll('.s16', '')] = g == null
        ? null
        : {'bpm': g.bpm, 'conf': g.confidence, 'beats': g.beatsMs, 'downs': g.downbeatsMs, 'meter': g.beatsPerBar};
  }
  return out;
}

Future<void> main(List<String> args) async {
  final files = [
    for (final f in Directory(args[0]).listSync().whereType<File>())
      if (f.path.endsWith('.s16')) f.path,
  ]..sort();
  final watch = Stopwatch()..start();
  const n = 4;
  final parts = await Future.wait([
    for (var k = 0; k < n; k++)
      Isolate.run(() => _one([for (var i = k; i < files.length; i += n) files[i]])),
  ]);
  File(args[1]).writeAsStringSync(jsonEncode({for (final p in parts) ...p}));
  stdout.writeln('${files.length} files in ${watch.elapsedMilliseconds} ms on $n isolates');
}
