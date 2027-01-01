// Hands a picture to the system's share sheet through a file in the temporary
// folder. The app that receives it may still be reading it when the sheet
// closes, so a file is removed at a later share, not after this one.

import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

const String kShareFolder = 'share_cards';

/// Writes [png] under [directory] and removes what has been there an hour.
Future<File> writeShareFile(Uint8List png,
    {required String name, required Directory directory, DateTime? now}) async {
  await directory.create(recursive: true);
  final clock = now ?? DateTime.now();
  await for (final old in directory.list(followLinks: false)) {
    if (old is! File) continue;
    try {
      final age = clock.difference((await old.stat()).modified);
      if (age > const Duration(hours: 1)) await old.delete();
    } catch (_) {}
  }
  final file = File('${directory.path}/$name-${clock.millisecondsSinceEpoch}.png');
  return file.writeAsBytes(png, flush: true);
}

Future<void> sharePng(Uint8List png, {required String name}) async {
  final temp = await getTemporaryDirectory();
  final file = await writeShareFile(png,
      name: name, directory: Directory('${temp.path}/$kShareFolder'));
  await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path, mimeType: 'image/png')]));
}
