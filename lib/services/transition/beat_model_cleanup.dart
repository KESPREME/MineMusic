// lib/services/transition/beat_model_cleanup.dart
//
// Old installs downloaded the Beat This! model (~15 MB) into <app support>/beat_this. The app no
// longer uses it: this removes the files that download wrote, then the folder if that left it empty.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Everything the download ever wrote (it kept no state file of its own).
const List<String> _written = <String>[
  'logmel.onnx',
  'logmel.onnx.part',
  'beat_this_small0.onnx',
  'beat_this_small0.onnx.part',
];

/// Best effort, never throws, and cheap enough to run at every start (one `exists` once it is done).
Future<void> removeDownloadedBeatModel({Future<Directory> Function()? support}) async {
  try {
    final base = await (support ?? getApplicationSupportDirectory)();
    final dir = Directory(p.join(base.path, 'beat_this'));
    if (!await dir.exists()) return;
    for (final name in _written) {
      final f = File(p.join(dir.path, name));
      if (await f.exists()) await f.delete();
    }
    if (await dir.list().isEmpty) await dir.delete();
  } catch (e) {
    if (kDebugMode) debugPrint('removeDownloadedBeatModel: $e');
  }
}
