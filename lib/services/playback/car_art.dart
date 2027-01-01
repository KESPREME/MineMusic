import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Only issue references for art the app knows. The provider accepts a digest,
/// never a path or a URL supplied by a browser client.
class CarArt {
  static Future<Directory>? _folder;

  static Future<Directory> _open() async {
    final cache = await getTemporaryDirectory();
    return Directory('${cache.path}/car_art').create(recursive: true);
  }

  static Future<Uri?> cover(String id, String url) async {
    if (!Platform.isAndroid || url.length > 2048) return null;
    try {
      final dir = await (_folder ??= _open());
      final key = sha256.convert(utf8.encode(jsonEncode([id, url])));
      final ref = File('${dir.path}/$key.ref');
      if (!await ref.exists()) {
        await ref.writeAsString(jsonEncode([id, url]));
      }
      return Uri.parse('content://com.example.music_streaming_app.carart/$key');
    } catch (_) {
      return null;
    }
  }
}
