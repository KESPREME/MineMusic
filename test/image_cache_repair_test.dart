import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/image_cache_repair.dart';

void main() {
  test('empty pictures go, whole ones and those on their way in stay', () {
    final dir = Directory.systemTemp.createTempSync('image_cache');
    addTearDown(() => dir.deleteSync(recursive: true));
    final now = DateTime.now();
    final old = now.subtract(const Duration(hours: 1));
    void put(String name, List<int> bytes, DateTime at) =>
        File('${dir.path}/$name')
          ..writeAsBytesSync(bytes)
          ..setLastModifiedSync(at);
    put('empty.jpg', const [], old);
    put('zeros.jpg', List.filled(4000, 0), old);
    put('whole.jpg', const [0xff, 0xd8, 0xff, 0xe0, 0, 0], old);
    put('video.mp4', [0, 0, 0, 0x18, 0x66, 0x74, ...List.filled(20, 0)], old);
    put('coming.jpg', const [], now);

    final removed = removeEmptyImages(dir.path,
        before: now.subtract(const Duration(minutes: 1)));
    expect(removed, 2);
    expect(
      {for (final f in dir.listSync()) f.uri.pathSegments.last},
      {'whole.jpg', 'video.mp4', 'coming.jpg'},
    );
  });

  test('no cache yet: nothing to do', () {
    expect(removeEmptyImages('/no/such/folder', before: DateTime.now()), 0);
  });
}
