import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/beat_model_store.dart';

/// HOW THE BEAT THIS! MODEL GETS ONTO THE PHONE (AM3).
///
/// Files here are small stand-ins with real SHA-256 sums; the fetcher is a fake that records what
/// it was asked for. What is pinned: the rules that gate the start, the resume offset, the size
/// and hash checks and what a failure deletes, the backoff, one download at a time. The real
/// HTTP transfer (Range, a server that ignores it) is tested against a local server below.

Uint8List _bytes(int n, int seed) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) (i * 31 + seed) & 0xff]);

BeatModelFile _spec(String name, Uint8List data) =>
    BeatModelFile(name, data.length, sha256.convert(data).toString());

class _Rig {
  _Rig({
    this.wanted = true,
    this.network = true,
    this.severe = false,
    Duration minInterval = Duration.zero,
  }) {
    dir = Directory.systemTemp.createTempSync('beatmodel');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    store = BeatModelStore(
      directory: () async => dir,
      files: [_spec('a.onnx', a), _spec('b.onnx', b)],
      minInterval: minInterval,
      rules: BeatModelRules(
        wanted: () => wanted,
        networkOk: () async {
          networkAsked++;
          return network;
        },
        thermalSevere: () async => severe,
      ),
      now: () => clock,
      backoff: (n) => Duration(minutes: 5 * n),
      fetch: (url, part, {required from}) async {
        calls.add((url.pathSegments.last, from));
        if (gate != null) await gate!.future;
        final data = url.pathSegments.last == 'a.onnx' ? a : b;
        final err = failWith[url.pathSegments.last];
        if (err != null) {
          // Writes part of it, then dies, as a dropped connection does.
          final cut = from + (data.length - from) ~/ 2;
          final sink = part.openWrite(mode: from == 0 ? FileMode.write : FileMode.append);
          sink.add(data.sublist(from, cut));
          await sink.close();
          throw err;
        }
        final body = corrupt.contains(url.pathSegments.last)
            ? Uint8List.fromList([for (final v in data) v ^ 1])
            : data;
        final out = tooLong.contains(url.pathSegments.last)
            ? Uint8List.fromList([...body, 1, 2, 3])
            : body;
        final sink = part.openWrite(mode: from == 0 ? FileMode.write : FileMode.append);
        sink.add(out.sublist(from));
        await sink.close();
      },
    );
  }

  final Uint8List a = _bytes(5000, 1);
  final Uint8List b = _bytes(9000, 2);
  bool wanted;
  bool network;
  bool severe;
  int networkAsked = 0;
  late final Directory dir;
  late final BeatModelStore store;
  DateTime clock = DateTime(2026, 11, 24, 12);
  final List<(String, int)> calls = [];
  final Map<String, Object> failWith = {};
  final Set<String> corrupt = {};
  final Set<String> tooLong = {};
  Completer<void>? gate;

  File file(String name) => File('${dir.path}/$name');
}

