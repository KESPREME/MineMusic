// A phone that goes down while pictures are being saved leaves files with
// nothing in them. The image cache goes by the name alone and would hand out
// the empty file for as long as it keeps it: the picture stays away. Without
// the file it is fetched again.

import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';

import 'storage_usage.dart' show kImageCacheFolder;

/// Takes the empty files out of the image cache, off the UI isolate.
Future<void> repairImageCache() async {
  try {
    // Files younger than this may be on their way in.
    final started = DateTime.now().subtract(const Duration(seconds: 5));
    final folder = '${(await getTemporaryDirectory()).path}/$kImageCacheFolder';
    await Isolate.run(() => removeEmptyImages(folder, before: started));
  } catch (_) {
    // No such folder on this platform, or in a test: nothing to repair.
  }
}

/// Deletes the files of [folder] last written before [before] that are empty
/// or start with nothing but zeros, as no picture does. Returns how many.
int removeEmptyImages(String folder, {required DateTime before}) {
  final directory = Directory(folder);
  if (!directory.existsSync()) return 0;
  var removed = 0;
  for (final file in directory.listSync(followLinks: false)) {
    if (file is! File) continue;
    try {
      final stat = file.statSync();
      if (!stat.modified.isBefore(before)) continue;
      if (stat.size > 0) {
        final open = file.openSync();
        try {
          if (open.readSync(16).any((byte) => byte != 0)) continue;
        } finally {
          open.closeSync();
        }
      }
      file.deleteSync();
      removed++;
    } on FileSystemException {
      continue; // Gone meanwhile.
    }
  }
  return removed;
}
