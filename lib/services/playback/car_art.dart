import '../app_platform.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Only issue references for art the app knows. The provider accepts a digest,
/// never a path or a URL supplied by a browser client.
class CarArt {
  static Future<Directory>? _folder;
  static int _writes = 0;

  static Future<void> _trim(Directory dir) async {
    try {
      final entries = <String, DateTime>{};
      await for (final file in dir.list()) {
        if (!file.path.endsWith('.ref')) continue;
        entries[file.path] = (await file.stat()).modified;
      }
      if (entries.length <= 384) return;
      final paths = entries.keys.toList()
        ..sort((a, b) => entries[a]!.compareTo(entries[b]!));
      for (final path in paths.take(paths.length - 384)) {
        await File(path).delete();
        final image = File('${path.substring(0, path.length - 4)}.jpg');
        if (await image.exists()) await image.delete();
      }
    } catch (_) {
      // The system can evict cached files at any time.
    }
  }

  static Future<Directory> _open() async {
    final cache = await getTemporaryDirectory();
    return Directory('${cache.path}/car_art').create(recursive: true);
  }

  static Future<Uri?> cover(String id, String url) async {
    if (!Platform.isAndroid || url.length > 2048) return null;
    if (id.isEmpty && url.isEmpty) return null;
    try {
      final dir = await (_folder ??= _open());
      final key = sha256.convert(utf8.encode(jsonEncode([id, url])));
      final ref = File('${dir.path}/$key.ref');
      if (!await ref.exists()) {
        await ref.writeAsString(jsonEncode([id, url]));
        if (++_writes % 128 == 1) unawaited(_trim(dir));
      }
      return Uri.parse('content://${AppPlatform.applicationId}.carart/$key');
    } catch (_) {
      _folder = null;
      return null;
    }
  }
}
