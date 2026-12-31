import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/audio_proxy/audio_proxy_server.dart' show PrefetchOutcome;
import 'package:music_streaming_app/services/audio_proxy/isolate_audio_proxy.dart';

import 'support/audio_upstream.dart';

/// The byte proxy: a background isolate that owns the streamed audio, so the
/// UI isolate never reads a TLS socket or copies a chunk. These tests run the
/// real isolate against a real local "upstream" over real sockets.

void main() {
  late Directory dir;
  late AudioUpstream upstream;
  late IsolateAudioProxy proxy;
  late String cachePath;
  // 1 MB and an odd tail, so range arithmetic cannot pass by accident.
  final body = patternBytes(1024 * 1024 + 321);

  Future<Uri> register({
    String? path,
    Map<String, String>? headers,
  }) async {
    final uri = await proxy.register(
      url: upstream.url.toString(),
      headers: headers ?? const {'User-Agent': 'MineTest/1'},
      cachePath: path ?? cachePath,
    );
    expect(uri, isNotNull, reason: 'the proxy isolate must come up');
    return uri!;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('audio_proxy_test');
    cachePath = '${dir.path}/audio_abc.m4a';
    upstream = AudioUpstream(body);
    await upstream.start();
    proxy = IsolateAudioProxy();
  });

  tearDown(() async {
    await proxy.dispose();
    await upstream.stop();
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // A handle the OS has not released yet; the temp dir is disposable.
    }
  });

  group('serving', () {
    test('a plain GET returns every upstream byte, as a 200', () async {
      final local = await register();

      final got = await getBytes(local);

      expect(got.status, 200);
      expect(got.bytes, body);
      expect(got.headers.contentLength, body.length);
      expect(got.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
      expect(got.headers.contentType.toString(), 'audio/mp4');
    });

    test(
        'the URL is local, tokenised and carries no audio bytes through the caller',
        () async {
      final a = await register();
      final b = await register(path: '${dir.path}/audio_other.m4a');

      expect(a.host, '127.0.0.1');
      expect(a.pathSegments.first, 's');
      expect(a.pathSegments.last.length, greaterThanOrEqualTo(24),
          reason: 'an unguessable token, since other apps can reach localhost');
      expect(a.path, isNot(b.path));
      expect(proxy.upstreamOf(a), upstream.url.toString());
    });

    test('Range reads at the start, middle and end are exact 206s', () async {
      final local = await register();
      // Let the download finish so the answers come from the cache.
      await getBytes(local);
      await eventually(() => File(cachePath).existsSync());

      final cases = <String, List<int>>{
        'bytes=0-99': [0, 99],
        'bytes=5000-5999': [5000, 5999],
        'bytes=${body.length - 100}-': [body.length - 100, body.length - 1],
        'bytes=0-': [0, body.length - 1],
        'bytes=-250': [body.length - 250, body.length - 1],
      };
      for (final entry in cases.entries) {
        final from = entry.value[0];
        final to = entry.value[1];
        final got = await getBytes(local, range: entry.key);
        expect(got.status, 206, reason: entry.key);
        expect(got.headers.value(HttpHeaders.contentRangeHeader),
            'bytes $from-$to/${body.length}',
            reason: entry.key);
        expect(got.headers.contentLength, to - from + 1, reason: entry.key);
        expect(got.bytes, body.sublist(from, to + 1), reason: entry.key);
      }
    });

    test('Range reads are exact while the song is still downloading', () async {
      upstream.holdAfter = 300 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();

      // Within what has arrived: served from the part file.
      final head = await getBytes(local, range: 'bytes=0-1999');
      expect(head.status, 206);
      expect(head.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 0-1999/${body.length}');
      expect(head.bytes, body.sublist(0, 2000));

      upstream.gate!.complete();
    });

    test('a range past the end is a 416 with the length', () async {
      final local = await register();
      await getBytes(local);
      await eventually(() => File(cachePath).existsSync());

      final got = await getBytes(local, range: 'bytes=${body.length}-');

      expect(got.status, 416);
      expect(got.headers.value(HttpHeaders.contentRangeHeader),
          'bytes */${body.length}');
    });

    test('an unknown token is a 404', () async {
      final local = await register();
      final bogus = local.replace(pathSegments: ['s', 'nope']);

      expect((await getBytes(bogus)).status, 404);
    });
  });

  group('while downloading', () {
    test(
        'a concurrent reader gets bytes as they arrive, before the download ends',
        () async {
      upstream.holdAfter = 200 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(local);
      final res = await req.close();
      final out = BytesBuilder(copy: false);
      final early = Completer<void>();
      final done = Completer<void>();
      res.listen((chunk) {
        out.add(chunk);
        if (out.length >= 200 * 1024 && !early.isCompleted) early.complete();
      }, onDone: done.complete, onError: done.completeError);

      // The upstream is stalled at 200 KB: these bytes can only have come
      // through while the download was still in flight.
      await early.future.timeout(const Duration(seconds: 10));
      expect(File(cachePath).existsSync(), isFalse,
          reason: 'the final file only appears when the song is whole');
      expect(File('$cachePath.part').existsSync(), isTrue);

      upstream.gate!.complete();
      await done.future.timeout(const Duration(seconds: 10));
      expect(out.takeBytes(), body);
    });

    test('a seek past what is downloaded opens a ranged upstream leg',
        () async {
      upstream.holdAfter = 100 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();
      // Start the main download.
      final first = await getBytes(local, range: 'bytes=0-9');
      expect(first.status, 206);

      final from = 700 * 1024;
      final got = await getBytes(local, range: 'bytes=$from-${from + 4999}');

      expect(got.status, 206);
      expect(got.headers.value(HttpHeaders.contentRangeHeader),
          'bytes $from-${from + 4999}/${body.length}');
      expect(got.bytes, body.sublist(from, from + 5000));
      expect(upstream.ranges.whereType<String>(),
          contains('bytes=$from-${from + 4999}'),
          reason: 'the far read must come from its own upstream request');
      expect(File(cachePath).existsSync(), isFalse,
          reason: 'the main download is still held back');

      upstream.gate!.complete();
      await eventually(() => File(cachePath).existsSync());
    });

    test('readers racing the end of the download all get exact bytes',
        () async {
      // A slow host (~0.4 s for the song) and readers arriving all along it,
      // some before the end, some across the part -> final rename, some after.
      upstream.sliceDelay = const Duration(milliseconds: 6);
      final local = await register();
      final random = Random(5);
      final readers = <Future<void>>[];
      for (var i = 0; i < 10; i++) {
        final from = random.nextInt(body.length - 1);
        final to = min(body.length - 1, from + random.nextInt(300 * 1024));
        readers.add(() async {
          await Future<void>.delayed(Duration(milliseconds: i * 45));
          final got = await getBytes(local, range: 'bytes=$from-$to');
          expect(got.status, 206, reason: 'reader $i');
          expect(got.bytes, body.sublist(from, to + 1), reason: 'reader $i');
        }());
      }
      await Future.wait(readers);

      await eventually(() => File(cachePath).existsSync());
      expect(File(cachePath).readAsBytesSync(), body);
    });

    test('two registrations of one cache file share a single download',
        () async {
      upstream.holdAfter = 100 * 1024;
      upstream.gate = Completer<void>();
      final a = await register();
      final b = await register();
      expect(a.path, isNot(b.path));

      final ra = getBytes(a);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final rb = getBytes(b);
      upstream.gate!.complete();

      expect((await ra).bytes, body);
      expect((await rb).bytes, body);
      expect(upstream.ranges.where((r) => r == null), hasLength(1),
          reason: 'two writers on one .part file would corrupt it');
    });
  });

  group('the cache file', () {
    test('a finished download is renamed from .part to the exact final file',
        () async {
      final local = await register();

      await getBytes(local);

      await eventually(() => File(cachePath).existsSync());
      expect(File(cachePath).lengthSync(), body.length);
      expect(File(cachePath).readAsBytesSync(), body);
      expect(File('$cachePath.part').existsSync(), isFalse);
    });

    test('a truncated upstream never produces the final file', () async {
      upstream.truncateAt = 300 * 1024;
      final local = await register();

      Object? error;
      try {
        final got = await getBytes(local);
        // If the client saw a clean end it must at least not be the whole song.
        expect(got.bytes.length, lessThan(body.length));
      } on Object catch (e) {
        error = e;
      }
      // Give the download its chance to (wrongly) promote the partial file.
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(File(cachePath).existsSync(), isFalse);
      expect(File('$cachePath.part').existsSync(), isFalse,
          reason: 'a dead download leaves no part file behind');
      expect(error, isNotNull,
          reason: 'the player must see the failure, not a short song');
    });

    test('an upstream error status is a failure the player can see', () async {
      upstream.failWith = 403;
      final local = await register();

      final got = await getBytes(local);

      expect(got.status, greaterThanOrEqualTo(500));
      expect(File(cachePath).existsSync(), isFalse);
    });

    test('a finished cache is served from disk with ranges, without upstream',
        () async {
      File(cachePath).writeAsBytesSync(body);
      File('$cachePath.mime').writeAsStringSync('audio/mp4');
      final local = await register();

      final got = await getBytes(local, range: 'bytes=1000-1999');

      expect(got.status, 206);
      expect(got.bytes, body.sublist(1000, 2000));
      expect(got.headers.contentType.toString(), 'audio/mp4');
      expect(upstream.ranges, isEmpty);
    });

    test('an upstream that has no range support is served whole with a 200',
        () async {
      upstream.supportRange = false;
      final local = await register();

      final got = await getBytes(local, range: 'bytes=5000-');

      expect(got.status, 200);
      expect(got.bytes, body);
      expect(got.headers.value(HttpHeaders.acceptRangesHeader), isNull);
    });
  });

  group('what goes upstream', () {
    test('the headers arrive upstream, and gzip is not asked for', () async {
      final local = await register(headers: const {
        'User-Agent': 'com.google.android.apps.youtube.vr.oculus/1.0',
        'Accept-Encoding': 'gzip',
        'Referer': 'https://www.youtube.com/',
      });

      await getBytes(local);

      final h = upstream.seen.single;
      expect(h.value(HttpHeaders.userAgentHeader),
          'com.google.android.apps.youtube.vr.oculus/1.0');
      expect(h.value(HttpHeaders.refererHeader), 'https://www.youtube.com/');
      expect(h.value(HttpHeaders.acceptEncodingHeader) ?? '',
          isNot(contains('gzip')));
    });

    test('a ranged leg carries the same headers', () async {
      upstream.holdAfter = 50 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();
      await getBytes(local, range: 'bytes=0-9');

      await getBytes(local, range: 'bytes=800000-800099');

      final leg = upstream.seen.last;
      expect(leg.value(HttpHeaders.userAgentHeader), 'MineTest/1');
      expect(leg.value(HttpHeaders.acceptEncodingHeader) ?? '',
          isNot(contains('gzip')));
      upstream.gate!.complete();
    });
  });

  group('without a cache file', () {
    test('every GET is forwarded with its Range and nothing is written',
        () async {
      final uri = await proxy.register(
        url: upstream.url.toString(),
        headers: const {'User-Agent': 'MineTest/1'},
      );
      expect(uri, isNotNull);

      final got = await getBytes(uri!, range: 'bytes=2000-2999');

      expect(got.status, 206);
      expect(got.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 2000-2999/${body.length}');
      expect(got.bytes, body.sublist(2000, 3000));
      expect(upstream.ranges.last, 'bytes=2000-2999');
      expect(
          upstream.seen.last.value(HttpHeaders.userAgentHeader), 'MineTest/1');
      expect(dir.listSync(), isEmpty);
    });

    test('a plain GET passes through as a 200', () async {
      final uri = await proxy.register(url: upstream.url.toString());

      final got = await getBytes(uri!);

      expect(got.status, 200);
      expect(got.bytes, body);
    });

    test('the upstream status is relayed as it is', () async {
      upstream.failWith = 403;
      final uri = await proxy.register(url: upstream.url.toString());

      final got = await getBytes(uri!);

      expect(got.status, 403);
    });
  });

  group('prefetch', () {
    test('caches the whole song with no reader on it, then says so', () async {
      await register();

      final ok = await proxy.prefetch(cachePath);

      expect(ok, isTrue);
      expect(File(cachePath).readAsBytesSync(), body);
      expect(File('$cachePath.part').existsSync(), isFalse);
      expect(upstream.seen.length, 1, reason: 'one unranged GET, no reader');
    });

    test('a request for the same song while it downloads shares that download',
        () async {
      upstream.holdAfter = 200 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();

      final prefetch = proxy.prefetch(cachePath);
      await eventually(() => File('$cachePath.part').existsSync());
      final reader = getBytes(local); // ExoPlayer arrives late
      await Future<void>.delayed(const Duration(milliseconds: 100));
      upstream.gate!.complete();

      expect(await prefetch, isTrue);
      expect((await reader).bytes, body);
      expect(upstream.seen.length, 1, reason: 'the player did not start a second download');
    });

    test('a request after the prefetch is served from the finished file', () async {
      final local = await register();
      expect(await proxy.prefetch(cachePath), isTrue);

      final got = await getBytes(local);

      expect(got.bytes, body);
      expect(upstream.seen.length, 1);
    });

    test('a song that is already cached is not fetched again', () async {
      await register();
      File(cachePath).writeAsBytesSync(body);

      expect(await proxy.prefetch(cachePath), isTrue);
      expect(upstream.seen, isEmpty);
    });

    test('a second prefetch of a song in flight waits for the same download',
        () async {
      upstream.holdAfter = 100 * 1024;
      upstream.gate = Completer<void>();
      await register();

      final a = proxy.prefetch(cachePath);
      final b = proxy.prefetch(cachePath);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      upstream.gate!.complete();

      expect(await a, isTrue);
      expect(await b, isTrue);
      expect(upstream.seen.length, 1);
    });

    test('a path that was never registered, and a failed download, answer false',
        () async {
      await register();
      expect(await proxy.prefetch('${dir.path}/audio_unknown.m4a'), isFalse);

      upstream.failWith = 403;
      expect(await proxy.prefetch(cachePath), isFalse);
      expect(File(cachePath).existsSync(), isFalse);
    });

    test('a proxy that cannot start answers false', () async {
      final broken = IsolateAudioProxy(
        spawn: (ready, onExit) =>
            Future<Isolate>.error(StateError('no isolates here')),
      );
      addTearDown(broken.dispose);

      expect(await broken.prefetch(cachePath), isFalse);
      expect(await broken.prefetchOutcome(cachePath), PrefetchOutcome.unavailable);
    });

    test('the outcome says why it did not finish', () async {
      await register();
      expect(await proxy.prefetchOutcome('${dir.path}/audio_unknown.m4a'),
          PrefetchOutcome.unregistered,
          reason: 'nothing is registered under that path (never, or pruned)');

      upstream.failWith = 403;
      expect(await proxy.prefetchOutcome(cachePath), PrefetchOutcome.failed);

      upstream.failWith = null;
      expect(await proxy.prefetchOutcome(cachePath), PrefetchOutcome.done);
    });
  });

  group('lifecycle', () {
    test('pruning unregisters the tokens that left the window, keeps the rest',
        () async {
      final gone = await register(path: '${dir.path}/audio_gone.m4a');
      final kept = await register(path: '${dir.path}/audio_kept.m4a');
      final fresh = await register(path: '${dir.path}/audio_fresh.m4a');

      proxy.prune(inUse: [kept], keepRecent: 1);
      // The unregister message and the next request travel different paths;
      // a request that follows is processed after it.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect((await getBytes(gone)).status, 404);
      expect(proxy.upstreamOf(gone), isNull);
      expect((await getBytes(kept, range: 'bytes=0-9')).status, 206);
      expect((await getBytes(fresh, range: 'bytes=0-9')).status, 206,
          reason:
              'the newest registration is protected: it may not be installed yet');
    });

    test('an unregistered song that is mid-download still finishes its cache',
        () async {
      upstream.holdAfter = 100 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();
      await getBytes(local, range: 'bytes=0-9');

      proxy.prune(inUse: const [], keepRecent: 0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      upstream.gate!.complete();

      // The same policy as LockCachingAudioSource, which nothing ever cancelled:
      // a started download runs to the end, so the song can be replayed offline.
      await eventually(() => File(cachePath).existsSync());
      expect(File(cachePath).readAsBytesSync(), body);
    });

    test('dispose stops serving and removes an unfinished part file', () async {
      upstream.holdAfter = 100 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();
      await getBytes(local, range: 'bytes=0-9');
      await eventually(() => File('$cachePath.part').existsSync());

      await proxy.dispose();

      expect(File('$cachePath.part').existsSync(), isFalse);
      expect(File(cachePath).existsSync(), isFalse);
      Object? error;
      try {
        await getBytes(local);
      } on Object catch (e) {
        error = e;
      }
      expect(error, isNotNull, reason: 'the server is gone');
      upstream.gate!.complete();
    });

    test('an isolate that cannot start means register answers null', () async {
      final broken = IsolateAudioProxy(
        spawn: (ready, onExit) =>
            Future<Isolate>.error(StateError('no isolates here')),
      );
      addTearDown(broken.dispose);

      final uri = await broken.register(
        url: upstream.url.toString(),
        cachePath: cachePath,
      );

      expect(uri, isNull);
    });

    test('an isolate that starts but never reports is given up on', () async {
      final mute = IsolateAudioProxy(
        startTimeout: const Duration(milliseconds: 200),
        spawn: (ready, onExit) =>
            Isolate.spawn<SendPort>(_hangingIsolate, ready, onExit: onExit),
      );
      addTearDown(mute.dispose);

      expect(await mute.register(url: upstream.url.toString()), isNull);
      // And it does not retry a start that has already failed.
      expect(await mute.register(url: upstream.url.toString()), isNull);
    });

    test('an isolate that dies before reporting means register answers null',
        () async {
      final dead = IsolateAudioProxy(
        spawn: (ready, onExit) =>
            Isolate.spawn<SendPort>(_returningIsolate, ready, onExit: onExit),
      );
      addTearDown(dead.dispose);

      expect(await dead.register(url: upstream.url.toString()), isNull);
    });
  });
}

/// Alive but silent: the proxy must time out rather than wait for ever.
void _hangingIsolate(SendPort ready) {
  ReceivePort();
}

/// Ends at once without a word.
void _returningIsolate(SendPort ready) {}
