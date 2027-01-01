// The download queue outlives the app, and stops politely on a full phone.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/models/track.dart';
import 'package:music_streaming_app/providers/music_provider.dart';
import 'package:music_streaming_app/services/downloads/chunked_downloader.dart';
import 'package:music_streaming_app/services/downloads/download_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_lyrics_world.dart';
import 'support/fake_playback.dart';

Track _track(String id) => Track(
      id: id,
      trackName: 'Song $id',
      artistName: 'Artist',
      albumName: 'Album',
      previewUrl: '',
    );

/// Every fetch waits for the test to finish or fail it.
class _Fetches extends ChunkedDownloader {
  final Map<String, Completer<void>> open = {};
  final List<String> started = [];

  String _id(String path) => path.split('/').last.replaceAll('.mp3', '');

  @override
  Future<void> download({
    required Uri url,
    required String path,
    String? userAgent,
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final id = _id(path);
    started.add(id);
    final done = open[id] = Completer<void>();
    await done.future;
    File(path).writeAsBytesSync(List<int>.filled(60 * 1024, 1));
  }

  void finish(String id) => open.remove(id)!.complete();
  void fail(String id, Object error) => open.remove(id)!.completeError(error);
}

const _full = FileSystemException(
    'write failed', 'x', OSError('No space left on device', 28));

class _World {
  _World(this.dir);
  final Directory dir;
  final _Fetches fetches = _Fetches();
  final List<String> messages = [];
  final List<Future<void> Function()> retries = [];
  int noSpace = 0;
  bool connected = true;
  int? free;

  /// The size the URL carries, when it does.
  int? size;

  late final DownloadManager manager = DownloadManager(
    resolveStreamForTrack: (t) async => ResolvedDownload(
        url: 'http://x/${t.id}${size == null ? '' : '?clen=$size'}'),
    onMessage: messages.add,
    onTransientFailure: (_, retry) => retries.add(retry),
    isOffline: () => false,
    isConnected: () => connected,
    stopActiveTrack: (_) async {},
    removeLocalTrackByPath: (_) {},
    onNoSpace: () => noSpace++,
    freeSpace: (_) async => free,
    queueWriteDelay: const Duration(milliseconds: 5),
    downloader: fetches,
    baseDirectory: () async => dir,
  );

  List<String> get queued => manager.downloadQueue.map((t) => t.id).toList();
  List<String> get running =>
      manager.currentlyDownloadingTracks.map((t) => t.id).toList();
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 60));

