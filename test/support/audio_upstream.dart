import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// A local stand-in for the audio host, for the byte proxy's tests.

/// An upstream audio server: Range support, a hold-back gate to throttle it,
/// and a truncation mode. It records what the proxy sent it.
class AudioUpstream {
  AudioUpstream(this.body);

  final Uint8List body;
  late HttpServer _server;
  final List<HttpHeaders> seen = [];
  final List<String?> ranges = [];
  bool supportRange = true;

  /// An unranged response sends this many bytes, then waits for [gate].
  int? holdAfter;

  /// A pause after every 16 KB slice of an unranged response: a slow host.
  Duration? sliceDelay;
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
        if (sliceDelay != null) await Future<void>.delayed(sliceDelay!);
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

class GotBytes {
  GotBytes(this.status, this.headers, this.bytes);
  final int status;
  final HttpHeaders headers;
  final Uint8List bytes;
}

Future<GotBytes> getBytes(Uri url, {String? range}) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(url);
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final res = await req.close();
    final out = BytesBuilder(copy: false);
    await for (final chunk in res) {
      out.add(chunk);
    }
    return GotBytes(res.statusCode, res.headers, out.takeBytes());
  } finally {
    client.close(force: true);
  }
}

Uint8List patternBytes(int n) {
  final r = Random(11);
  return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
}

Future<void> eventually(bool Function() ok,
    {Duration timeout = const Duration(seconds: 10)}) async {
  final end = DateTime.now().add(timeout);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('condition not met in $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
