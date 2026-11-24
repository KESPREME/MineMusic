import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:music_streaming_app/services/audio_proxy/isolate_audio_proxy.dart';
import 'package:music_streaming_app/services/audio_service.dart';

import 'support/audio_upstream.dart';

/// Streamed songs reach ExoPlayer through the byte proxy isolate instead of
/// just_audio's Dart proxy on the UI isolate. What the player is handed is a
/// plain localhost URL with no headers (so just_audio has nothing to proxy),
/// and every other reader of the cache still finds the file where it was.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every HttpClient with a 400; these tests talk to
  // real local servers.
  HttpOverrides.global = null;

  late Directory temp;
  late Directory cacheDir;
  late AudioUpstream upstream;
  final body = patternBytes(400 * 1024 + 7);

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('audio_service_proxy');
    cacheDir = Directory('${temp.path}/audio_cache');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => temp.path,
    );
    upstream = AudioUpstream(body);
    await upstream.start();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'), null);
    await upstream.stop();
    try {
      await temp.delete(recursive: true);
    } on FileSystemException {
      // Disposable.
    }
  });

  Future<UriAudioSource> build(
    AudioService svc, {
    bool cacheWrites = true,
    String id = 'abc12345678',
  }) async {
    final source = await svc.buildSource(
      url: upstream.url.toString(),
      headers: const {'User-Agent': 'MineTest/1'},
      title: 'Song',
      artist: 'Artist',
      id: id,
      cacheWrites: cacheWrites,
    );
    expect(source, isA<UriAudioSource>());
    return source! as UriAudioSource;
  }

  test('an uncached song is a header-less localhost URL, and its bytes flow',
      () async {
    final svc = AudioService();
    addTearDown(svc.dispose);

    final source = await build(svc);

    expect(source.uri.host, '127.0.0.1');
    expect(source.uri.port, isNot(upstream.url.port));
    expect(source.headers, isNull,
        reason:
            'a header-ful UriAudioSource is proxied by just_audio, on the UI isolate');
    expect(source.tag, isA<MediaItem>());
    expect((source.tag! as MediaItem).id, 'abc12345678');

    final got = await getBytes(source.uri);
    expect(got.bytes, body);
    expect(
        upstream.seen.single.value(HttpHeaders.userAgentHeader), 'MineTest/1');
  });

  test('the cache file keeps its name and fills in as before', () async {
    final svc = AudioService();
    addTearDown(svc.dispose);
    final source = await build(svc);

    await getBytes(source.uri);

    final cache = File('${cacheDir.path}/audio_abc12345678.m4a');
    await eventually(() => cache.existsSync());
    expect(cache.readAsBytesSync(), body);
    expect(File('${cache.path}.part').existsSync(), isFalse);
    // And the next build for that song plays it from disk.
    final again = await svc.buildSource(
      url: upstream.url.toString(),
      id: 'abc12345678',
    );
    expect((again! as UriAudioSource).uri.scheme, 'file');
  });

  test('prefetchAudio downloads a registered song with no reader, and the player\'s later request shares it',
      () async {
    final svc = AudioService();
    addTearDown(svc.dispose);
    final source = await build(svc);
    final cache = File('${cacheDir.path}/audio_abc12345678.m4a');
    expect(cache.existsSync(), isFalse);

    final file = await svc.prefetchAudio('abc12345678');

    expect(file, cache.path);
    expect(cache.readAsBytesSync(), body);
    expect((await getBytes(source.uri)).bytes, body, reason: 'served from the finished file');
    expect(upstream.seen.length, 1, reason: 'one download, the prefetch\'s');
    expect(await svc.prefetchAudio('abc12345678'), cache.path, reason: 'already cached: nothing to do');
  });

  test('prefetchAudioDetailed says why a prefetch did not give a file', () async {
    final svc = AudioService();
    addTearDown(svc.dispose);

    final none = await svc.prefetchAudioDetailed('neverbuilt1');
    expect(none.file, isNull);
    expect(none.why, 'unregistered', reason: 'the proxy has nothing under that cache path');

    // A song that is still arriving when the time given runs out.
    upstream.holdAfter = 100 * 1024;
    upstream.gate = Completer<void>();
    await build(svc, id: 'slowsong123');
    final slow = await svc.prefetchAudioDetailed('slowsong123', timeout: const Duration(milliseconds: 300));
    expect(slow.file, isNull);
    expect(slow.why, 'timeout');
    upstream.gate!.complete();
  });

  test('a song the window never registered is registered from the pair and fetched', () async {
    final svc = AudioService();
    addTearDown(svc.dispose);
    final cache = File('${cacheDir.path}/audio_neverbuilt1.m4a');

    final got = await svc.prefetchAudioDetailed(
      'neverbuilt1',
      resolveUpstream: () async => (url: upstream.url.toString(), headers: <String, String>{'User-Agent': 'MineTest/1'}),
    );

    expect(got.why, 'done');
    expect(got.file, cache.path);
    expect(cache.readAsBytesSync(), body);
    expect(upstream.seen.single.value(HttpHeaders.userAgentHeader), 'MineTest/1');
    expect((await svc.prefetchAudioDetailed('neverbuilt1')).why, 'cached');
  });

  test('prefetchAudio of a song the window never registered is null', () async {
    final svc = AudioService();
    addTearDown(svc.dispose);

    expect(await svc.prefetchAudio('neverbuilt1'), isNull);
    expect(upstream.seen, isEmpty);
  });

  test('a finished cache plays from the file, with nothing registered',
      () async {
    cacheDir.createSync(recursive: true);
    File('${cacheDir.path}/audio_abc12345678.m4a').writeAsBytesSync(body);
    final svc = AudioService();
    addTearDown(svc.dispose);

    final source = await build(svc);

    expect(source.uri.scheme, 'file');
    expect(upstream.seen, isEmpty);
  });

  test('a transition deck streams without writing the cache', () async {
    final svc = AudioService();
    addTearDown(svc.dispose);

    final source = await build(svc, cacheWrites: false);

    expect(source.uri.host, '127.0.0.1');
    expect(source.headers, isNull);
    final got = await getBytes(source.uri, range: 'bytes=100-199');
    expect(got.status, 206);
    expect(got.bytes, body.sublist(100, 200));
    expect(upstream.ranges.last, 'bytes=100-199');
    expect(cacheDir.existsSync() ? cacheDir.listSync() : const [], isEmpty);
  });

  test('a song with no id is still proxied, and uncached', () async {
    final svc = AudioService();
    addTearDown(svc.dispose);

    final source = await svc.buildSource(
      url: upstream.url.toString(),
      headers: const {'User-Agent': 'MineTest/1'},
    );

    final uri = (source! as UriAudioSource).uri;
    expect(uri.host, '127.0.0.1');
    expect((await getBytes(uri)).bytes, body);
  });

  test('a network retry rebuilds from the song\'s own URL, not the local one',
      () async {
    final svc = AudioService();
    addTearDown(svc.dispose);
    final source = await build(svc);

    svc.debugAdoptHead(source);

    expect(svc.debugCurrentUrl, upstream.url.toString());
  });

  test('a local file head still maps to its path', () async {
    final svc = AudioService();
    addTearDown(svc.dispose);
    final source = AudioSource.file('${temp.path}/x.mp3',
        tag: const MediaItem(id: 'x', title: 'x'));

    svc.debugAdoptHead(source);

    expect(svc.debugCurrentUrl, Uri.file('${temp.path}/x.mp3').toFilePath());
  });

  group('when the byte proxy cannot start', () {
    IsolateAudioProxy broken() => IsolateAudioProxy(
          spawn: (ready, onExit) =>
              Future<Isolate>.error(StateError('no isolate')),
        );

    test('the cached path falls back to LockCachingAudioSource', () async {
      final svc = AudioService(audioProxy: broken());
      addTearDown(svc.dispose);

      final source = await svc.buildSource(
        url: upstream.url.toString(),
        headers: const {'User-Agent': 'MineTest/1'},
        id: 'abc12345678',
      );

      // ignore: experimental_member_use
      expect(source, isA<LockCachingAudioSource>());
      expect(source!.tag, isA<MediaItem>());
    });

    test(
        'the transition and id-less paths fall back to a header-ful URI source',
        () async {
      final svc = AudioService(audioProxy: broken());
      addTearDown(svc.dispose);

      final transition = await svc.buildSource(
        url: upstream.url.toString(),
        headers: const {'User-Agent': 'MineTest/1'},
        id: 'abc12345678',
        cacheWrites: false,
      );
      final idless = await svc.buildSource(
        url: upstream.url.toString(),
        headers: const {'User-Agent': 'MineTest/1'},
      );

      for (final source in [transition, idless]) {
        expect(source, isA<UriAudioSource>());
        final uri = source! as UriAudioSource;
        expect(uri.uri, upstream.url);
        expect(uri.headers?['User-Agent'], 'MineTest/1');
        expect(uri.tag, isA<MediaItem>());
      }
    });
  });
}