Future<List<String>> _storedQueue() async {
  final s = (await SharedPreferences.getInstance()).getString('downloadQueue');
  if (s == null) return const [];
  return [for (final e in jsonDecode(s) as List) e['id'] as String];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('dl_queue');
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// A manager that has asked for [ids].
  Future<_World> asked(List<String> ids) async {
    final w = _World(dir);
    await w.manager.loadMetadata();
    for (final id in ids) {
      unawaited(w.manager.downloadTrack(_track(id)));
      await _settle();
    }
    return w;
  }

  /// The app is killed and started again.
  Future<_World> restarted({bool connected = true}) async {
    final w = _World(dir)..connected = connected;
    await w.manager.loadMetadata();
    w.manager.processQueue();
    await _settle();
    return w;
  }

  group('the queue on disk', () {
    test('running and waiting songs come back, in the order asked', () async {
      await asked(['a', 'b', 'c', 'd', 'e']);
      final w = await restarted();
      expect(w.running, ['a', 'b', 'c']);
      expect(w.queued, ['d', 'e']);
    });

    test('finished and cancelled songs do not', () async {
      final first = await asked(['a', 'b', 'c', 'd', 'e']);
      first.fetches.finish('a');
      await _settle();
      first.manager.cancelDownload('e');
      // Real files: on a busy machine they take longer than one wait.
      for (var i = 0; i < 50 && (await _storedQueue()).length != 3; i++) {
        await _settle();
      }
      expect(await _storedQueue(), ['b', 'c', 'd']);
    });

    test('a song already on the phone is dropped', () async {
      final file = File('${dir.path}/a.mp3')
        ..writeAsBytesSync(List<int>.filled(60 * 1024, 1));
      SharedPreferences.setMockInitialValues({
        'downloadQueue': jsonEncode([_track('a').toJson(), _track('b').toJson()]),
        'downloadedTracks': jsonEncode([
          {'id': 'a', 'filePath': file.path, 'track': _track('a').toJson()}
        ]),
      });
      final w = await restarted();
      expect(w.fetches.started, ['b']);
      expect(await _storedQueue(), ['b']);
    });

    test('without a network it waits, and starts when there is one', () async {
      await asked(['a', 'b']);
      final w = await restarted(connected: false);
      expect(w.fetches.started, isEmpty);
      expect(w.queued, ['a', 'b']);

      w.connected = true;
      w.manager.processQueue();
      await _settle();
      expect(w.running, ['a', 'b']);
    });

    test('a song waiting to be retried survives; cancelled, it is not retried',
        () async {
      final w = await asked(['a', 'b']);
      w.fetches.fail('a', const SocketException('reset'));
      await _settle();
      expect(await _storedQueue(), ['a', 'b']);

      w.manager.cancelDownload('a');
      await w.retries.single();
      await _settle();
      expect(w.fetches.started, ['a', 'b'], reason: 'not fetched again');
      expect(await _storedQueue(), ['b']);
    });

    test('a batch of changes is written once', () async {
      final w = _World(dir);
      await w.manager.loadMetadata();
      for (final id in ['a', 'b', 'c', 'd', 'e']) {
        unawaited(w.manager.downloadTrack(_track(id)));
      }
      expect(await _storedQueue(), isEmpty, reason: 'not yet');
      await _settle();
      expect(await _storedQueue(), ['a', 'b', 'c', 'd', 'e']);
    });
  });

  group('a full phone', () {
    test('pauses the queue with one message, in order, and keeps the finished ranges',
        () async {
      final w = await asked(['a', 'b', 'c', 'd']);
      final range = File('${dir.path}/offline_music/a.mp3.part0')
        ..writeAsBytesSync([1]);
      final half = File('${dir.path}/offline_music/a.mp3.tmp')
        ..writeAsBytesSync([1]);

      w.fetches.fail('b', _full);
      await _settle();
      w.fetches.fail('a', _full);
      w.fetches.fail('c', _full);
      await _settle();

      expect(w.noSpace, 1);
      expect(w.manager.isPausedForSpace, isTrue);
      expect(w.queued, ['a', 'b', 'c', 'd']);
      expect(w.running, isEmpty);
      expect(w.messages.where((m) => m.startsWith('Could not download')), isEmpty);
      expect(range.existsSync(), isTrue);
      expect(half.existsSync(), isFalse);
      expect(await _storedQueue(), ['a', 'b', 'c', 'd']);
    });

    test('asking for a download resumes it, what was waiting first', () async {
      final w = await asked(['a', 'b']);
      w.fetches.fail('a', _full);
      w.fetches.fail('b', _full);
      await _settle();

      unawaited(w.manager.downloadTrack(_track('c')));
      await _settle();
      expect(w.manager.isPausedForSpace, isFalse);
      expect(w.running, ['a', 'b', 'c']);
    });

    test('a known size that will not fit is not fetched at all', () async {
      final w = _World(dir)
        ..size = 8 * 1024 * 1024
        ..free = 10 * 1024 * 1024;
      await w.manager.loadMetadata();
      unawaited(w.manager.downloadTrack(_track('a')));
      await _settle();
      expect(w.fetches.started, isEmpty);
      expect(w.noSpace, 1);
      expect(w.queued, ['a']);

      // Still no room: connectivity and lifecycle kicks leave it paused.
      w.manager.processQueue();
      await _settle();
      expect(w.manager.isPausedForSpace, isTrue);
      expect(w.noSpace, 1, reason: 'not said again');

      w.free = 100 * 1024 * 1024;
      w.manager.processQueue();
      await _settle();
      expect(w.fetches.started, ['a']);
    });
  });

  group('the stored library', () {
    test('a bad entry costs that entry, and is written back', () async {
      final file = File('${dir.path}/a.mp3')..writeAsBytesSync([0]);
      SharedPreferences.setMockInitialValues({
        'downloadedTracks': jsonEncode([
          {'id': 'x', 'filePath': 'y', 'track': 'not a song'},
          {'id': 'a', 'filePath': file.path, 'track': _track('a').toJson()},
        ]),
      });
      final w = _World(dir);
      await w.manager.loadMetadata();
      expect(w.manager.metadata.keys, ['a']);

      await w.manager.saveMetadata();
      final stored = (await SharedPreferences.getInstance())
          .getString('downloadedTracks')!;
      expect(stored, contains('not a song'));
    });

    test('a library that cannot be read is kept before anything is saved',
        () async {
      SharedPreferences.setMockInitialValues({'downloadedTracks': '[{'});
      final w = _World(dir);
      await w.manager.loadMetadata();
      await w.manager.saveMetadata();
      final p = await SharedPreferences.getInstance();
      expect(p.getString('downloadedTracks_unreadable'), '[{');
    });
  });

  group('the player', () {
    late MusicProvider player;

    Future<void> start(Map<String, Object> prefs) async {
      SharedPreferences.setMockInitialValues(prefs);
      mockPlaybackChannels();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (call) async => dir.path);
      player = MusicProvider(
        audioService: FakeAudio(),
        streamResolution: FakeResolver().service,
        innerTubeService: QuietInnerTube(),
        lyricsService: FakeLyricsWorld().service,
      );
      await settle(500);
    }

    tearDown(() => player.dispose());

    test('goes on with the queue at start', () async {
      await start({
        'downloadQueue': jsonEncode([song('A').toJson()])
      });
      expect(player.isDownloading.keys, [videoId('A')]);
    });

    test('says a full phone where the listener will see it', () async {
      await start({});
      final said = <String>[];
      player.notices.listen(said.add);
      player.downloads.onNoSpace!();
      await settle();
      expect(said, ['Not enough space on this phone']);
    });
  });
}
