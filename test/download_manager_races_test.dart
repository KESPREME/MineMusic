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

DownloadManager _manager(Directory dir, {String? cachedFile}) =>
    DownloadManager(
      resolveStreamForTrack: (_) async => null,
      onMessage: (_) {},
      onTransientFailure: (_, __) {},
      isOffline: () => false,
      isConnected: () => true,
      stopActiveTrack: (_) async {},
      removeLocalTrackByPath: (_) {},
      baseDirectory: () async => dir,
      cachedStreamFile: (_) async => cachedFile,
      artworkTimeout: const Duration(milliseconds: 300),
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

  test('a cover no downloaded song owns is cleared, everything else stays',
      () async {
    await _seed(dir, 1);
    final manager = _manager(dir);
    final downloads = await manager.getDownloadsDirectory();
    File cover(String name, {bool old = true}) {
      final f = File('${downloads.path}/$name.jpg')..writeAsBytesSync([0]);
      if (old) {
        f.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      }
      return f;
    }

    final stray = cover('streamed');
    final owned = cover('song0');
    final fresh = cover('arriving', old: false);
    final song = File('${downloads.path}/streamed.mp3')..writeAsBytesSync([0]);

    await manager.loadMetadata();
    for (var i = 0; i < 100 && stray.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(stray.existsSync(), isFalse);
    expect(owned.existsSync(), isTrue);
    expect(fresh.existsSync(), isTrue);
    expect(song.existsSync(), isTrue);
  });

  test('with nothing downloaded at all, stray covers are cleared too', () async {
    SharedPreferences.setMockInitialValues({});
    final manager = _manager(dir);
    final downloads = await manager.getDownloadsDirectory();
    final stray = File('${downloads.path}/streamed.jpg')
      ..writeAsBytesSync([0])
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));

    await manager.loadMetadata();
    for (var i = 0; i < 100 && stray.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(stray.existsSync(), isFalse);
  });

  test('a cover that never arrives does not hold a finished song at 100%',
      () async {
    SharedPreferences.setMockInitialValues({});
    // Accepts the request and says nothing.
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final held = <Socket>[];
    silent.listen(held.add);
    addTearDown(() async {
      for (final socket in held) {
        socket.destroy();
      }
      await silent.close();
    });
    final played = File('${dir.path}/played')
      ..writeAsBytesSync(List.filled(60 * 1024, 0));
    final manager = _manager(dir, cachedFile: played.path);

    await manager
        .downloadTrack(
            _track('song', art: 'http://127.0.0.1:${silent.port}/a.jpg'))
        .timeout(const Duration(seconds: 5));

    expect(manager.isDownloadedMetadataSync('song'), isTrue);
    expect(manager.isDownloadingSync('song'), isFalse);
  });

  test('a pause that lands as a download finishes is not kept for the next one',
      () async {
    SharedPreferences.setMockInitialValues({});
    final played = File('${dir.path}/played')
      ..writeAsBytesSync(List.filled(60 * 1024, 0));
    String? cached = played.path;
    var resolves = 0;
    late final DownloadManager manager;
    manager = DownloadManager(
      resolveStreamForTrack: (_) async {
        resolves++;
        return null;
      },
      // The connection drops between the last byte and the clean-up.
      onMessage: (m) {
        if (m.endsWith('downloaded.')) manager.pauseAllDownloads();
      },
      onTransientFailure: (_, __) {},
      isOffline: () => false,
      isConnected: () => true,
      stopActiveTrack: (_) async {},
      removeLocalTrackByPath: (_) {},
      baseDirectory: () async => dir,
      cachedStreamFile: (_) async => cached,
    );
    await manager.downloadTrack(_track('song'));
    await manager.deleteDownloadedTrack('song');

    cached = null; // the next attempt fails for good
    await manager.downloadTrack(_track('song'));
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(resolves, 1, reason: 'a failure, not a paused download to resume');
    expect(manager.downloadQueue, isEmpty);
  });
}
