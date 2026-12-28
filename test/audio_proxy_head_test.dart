import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/audio_proxy/audio_proxy_server.dart';
import 'package:music_streaming_app/services/audio_proxy/isolate_audio_proxy.dart';

import 'support/audio_upstream.dart';

/// AM4-A R1: the native mixer needs the incoming song's HEAD (cue + overlap + margin, at most 45 s),
/// not the whole file. The proxy fetches it with HTTP Range into `<cache>.head` and never lets it
/// pass for the song.
void main() {
  late Directory dir;
  late AudioUpstream upstream;
  late IsolateAudioProxy proxy;
  late String cachePath;
  // 2 MB over 100 s: 20 KB/s. 45 s of it is ~0.9 MB, 4 chunks of 256 KB, and an odd tail.
  final body = patternBytes(2 * 1024 * 1024 + 123);
  const durationMs = 100000;

  Future<void> register() async {
    final uri = await proxy.register(
      url: upstream.url.toString(),
      headers: const {'User-Agent': 'MineTest/1'},
      cachePath: cachePath,
    );
    expect(uri, isNotNull, reason: 'the proxy isolate must come up');
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('audio_proxy_head');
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
      // Disposable.
    }
  });

  group('headBytesFor', () {
    test('the song\'s mean rate times the wanted time, with margin, a variable-rate allowance and the header',
        () {
      // 20 bytes/ms. (45 000 + 1 500) * 20 * 1.15 + 64 KiB.
      final n = headBytesFor(total: 2000000, durationMs: 100000, wantMs: 45000);
      expect(n, (46500 * 20 * 1.15).ceil() + 64 * 1024);
    });

    test('never more than the song, never less than one chunk', () {
      expect(headBytesFor(total: 300000, durationMs: 100000, wantMs: 90000), 300000);
      expect(headBytesFor(total: 100000, durationMs: 100000, wantMs: 1000), 100000);
      expect(headBytesFor(total: 10000000, durationMs: 100000, wantMs: 100), 256 * 1024);
    });

    test('an unknown duration is taken to run at 32 KB/s', () {
      expect(headBytesFor(total: 50000000, durationMs: 0, wantMs: 10000),
          ((11500) * 32.0 * 1.15).ceil() + 64 * 1024);
    });
  });

  group('headConnectionsFor', () {
    test('a fast host is asked on one connection, a pacing host on four', () {
      // The song runs at 20 bytes/ms; 256 KB in 100 ms is 2621 bytes/ms: far over twice real time.
      expect(headConnectionsFor(firstBytes: 262144, firstMs: 100, total: 2000000, durationMs: 100000), 1);
      // 256 KB in 9 s is 29 bytes/ms: under twice real time (40): the host paces.
      expect(headConnectionsFor(firstBytes: 262144, firstMs: 9000, total: 2000000, durationMs: 100000), 4);
      // Exactly twice real time is fast enough.
      expect(headConnectionsFor(firstBytes: 4000, firstMs: 100, total: 2000000, durationMs: 100000), 1);
      expect(headConnectionsFor(firstBytes: 3900, firstMs: 100, total: 2000000, durationMs: 100000), 4);
    });
  });

  group('fetchHead', () {
    test('the head is a ranged prefix of the song, in its own file, and never the cache file', () async {
      await register();

      final r = await proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs);

      expect(r.outcome, HeadOutcome.done);
      expect(r.ranged, isTrue);
      expect(r.total, body.length);
      final want = headBytesFor(total: body.length, durationMs: durationMs, wantMs: 45000);
      expect(r.bytes, want);
      expect(r.chunks, (want + 256 * 1024 - 1) ~/ (256 * 1024));
      expect(r.ttfbMs, greaterThanOrEqualTo(0));

      final head = File('$cachePath.head');
      expect(head.existsSync(), isTrue);
      expect(head.readAsBytesSync(), body.sublist(0, want), reason: 'bytes 0..N, in order');
      expect(File(cachePath).existsSync(), isFalse, reason: 'a head file is never the song\'s cache file');
      expect(File('$cachePath.head.tmp').existsSync(), isFalse);

      expect(upstream.ranges.first, 'bytes=0-${256 * 1024 - 1}', reason: 'the first chunk comes first');
      expect(upstream.ranges, everyElement(isNotNull), reason: 'every request was ranged: no whole-song GET');
      final got = upstream.ranges.whereType<String>().toSet();
      expect(got.length, r.chunks, reason: 'one request per chunk');
    });

    test('two lengths of one head asked at once are both fetched', () async {
      await register();

      final runs = await Future.wait([
        proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs),
        proxy.fetchHead(cachePath, wantMs: 30000, durationMs: durationMs),
      ]);

      expect(runs.map((r) => r.outcome), everyElement(HeadOutcome.done));
      final head = File('$cachePath.head').readAsBytesSync();
      expect(head, body.sublist(0, head.length), reason: 'not two writes mixed');
      expect(head.length, anyOf(runs[0].bytes, runs[1].bytes));
    });

    test('a host that ignores Range is reported, and no head file is made', () async {
      upstream.supportRange = false;
      await register();

      final r = await proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs);

      expect(r.outcome, HeadOutcome.noRange);
      expect(File('$cachePath.head').existsSync(), isFalse);
    });

    test('a song the proxy has no registration for is unregistered', () async {
      final r = await proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs);
      expect(r.outcome, HeadOutcome.unregistered);
    });

    test('a failing host is a failure, not an exception, and leaves no file', () async {
      upstream.failWith = 403;
      await register();

      final r = await proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs);

      expect(r.outcome, HeadOutcome.failed);
      expect(File('$cachePath.head').existsSync(), isFalse);
    });

    test('a song that is already whole is not fetched again', () async {
      await register();
      File(cachePath).writeAsBytesSync(body);

      final r = await proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs);

      expect(r.outcome, HeadOutcome.whole);
      expect(upstream.ranges, isEmpty);
    });

    test('the same head asked twice is fetched once', () async {
      await register();
      final a = proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs);
      final b = proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs);
      final ra = await a;
      final rb = await b;
      expect(ra.outcome, HeadOutcome.done);
      expect(rb.outcome, HeadOutcome.done);
      final first = upstream.ranges.length;
      final again = await proxy.fetchHead(cachePath, wantMs: 45000, durationMs: durationMs);
      expect(again.outcome, HeadOutcome.done);
      expect(upstream.ranges.length, first, reason: 'a finished head is reused');
    });

    test('a short song is its own head, in one chunk', () async {
      final small = patternBytes(100 * 1024);
      await upstream.stop();
      upstream = AudioUpstream(small);
      await upstream.start();
      await register();

      final r = await proxy.fetchHead(cachePath, wantMs: 45000, durationMs: 30000);

      expect(r.outcome, HeadOutcome.done);
      expect(r.bytes, small.length);
      expect(r.chunks, 1);
      expect(File('$cachePath.head').readAsBytesSync(), small);
    });
  });
}
