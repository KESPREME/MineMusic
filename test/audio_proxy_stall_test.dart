import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/audio_proxy/audio_proxy_server.dart';

import 'support/audio_upstream.dart';

/// A connection that goes quiet without closing (a router that lost its line)
/// must not hold a song for as long as the app runs.

void main() {
  late Directory dir;
  late AudioUpstream upstream;
  late AudioProxyServer server;
  late String cachePath;
  final body = patternBytes(64 * 1024);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('audio_proxy_stall');
    cachePath = '${dir.path}/audio_abc.m4a';
    upstream = AudioUpstream(body);
    await upstream.start();
    server = AudioProxyServer(stallTimeout: const Duration(milliseconds: 400));
    await server.start();
  });

  tearDown(() async {
    if (upstream.gate?.isCompleted == false) upstream.gate!.complete();
    await server.close();
    await upstream.stop();
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // A handle the OS has not released yet.
    }
  });

  test('a download whose host goes silent fails, and the next one succeeds',
      () async {
    upstream.holdAfter = 16 * 1024;
    upstream.gate = Completer<void>(); // never opened during the download
    server.register('a', upstream.url.toString(), const {}, cachePath);

    final first = await server
        .prefetchOutcome(cachePath)
        .timeout(const Duration(seconds: 5));
    expect(first, PrefetchOutcome.failed);

    upstream.holdAfter = null;
    server.register('b', upstream.url.toString(), const {}, cachePath);
    expect(await server.prefetchOutcome(cachePath), PrefetchOutcome.done);
  });

  test('a host that never answers does not hold the song either', () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final held = <Socket>[];
    silent.listen(held.add);
    addTearDown(() async {
      for (final socket in held) {
        socket.destroy();
      }
      await silent.close();
    });
    server.register(
        'a', 'http://127.0.0.1:${silent.port}/x', const {}, cachePath);

    expect(
        await server
            .prefetchOutcome(cachePath)
            .timeout(const Duration(seconds: 5)),
        PrefetchOutcome.failed);
  });

  test('a fresh URL given while the old one is downloading is the one kept',
      () async {
    final fresh = AudioUpstream(body);
    await fresh.start();
    addTearDown(fresh.stop);
    upstream.holdAfter = 16 * 1024;
    upstream.gate = Completer<void>();
    server.register('a', upstream.url.toString(), const {}, cachePath);
    final first = server.prefetchOutcome(cachePath);
    await eventually(() => upstream.ranges.isNotEmpty);
    // The player retries with a new signed URL before the old download dies.
    server.register('b', fresh.url.toString(), const {}, cachePath);
    expect(await first, PrefetchOutcome.failed);

    expect(await server.prefetchOutcome(cachePath), PrefetchOutcome.done);
    expect(fresh.ranges, hasLength(1));
  });
}
