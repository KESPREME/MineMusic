import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/services/downloads/download_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

Track _track(String id, {String art = ''}) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist',
      albumName: 'Album',
      albumArtUrl: art,
      previewUrl: '',
    );

DownloadManager _manager(Directory dir) => DownloadManager(
      resolveStreamForTrack: (_) async => null,
      onMessage: (_) {},
      onTransientFailure: (_, __) {},
      isOffline: () => false,
      isConnected: () => true,
      stopActiveTrack: (_) async {},
      removeLocalTrackByPath: (_) {},
      baseDirectory: () async => dir,
    );

/// Saved metadata for [count] songs whose files exist.
Future<List<String>> _seed(Directory dir, int count) async {
  final entries = <Map<String, dynamic>>[];
  final ids = <String>[];
  for (var i = 0; i < count; i++) {
    final id = 'song$i';
    final file = File('${dir.path}/$id.mp3')..writeAsBytesSync([0]);
    ids.add(id);
    entries.add({'id': id, 'filePath': file.path, 'track': _track(id).toJson()});
  }
  SharedPreferences.setMockInitialValues(
      {'downloadedTracks': jsonEncode(entries)});
  return ids;
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('dl_races');
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a list read before the downloads are loaded is not kept', () async {
    await _seed(dir, 3);
    final manager = _manager(dir);

    await manager.getDownloadedTracks();
    await manager.loadMetadata();

    expect((await manager.getDownloadedTracks()).length, 3);
  });

  test('a download finishing while the list is read does not fail the read',
      () async {
    final ids = await _seed(dir, 5);
    final manager = _manager(dir);
    await manager.loadMetadata();

    final read = manager.getDownloadedTracks();
    manager.metadata['new'] = {
      'track': _track('new'),
      'filePath': '${dir.path}/${ids.first}.mp3',
    };

    expect((await read).map((t) => t.id), containsAll(<String>[...ids, 'new']));
  });

  test('an older, slower metadata save does not overwrite a newer one',
      () async {
    SharedPreferences.setMockInitialValues({});
    final manager = _manager(dir);
    for (var i = 0; i < 20000; i++) {
      manager.metadata['song$i'] = {
        'track': _track('song$i'),
        'filePath': '/music/song$i.mp3',
      };
    }

    final older = manager.saveMetadata();
    manager.metadata.removeWhere((id, _) => id != 'song0');
    final newer = manager.saveMetadata();
    await Future.wait([older, newer]);

    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('downloadedTracks')!) as List;
    expect(saved.length, 1);
  });
}
