import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/audio_proxy/isolate_audio_proxy.dart';

/// The byte proxy: a background isolate that owns the streamed audio, so the
/// UI isolate never reads a TLS socket or copies a chunk. These tests run the
/// real isolate against a real local "upstream" over real sockets.

/// An upstream audio server: Range support, a hold-back gate to throttle it,
/// and a truncation mode. It records what the proxy sent it.
class _Upstream {
  _Upstream(this.body);

  final Uint8List body;
  late HttpServer _server;
  final List<HttpHeaders> seen = [];
  final List<String?> ranges = [];
  bool supportRange = true;

  /// An unranged response sends this many bytes, then waits for [gate].
  int? holdAfter;
  Completer<void>? gate;

  /// An unranged response sends this many bytes, then drops the connection
  /// although it promised the whole body.
  int? truncateAt;

  /// A non-200 status for every request.
  int? failWith;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/song.m4a');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    try {
      await _serve(req);
    } on Object {
      // The proxy hung up on us (a test tore it down mid-response).
    }
  }

  Future<void> _serve(HttpRequest req) async {
    seen.add(req.headers);
    final range = req.headers.value(HttpHeaders.rangeHeader);
    ranges.add(range);
    final res = req.response;
    if (failWith != null) {
      res.statusCode = failWith!;
      await res.close();
      return;
    }
    res.bufferOutput = false;
    res.headers.set(HttpHeaders.contentTypeHeader, 'audio/mp4');
    if (supportRange) res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    final m =
        range == null ? null : RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
    if (m == null || !supportRange) {
      res.statusCode = 200;
      res.contentLength = body.length;
      if (truncateAt != null) {
        // Promise the whole song, send part of it, hang up.
        final socket = await res.detachSocket(writeHeaders: true);
        socket.add(Uint8List.sublistView(body, 0, truncateAt));
        await socket.flush();
        socket.destroy();
        return;
      }
      var sent = 0;
      while (sent < body.length) {
        final stop = holdAfter;
        if (stop != null && sent >= stop) {
          await gate?.future;
          holdAfter = null;
        }
        var n = min(16 * 1024, body.length - sent);
        if (stop != null && sent < stop) n = min(n, stop - sent);
        res.add(Uint8List.sublistView(body, sent, sent + n));
        await res.flush();
        sent += n;
      }
      await res.close();
      return;
    }
    final from = int.parse(m.group(1)!);
    final to = m.group(2)!.isEmpty
        ? body.length - 1
        : min(int.parse(m.group(2)!), body.length - 1);
    res.statusCode = 206;
    res.headers
        .set(HttpHeaders.contentRangeHeader, 'bytes $from-$to/${body.length}');
    res.contentLength = to - from + 1;
    res.add(Uint8List.sublistView(body, from, to + 1));
    await res.close();
  }
}

class _Got {
  _Got(this.status, this.headers, this.bytes);
  final int status;
  final HttpHeaders headers;
  final Uint8List bytes;
}

Future<_Got> _get(Uri url, {String? range}) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(url);
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final res = await req.close();
    final out = BytesBuilder(copy: false);
    await for (final chunk in res) {
      out.add(chunk);
    }
    return _Got(res.statusCode, res.headers, out.takeBytes());
  } finally {
    client.close(force: true);
  }
}

Uint8List _pattern(int n) {
  final r = Random(11);
  return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
}