void main() {
  group('the model table', () {
    test('is pinned: full commit sha, the sizes and sums of the two files', () {
      expect(BeatModelSpec.revision, matches(RegExp(r'^[0-9a-f]{40}$')));
      expect(BeatModelSpec.logmel.bytes, 4468830);
      expect(BeatModelSpec.logmel.sha256,
          'f5afa499f5a42b05ea89a214561170cd4b76f92d67d3227f7c9833e8d79bbb43');
      expect(BeatModelSpec.models['small0']!.bytes, 10555642);
      expect(BeatModelSpec.models['small0']!.sha256,
          '53fda6e96afae7f44d898fa5f020272eda967a92839306bf7a3d0898fb8a0d9a');
      expect(BeatModelSpec.models['final0']!.bytes, 83162700);
      expect(BeatModelSpec.models['final0']!.sha256,
          'a7e2c68b27f9db6a73416017f784ea8551a01373f4955a98db018827760c4a14');
      for (final f in [BeatModelSpec.logmel, ...BeatModelSpec.models.values]) {
        expect(f.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      }
    });

    test('small0 first: 15 MB, the network id is one constant', () {
      expect(BeatModelSpec.modelId, 'small0');
      expect(BeatModelSpec.files.map((f) => f.name), ['logmel.onnx', 'beat_this_small0.onnx']);
      expect(BeatModelSpec.totalBytes, 4468830 + 10555642);
      expect(BeatModelSpec.totalBytes, lessThan(16 * 1024 * 1024));
    });

    test('URLs name the pinned revision', () {
      final u = BeatModelSpec.urlOf(BeatModelSpec.beat);
      expect(u.toString(),
          'https://huggingface.co/nilsbc/beat-this-onnx/resolve/${BeatModelSpec.revision}/beat_this_small0.onnx');
    });
  });

  group('rules gate the start', () {
    test('AutoMix not chosen: nothing is fetched', () async {
      final r = _Rig(wanted: false);
      await r.store.ensure();
      expect(r.calls, isEmpty);
      expect(r.store.state.value.phase, BeatModelPhase.missing);
      expect(r.store.state.value.why, 'off');
    });

    test('offline, low data, or mobile data not allowed (the network rule says no): nothing is fetched', () async {
      final r = _Rig(network: false);
      await r.store.ensure();
      expect(r.calls, isEmpty);
      expect(r.store.state.value.why, 'network');
      expect(r.store.isReady, isFalse);
    });

    test('a phone at THERMAL_STATUS_SEVERE: nothing is fetched', () async {
      final r = _Rig(severe: true);
      await r.store.ensure();
      expect(r.calls, isEmpty);
      expect(r.store.state.value.why, 'thermal');
    });

    test('when the rules turn to yes, the next ensure() fetches', () async {
      final r = _Rig(network: false);
      await r.store.ensure();
      r.network = true;
      await r.store.ensure();
      expect(r.calls.map((c) => c.$1), ['a.onnx', 'b.onnx']);
      expect(r.store.isReady, isTrue);
    });
  });

  group('asking on every tick', () {
    test('is one check per interval; force asks now; a ready model is one comparison', () async {
      final r = _Rig(network: false, minInterval: const Duration(seconds: 15));
      await r.store.ensure();
      await r.store.ensure();
      await r.store.ensure();
      expect(r.networkAsked, 1);

      r.network = true;
      await r.store.ensure();
      expect(r.calls, isEmpty, reason: 'still inside the interval');

      await r.store.ensure(force: true);
      expect(r.store.isReady, isTrue);
      expect(r.networkAsked, 2);

      await r.store.ensure();
      await r.store.ensure(force: true);
      expect(r.networkAsked, 2, reason: 'ready: nothing is asked at all');
    });

    test('after the interval it checks again', () async {
      final r = _Rig(network: false, minInterval: const Duration(seconds: 15));
      await r.store.ensure();
      r.network = true;
      r.clock = r.clock.add(const Duration(seconds: 16));
      await r.store.ensure();
      expect(r.store.isReady, isTrue);
    });
  });

  group('the download', () {
    test('fetches both files in order, verifies them, and is ready', () async {
      final r = _Rig();
      await r.store.ensure();
      expect(r.calls, [('a.onnx', 0), ('b.onnx', 0)]);
      expect(r.store.isReady, isTrue);
      expect(r.store.modelDirectory, r.dir.path);
      expect(r.file('a.onnx').readAsBytesSync(), r.a);
      expect(r.file('b.onnx').readAsBytesSync(), r.b);
      expect(r.file('a.onnx.part').existsSync(), isFalse, reason: 'renamed, not copied');
      expect(r.store.state.value.progress, 1.0);
    });

    test('when it is there already nothing is fetched', () async {
      final r = _Rig();
      r.file('a.onnx').writeAsBytesSync(r.a);
      r.file('b.onnx').writeAsBytesSync(r.b);
      await r.store.ensure();
      expect(r.calls, isEmpty);
      expect(r.store.isReady, isTrue);
    });

    test('init() finds a whole model on disk; a partial one is not ready', () async {
      final r = _Rig();
      r.file('a.onnx').writeAsBytesSync(r.a);
      await r.store.init();
      expect(r.store.isReady, isFalse);
      r.file('b.onnx').writeAsBytesSync(r.b);
      await r.store.init();
      expect(r.store.isReady, isTrue);
      expect(r.store.modelDirectory, isNotNull);
    });

    test('a file of the wrong size is not a model', () async {
      final r = _Rig();
      r.file('a.onnx').writeAsBytesSync(r.a);
      r.file('b.onnx').writeAsBytesSync(r.b.sublist(0, 100));
      await r.store.init();
      expect(r.store.isReady, isFalse);
    });

    test('RESUME: a partial file is continued from its size, not started again', () async {
      final r = _Rig();
      r.file('a.onnx.part').writeAsBytesSync(r.a.sublist(0, 1234));
      await r.store.ensure();
      expect(r.calls.first, ('a.onnx', 1234));
      expect(r.file('a.onnx').readAsBytesSync(), r.a, reason: 'the join is seamless');
      expect(r.store.isReady, isTrue);
    });

    test('a part that is already whole is checked, not fetched', () async {
      final r = _Rig();
      r.file('a.onnx.part').writeAsBytesSync(r.a);
      await r.store.ensure();
      expect(r.calls.map((c) => c.$1), ['b.onnx']);
      expect(r.store.isReady, isTrue);
    });

    test('a part longer than the file is thrown away and started again', () async {
      final r = _Rig();
      r.file('a.onnx.part').writeAsBytesSync(Uint8List(7000));
      await r.store.ensure();
      expect(r.calls.first, ('a.onnx', 0));
      expect(r.store.isReady, isTrue);
    });

    test('the connection drops half way: the part is kept, and the next try resumes', () async {
      final r = _Rig();
      r.failWith['a.onnx'] = const SocketException('reset');
      await r.store.ensure();
      expect(r.store.state.value.phase, BeatModelPhase.failed);
      final kept = r.file('a.onnx.part').lengthSync();
      expect(kept, greaterThan(0));
      expect(kept, lessThan(r.a.length));

      r.failWith.clear();
      r.clock = r.clock.add(const Duration(minutes: 6));
      await r.store.ensure();
      expect(r.calls.last.$1, 'b.onnx');
      expect(r.calls.where((c) => c.$1 == 'a.onnx').last, ('a.onnx', kept));
      expect(r.store.isReady, isTrue);
      expect(r.file('a.onnx').readAsBytesSync(), r.a);
    });
  });

  group('a download that is not right is deleted', () {
    test('HASH MISMATCH: the file is deleted, nothing is installed, and it fails', () async {
      final r = _Rig();
      r.corrupt.add('b.onnx');
      await r.store.ensure();
      expect(r.store.isReady, isFalse);
      expect(r.store.state.value.phase, BeatModelPhase.failed);
      expect(r.file('b.onnx').existsSync(), isFalse);
      expect(r.file('b.onnx.part').existsSync(), isFalse, reason: 'a bad part is not resumed');
      expect(r.file('a.onnx').existsSync(), isTrue, reason: 'the good file stays');
    });

    test('more bytes than the file has: deleted', () async {
      final r = _Rig();
      r.tooLong.add('a.onnx');
      await r.store.ensure();
      expect(r.store.isReady, isFalse);
      expect(r.file('a.onnx').existsSync(), isFalse);
      expect(r.file('a.onnx.part').existsSync(), isFalse);
    });

    test('RETRY WITH BACKOFF: not before the delay, then once the file is right it installs', () async {
      final r = _Rig();
      r.corrupt.add('b.onnx');
      await r.store.ensure();
      final first = r.calls.length;

      r.clock = r.clock.add(const Duration(minutes: 4));
      await r.store.ensure();
      expect(r.calls.length, first, reason: 'still inside the 5 minutes');
      expect(r.store.state.value.why, 'retry');

      r.corrupt.clear();
      r.clock = r.clock.add(const Duration(minutes: 2));
      await r.store.ensure();
      expect(r.calls.length, greaterThan(first));
      expect(r.store.isReady, isTrue);
    });

    test('each failure waits longer', () async {
      final r = _Rig();
      r.corrupt.add('a.onnx');
      await r.store.ensure(); // fails: wait 5 min
      r.clock = r.clock.add(const Duration(minutes: 6));
      await r.store.ensure(); // fails again: wait 10 min
      final n = r.calls.length;
      r.clock = r.clock.add(const Duration(minutes: 6));
      await r.store.ensure();
      expect(r.calls.length, n, reason: '6 minutes is inside the second wait');
      r.clock = r.clock.add(const Duration(minutes: 5));
      await r.store.ensure();
      expect(r.calls.length, greaterThan(n));
    });

    test('the default backoff: 5 min, 15, 45, then up to 6 h', () {
      expect(BeatModelStore.defaultBackoff(1), const Duration(minutes: 5));
      expect(BeatModelStore.defaultBackoff(2), const Duration(minutes: 15));
      expect(BeatModelStore.defaultBackoff(3), const Duration(minutes: 45));
      expect(BeatModelStore.defaultBackoff(9), const Duration(hours: 6));
      expect(BeatModelStore.defaultBackoff(99), const Duration(hours: 6));
    });

    test('files the native side cannot load are deleted and wait before the next fetch', () async {
      final r = _Rig();
      await r.store.ensure();
      expect(r.store.isReady, isTrue);
      await r.store.markCorrupt();
      expect(r.store.isReady, isFalse);
      expect(r.file('a.onnx').existsSync(), isFalse);
      expect(r.file('b.onnx').existsSync(), isFalse);
      final n = r.calls.length;
      await r.store.ensure();
      expect(r.calls.length, n, reason: 'inside the backoff');
      r.clock = r.clock.add(const Duration(minutes: 6));
      await r.store.ensure();
      expect(r.store.isReady, isTrue);
    });
  });

  test('ONE DOWNLOAD AT A TIME: a second ensure() joins the first', () async {
    final r = _Rig();
    r.gate = Completer<void>();
    final one = r.store.ensure();
    final two = r.store.ensure();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(r.calls.length, 1, reason: 'only a.onnx is in flight, once');
    r.gate!.complete();
    await Future.wait([one, two]);
    expect(r.calls.map((c) => c.$1), ['a.onnx', 'b.onnx']);
    expect(r.store.isReady, isTrue);
  });

  test('state tells the settings row what is going on', () async {
    final r = _Rig();
    final seen = <BeatModelPhase>[];
    r.store.state.addListener(() => seen.add(r.store.state.value.phase));
    await r.store.ensure();
    expect(seen, containsAllInOrder([BeatModelPhase.downloading, BeatModelPhase.ready]));
  });

  group('the real HTTP transfer (a local server)', () {
    late HttpServer server;
    late Directory dir;
    final data = _bytes(300000, 9);
    var ranges = <String?>[];
    var honourRange = true;
    var status = 200;

    setUp(() async {
      ranges = [];
      honourRange = true;
      status = 200;
      dir = Directory.systemTemp.createTempSync('beatmodel-http');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        ranges.add(req.headers.value(HttpHeaders.rangeHeader));
        if (status != 200) {
          req.response.statusCode = status;
          await req.response.close();
          return;
        }
        final range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null && honourRange) {
          final from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
          if (from >= data.length) {
            req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.partialContent;
          req.response.add(data.sublist(from));
        } else {
          req.response.add(data);
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      dir.deleteSync(recursive: true);
    });

    Uri url() => Uri.parse('http://127.0.0.1:${server.port}/f.onnx');

    test('from 0 it asks for no range and writes the file', () async {
      final part = File('${dir.path}/f.part');
      await BeatModelStore.httpFetch(url(), part, from: 0);
      expect(part.readAsBytesSync(), data);
      expect(ranges.single, isNull);
    });

    test('RESUME: it asks for bytes=N- and appends what comes back', () async {
      final part = File('${dir.path}/f.part')..writeAsBytesSync(data.sublist(0, 100000));
      await BeatModelStore.httpFetch(url(), part, from: 100000);
      expect(ranges.single, 'bytes=100000-');
      expect(part.readAsBytesSync(), data);
    });

    test('a server that ignores the range sends everything: the part starts again', () async {
      honourRange = false;
      final part = File('${dir.path}/f.part')..writeAsBytesSync(data.sublist(0, 100000));
      await BeatModelStore.httpFetch(url(), part, from: 100000);
      expect(part.readAsBytesSync(), data, reason: 'not 100000 bytes of it twice');
    });

    test('416 on a part that is already whole is not an error', () async {
      final part = File('${dir.path}/f.part')..writeAsBytesSync(data);
      await BeatModelStore.httpFetch(url(), part, from: data.length);
      expect(part.readAsBytesSync(), data);
    });

    test('an HTTP error is an error, and leaves the part alone', () async {
      status = 404;
      final part = File('${dir.path}/f.part')..writeAsBytesSync(data.sublist(0, 10));
      await expectLater(BeatModelStore.httpFetch(url(), part, from: 10), throwsA(isA<HttpException>()));
      expect(part.lengthSync(), 10);
    });

    test('sha256InBackground agrees with crypto', () async {
      final f = File('${dir.path}/h')..writeAsBytesSync(data);
      expect(await BeatModelStore.sha256InBackground(f), sha256.convert(data).toString());
    });

    test('the whole path: a store with the real fetcher installs a model from the server', () async {
      final spec = BeatModelFile('f.onnx', data.length, sha256.convert(data).toString());
      final out = Directory('${dir.path}/models');
      final store = BeatModelStore(
        directory: () async => out,
        files: [spec],
        rules: BeatModelRules(
            wanted: () => true, networkOk: () async => true, thermalSevere: () async => false),
        fetch: (u, part, {required from}) =>
            BeatModelStore.httpFetch(url(), part, from: from),
      );
      File('${out.path}/f.onnx.part')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data.sublist(0, 4096));
      await store.ensure();
      expect(store.isReady, isTrue);
      expect(ranges.single, 'bytes=4096-');
      expect(File('${out.path}/f.onnx').readAsBytesSync(), data);
    });
  });
}