Future<void> _eventually(bool Function() ok,
    {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('condition not met in $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late Directory dir;
  late _Upstream upstream;
  late IsolateAudioProxy proxy;
  late String cachePath;
  // 1 MB and an odd tail, so range arithmetic cannot pass by accident.
  final body = _pattern(1024 * 1024 + 321);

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
    upstream = _Upstream(body);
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

      final got = await _get(local);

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
      await _get(local);
      await _eventually(() => File(cachePath).existsSync());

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
        final got = await _get(local, range: entry.key);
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
      final head = await _get(local, range: 'bytes=0-1999');
      expect(head.status, 206);
      expect(head.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 0-1999/${body.length}');
      expect(head.bytes, body.sublist(0, 2000));

      upstream.gate!.complete();
    });

    test('a range past the end is a 416 with the length', () async {
      final local = await register();
      await _get(local);
      await _eventually(() => File(cachePath).existsSync());

      final got = await _get(local, range: 'bytes=${body.length}-');

      expect(got.status, 416);
      expect(got.headers.value(HttpHeaders.contentRangeHeader),
          'bytes */${body.length}');
    });

    test('an unknown token is a 404', () async {
      final local = await register();
      final bogus = local.replace(pathSegments: ['s', 'nope']);

      expect((await _get(bogus)).status, 404);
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
      final first = await _get(local, range: 'bytes=0-9');
      expect(first.status, 206);

      final from = 700 * 1024;
      final got = await _get(local, range: 'bytes=$from-${from + 4999}');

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
      await _eventually(() => File(cachePath).existsSync());
    });

    test('two registrations of one cache file share a single download',
        () async {
      upstream.holdAfter = 100 * 1024;
      upstream.gate = Completer<void>();
      final a = await register();
      final b = await register();
      expect(a.path, isNot(b.path));

      final ra = _get(a);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final rb = _get(b);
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

      await _get(local);

      await _eventually(() => File(cachePath).existsSync());
      expect(File(cachePath).lengthSync(), body.length);
      expect(File(cachePath).readAsBytesSync(), body);
      expect(File('$cachePath.part').existsSync(), isFalse);
    });

    test('a truncated upstream never produces the final file', () async {
      upstream.truncateAt = 300 * 1024;
      final local = await register();

      Object? error;
      try {
        final got = await _get(local);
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

      final got = await _get(local);

      expect(got.status, greaterThanOrEqualTo(500));
      expect(File(cachePath).existsSync(), isFalse);
    });

    test('a finished cache is served from disk with ranges, without upstream',
        () async {
      File(cachePath).writeAsBytesSync(body);
      File('$cachePath.mime').writeAsStringSync('audio/mp4');
      final local = await register();

      final got = await _get(local, range: 'bytes=1000-1999');

      expect(got.status, 206);
      expect(got.bytes, body.sublist(1000, 2000));
      expect(got.headers.contentType.toString(), 'audio/mp4');
      expect(upstream.ranges, isEmpty);
    });

    test('an upstream that has no range support is served whole with a 200',
        () async {
      upstream.supportRange = false;
      final local = await register();

      final got = await _get(local, range: 'bytes=5000-');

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

      await _get(local);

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
      await _get(local, range: 'bytes=0-9');

      await _get(local, range: 'bytes=800000-800099');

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

      final got = await _get(uri!, range: 'bytes=2000-2999');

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

      final got = await _get(uri!);

      expect(got.status, 200);
      expect(got.bytes, body);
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

      expect((await _get(gone)).status, 404);
      expect(proxy.upstreamOf(gone), isNull);
      expect((await _get(kept, range: 'bytes=0-9')).status, 206);
      expect((await _get(fresh, range: 'bytes=0-9')).status, 206,
          reason:
              'the newest registration is protected: it may not be installed yet');
    });

    test('an unregistered song that is mid-download still finishes its cache',
        () async {
      upstream.holdAfter = 100 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();
      await _get(local, range: 'bytes=0-9');

      proxy.prune(inUse: const [], keepRecent: 0);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      upstream.gate!.complete();

      // The same policy as LockCachingAudioSource, which nothing ever cancelled:
      // a started download runs to the end, so the song can be replayed offline.
      await _eventually(() => File(cachePath).existsSync());
      expect(File(cachePath).readAsBytesSync(), body);
    });

    test('dispose stops serving and removes an unfinished part file', () async {
      upstream.holdAfter = 100 * 1024;
      upstream.gate = Completer<void>();
      final local = await register();
      await _get(local, range: 'bytes=0-9');
      await _eventually(() => File('$cachePath.part').existsSync());

      await proxy.dispose();

      expect(File('$cachePath.part').existsSync(), isFalse);
      expect(File(cachePath).existsSync(), isFalse);
      Object? error;
      try {
        await _get(local);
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
