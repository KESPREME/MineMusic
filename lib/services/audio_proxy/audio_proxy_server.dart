import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// How a prefetch ended: the song is whole on disk, nothing was registered under that cache path
/// (never registered, or the registration was pruned and its cache forgotten), the download
/// failed (upstream error, a short song, the server closed), or there is no proxy to ask.
enum PrefetchOutcome { done, unregistered, failed, unavailable }

/// How a head fetch ended. [done]: `<cachePath>.head` holds the first bytes of the song. [whole]: the song's
/// complete cache file already exists (nothing was fetched). [noRange]: the host ignores Range, so a
/// prefix cannot be fetched on its own; the caller falls back to the whole file. [unregistered],
/// [failed] and [unavailable] are as for [PrefetchOutcome].
enum HeadOutcome { done, whole, noRange, unregistered, failed, unavailable }

/// What a head fetch did, in plain values (it crosses the isolate boundary as a list).
class HeadFetch {
  const HeadFetch(
    this.outcome, {
    this.bytes = 0,
    this.total = 0,
    this.ms = 0,
    this.ttfbMs = -1,
    this.chunks = 0,
    this.ranged = false,
  });

  final HeadOutcome outcome;

  /// Bytes in the head file (a prefix of the song starting at byte 0).
  final int bytes;

  /// The song's whole length, 0 when the host did not say.
  final int total;

  /// Wall time of the fetch, ms, and the wait for the first response's headers.
  final int ms;
  final int ttfbMs;
  final int chunks;
  final bool ranged;

  /// Average speed of the fetch, kilobits per second.
  int get kbps => ms <= 0 ? 0 : (bytes * 8 / ms).round();

  List<Object> toList() => <Object>[outcome.index, bytes, total, ms, ttfbMs, chunks, ranged];

  static HeadFetch fromList(Object? raw) {
    if (raw is! List || raw.length != 7 || raw[0] is! int) return const HeadFetch(HeadOutcome.failed);
    final i = raw[0] as int;
    return HeadFetch(
      i >= 0 && i < HeadOutcome.values.length ? HeadOutcome.values[i] : HeadOutcome.failed,
      bytes: raw[1] as int,
      total: raw[2] as int,
      ms: raw[3] as int,
      ttfbMs: raw[4] as int,
      chunks: raw[5] as int,
      ranged: raw[6] as bool,
    );
  }
}

/// How many connections the rest of a head is fetched on: one when the first chunk ([firstBytes] in [firstMs],
/// request and wait included) arrived at twice the song's own bit rate or better (the host is not pacing
/// the connection), else [max] at once.
int headConnectionsFor({
  required int firstBytes,
  required int firstMs,
  required int total,
  required int durationMs,
  int max = 4,
}) {
  final realtimePerMs = durationMs > 0 ? total / durationMs : 32.0;
  final measuredPerMs = firstBytes / (firstMs < 1 ? 1 : firstMs);
  return measuredPerMs >= 2 * realtimePerMs ? 1 : max;
}

/// How many bytes of a song of [total] bytes and [durationMs] cover its first [wantMs] (plus [marginMs]):
/// the song's mean bit rate times that, 15 % more for a variable rate, and [overheadBytes] for the
/// container's own header and index at the front (the init and index ranges of a streamed adaptive
/// format sit right there). At least [minBytes], never more than [total]. A song of unknown duration
/// is taken to run at 32 KB/s (256 kbit/s), more than any stream the app plays.
int headBytesFor({
  required int total,
  required int durationMs,
  required int wantMs,
  int marginMs = 1500,
  int overheadBytes = 64 * 1024,
  int minBytes = 256 * 1024,
}) {
  final perMs = durationMs > 0 ? total / durationMs : 32.0;
  final bytes = ((wantMs + marginMs) * perMs * 1.15).ceil() + overheadBytes;
  final cap = total > 0 ? total : bytes;
  return min(cap, max(minBytes, bytes));
}

/// The HTTP server that sits between ExoPlayer and the stream host, and the
/// disk cache it fills on the way. It runs inside the proxy isolate (see
/// `isolate_audio_proxy.dart`) and is plain `dart:io`, so nothing here may
/// touch Flutter or a platform channel.
///
/// What it takes over from `LockCachingAudioSource`, and what it keeps:
///  * A song with a cache path is downloaded once, whole, into `<path>.part`
///    and renamed to `<path>` only when the byte count matches, so every other
///    reader of that cache (the player, downloads, analysis) sees what it saw
///    before. A truncated download never gets the final name.
///  * A reader is served from the part file as it grows. A read that starts
///    beyond what has arrived gets its own ranged request upstream and is not
///    cached, as before.
///  * A started download runs to the end even if its player entry is gone, as
///    `LockCachingAudioSource` did, so the song can be replayed offline.
///  * Without a cache path the proxy forwards each GET (with its Range) and
///    writes nothing.
class AudioProxyServer {
  AudioProxyServer({this.stallTimeout = const Duration(seconds: 30)});

  /// No answer, or no byte of one, for this long ends an upstream request. A
  /// socket can go quiet without ever closing, and a download stuck like that
  /// was followed by every later request for the same song.
  final Duration stallTimeout;

  late final HttpServer _http;
  late final HttpClient _client;
  final Map<String, _Source> _sources = {};
  final Map<String, _Cache> _caches = {};
  final Set<_Download> _running = {};
  bool _closed = false;

  /// Binds to loopback on a free port and starts serving. Returns the port.
  Future<int> start() async {
    _client = HttpClient()
      // Audio does not compress, and unwrapping TLS plus gzip is work for
      // nothing. Without this the client also adds `Accept-Encoding: gzip`.
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 15);
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
      ..autoCompress = false;
    _http.listen(
      (request) => unawaited(_handle(request)),
      onError: (Object e) {
        if (kDebugMode) debugPrint('AudioProxy: accept failed: $e');
      },
    );
    return _http.port;
  }

  /// Makes `/s/[token]` serve [url]. With [cachePath] the song is cached there.
  void register(
    String token,
    String url,
    Map<String, String> headers,
    String? cachePath,
  ) {
    if (_closed) return;
    _Cache? cache;
    if (cachePath != null) {
      cache =
          _caches.putIfAbsent(cachePath, () => _Cache(cachePath, url, headers));
      cache.refs++;
      // A fresh registration carries a fresh signed URL. Whatever is running
      // already holds its own; what starts next (after that one dies on a
      // stale URL, say) must use this one.
      cache.url = url;
      cache.headers = headers;
    }
    _sources[token] = _Source(url, headers, cache);
  }

  /// Downloads the song registered with [cachePath] now, with nobody reading it,
  /// and answers when it is whole on disk (true) or could not be (false: not
  /// registered, the upstream failed, the server closed). The download is the
  /// one a player's request would have started, so a request that arrives
  /// meanwhile shares it, and one that arrives after is served from the file.
  Future<bool> prefetch(String cachePath) async =>
      await prefetchOutcome(cachePath) == PrefetchOutcome.done;

  /// [prefetch], saying why it did not finish.
  Future<PrefetchOutcome> prefetchOutcome(String cachePath) async {
    if (_closed) return PrefetchOutcome.failed;
    final cache = _caches[cachePath];
    if (cache == null) return PrefetchOutcome.unregistered;
    if (await cache.finalFile.exists()) return PrefetchOutcome.done;
    final download = cache.download ?? _startDownload(cache);
    await download.finished.future;
    return download.done ? PrefetchOutcome.done : PrefetchOutcome.failed;
  }

  /// Fetches the first bytes of the song registered with [cachePath], enough to cover its first [wantMs]
  /// (see [headBytesFor]), into `<cachePath>.head`, with HTTP Range requests: a first chunk that also
  /// tells the song's length and whether the host can do ranges at all, then the rest in [chunkBytes]
  /// pieces, [connections] at a time when the first chunk came in under twice the song's own bit rate
  /// (a host that paces a connection), one at a time when it is fast.
  ///
  /// The head file is never a cache file: it has its own name and a prefix of the song in it, so
  /// nothing that reads `<cachePath>` (the player, downloads, analysis) can mistake it for the song.
  /// Written under a temporary name and renamed once it holds every byte. The same song asked twice
  /// shares one fetch and a finished head is reused.
  Future<HeadFetch> fetchHead(
    String cachePath, {
    required int wantMs,
    required int durationMs,
    int chunkBytes = 256 * 1024,
    int connections = 4,
  }) async {
    if (_closed) return const HeadFetch(HeadOutcome.failed);
    final cache = _caches[cachePath];
    if (cache == null) return const HeadFetch(HeadOutcome.unregistered);
    if (await cache.finalFile.exists()) {
      return HeadFetch(HeadOutcome.whole, bytes: await cache.finalFile.length(), ranged: true);
    }
    final key = '$wantMs|$durationMs';
    // There is one head file, and one temporary name for it: another length waits for the fetch
    // in flight instead of writing over it.
    for (var running = cache.headRun; running != null; running = cache.headRun) {
      if (cache.headKey == key) return running;
      await running;
    }
    final memo = cache.head;
    // A finished head serves any request for as much of the song, or less.
    if (memo != null &&
        cache.headDurationMs == durationMs &&
        cache.headWantMs >= wantMs &&
        await cache.headFile.exists() &&
        await cache.headFile.length() == memo.bytes) {
      return memo;
    }
    final run = _fetchHead(cache, wantMs, durationMs, chunkBytes, connections);
    cache.headRun = run;
    cache.headKey = key;
    try {
      final result = await run;
      cache.head = result.outcome == HeadOutcome.done ? result : null;
      cache.headWantMs = wantMs;
      cache.headDurationMs = durationMs;
      return result;
    } finally {
      if (identical(cache.headRun, run)) cache.headRun = null;
    }
  }

  Future<HeadFetch> _fetchHead(
      _Cache cache, int wantMs, int durationMs, int chunkBytes, int connections) async {
    final clock = Stopwatch()..start();
    // One URL for the whole head: a newer one may be another format of the song.
    final url = cache.url;
    final headers = cache.headers;
    try {
      final first = await _getRange(url, headers, 0, chunkBytes - 1);
      if (first.status == HttpStatus.ok) {
        return HeadFetch(HeadOutcome.noRange, ms: clock.elapsedMilliseconds, ttfbMs: first.ttfbMs);
      }
      final total = first.total;
      if (first.status != HttpStatus.partialContent || total == null || total <= 0) {
        return HeadFetch(HeadOutcome.failed, ms: clock.elapsedMilliseconds, ttfbMs: first.ttfbMs);
      }
      final need = headBytesFor(total: total, durationMs: durationMs, wantMs: wantMs, minBytes: chunkBytes);
      final count = (need + chunkBytes - 1) ~/ chunkBytes;
      int start(int i) => i * chunkBytes;
      int endEx(int i) => min(need, (i + 1) * chunkBytes);
      if (first.bytes.length != min(chunkBytes, total)) {
        return HeadFetch(HeadOutcome.failed, ms: clock.elapsedMilliseconds, ttfbMs: first.ttfbMs);
      }
      final parts = List<Uint8List?>.filled(count, null);
      parts[0] = first.bytes;

      // Fast hosts need no help; one that paces a connection (googlevideo does, to about playback
      // speed, unless the ranges are small) gets several at once.
      final connectionsNow = headConnectionsFor(
          firstBytes: first.bytes.length,
          firstMs: clock.elapsedMilliseconds,
          total: total,
          durationMs: durationMs,
          max: connections);

      Object? failure;
      var next = 1;
      Future<void> worker() async {
        while (failure == null && !_closed) {
          final i = next++;
          if (i >= count) return;
          for (var attempt = 0;; attempt++) {
            try {
              final got = await _getRange(url, headers, start(i), endEx(i) - 1);
              if (got.status != HttpStatus.partialContent || got.bytes.length != endEx(i) - start(i)) {
                throw HttpException('range ${start(i)}-${endEx(i) - 1} answered ${got.status} '
                    'with ${got.bytes.length} bytes');
              }
              parts[i] = got.bytes;
              break;
            } on Object catch (e) {
              if (attempt >= 1) {
                failure ??= e;
                return;
              }
            }
          }
        }
      }

      await Future.wait(<Future<void>>[
        for (var w = 0; w < min(connectionsNow, max(1, count - 1)); w++) worker(),
      ]);
      if (failure != null || _closed) {
        return HeadFetch(HeadOutcome.failed,
            ms: clock.elapsedMilliseconds, ttfbMs: first.ttfbMs, chunks: count, ranged: true, total: total);
      }

      final bytes = BytesBuilder(copy: false);
      for (final p in parts) {
        bytes.add(p!);
      }
      final tmp = File('${cache.headFile.path}.tmp');
      await tmp.parent.create(recursive: true);
      await tmp.writeAsBytes(bytes.takeBytes(), flush: true);
      await _Cache._patiently(() async {
        await tmp.rename(cache.headFile.path);
      });
      return HeadFetch(HeadOutcome.done,
          bytes: need,
          total: total,
          ms: clock.elapsedMilliseconds,
          ttfbMs: first.ttfbMs,
          chunks: count,
          ranged: true);
    } on Object catch (e) {
      if (kDebugMode && !_closed) debugPrint('AudioProxy: head fetch failed: $e');
      return HeadFetch(HeadOutcome.failed, ms: clock.elapsedMilliseconds);
    }
  }

  /// One ranged GET of an upstream, whole body in memory (a chunk is a few hundred KB). A status
  /// other than 206 is reported, not thrown: 200 means the host ignores Range.
  Future<({int status, int? total, Uint8List bytes, int ttfbMs})> _getRange(
      String url, Map<String, String> headers, int from, int toInclusive) async {
    final clock = Stopwatch()..start();
    final res = await _open(url, headers, range: 'bytes=$from-$toInclusive', anyStatus: true);
    final ttfb = clock.elapsedMilliseconds;
    if (res.statusCode != HttpStatus.partialContent) {
      await res.listen(null).cancel(); // frees the connection (a 200 would send the whole song)
      return (status: res.statusCode, total: null, bytes: Uint8List(0), ttfbMs: ttfb);
    }
    final range = res.headers.value(HttpHeaders.contentRangeHeader);
    final total = range == null ? null : int.tryParse(range.split('/').last.trim());
    final out = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(stallTimeout)) {
      out.add(chunk);
    }
    return (status: res.statusCode, total: total, bytes: out.takeBytes(), ttfbMs: ttfb);
  }

  /// Stops serving [token] and hangs up on whoever is reading it. A download it
  /// started is left to finish (see the class comment).
  void unregister(String token) {
    final source = _sources.remove(token);
    if (source == null) return;
    for (final reader in List<_Reader>.of(source.readers)) {
      unawaited(_abort(reader));
    }
    final cache = source.cache;
    if (cache != null) {
      cache.refs--;
      _forgetIfIdle(cache);
    }
  }

  /// Stops everything. Downloads that did not finish lose their part file.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final source in _sources.values) {
      for (final reader in List<_Reader>.of(source.readers)) {
        unawaited(_abort(reader));
      }
    }
    _sources.clear();
    // Force-closing the client fails every upstream request at once; each
    // download then cleans up after itself.
    _client.close(force: true);
    await _http.close(force: true);
    await Future.wait(_running.map((d) => d.finished.future));
  }

  // ── Requests ───────────────────────────────────────────────────────────────

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final segments = request.uri.pathSegments;
    final source = segments.length == 2 && segments[0] == 's'
        ? _sources[segments[1]]
        : null;
    if (source == null) return _finish(response, HttpStatus.notFound);
    if (request.method != 'GET') {
      return _finish(response, HttpStatus.methodNotAllowed);
    }

    // Written as it comes. A buffered response holds back a small tail until
    // more arrives, which would stall the player at every pause in the download.
    response.bufferOutput = false;
    final reader = _Reader(response);
    source.readers.add(reader);
    response.done.then<void>((_) => reader.hangUp(),
        onError: (Object _) => reader.hangUp());
    try {
      final range =
          _Range.parse(request.headers.value(HttpHeaders.rangeHeader));
      if (source.cache == null) {
        await _passThrough(reader, source, request);
      } else {
        await _serveCached(reader, source, source.cache!, range);
      }
      if (!reader.gone) await response.close();
    } on Object catch (e) {
      // A reader the proxy cut, or one that left, is routine. Anything else
      // reaches the player as a failed request, which is what it can act on.
      if (kDebugMode && !reader.gone) {
        debugPrint('AudioProxy: request failed: $e');
      }
      await _abort(reader);
    } finally {
      source.readers.remove(reader);
    }
  }

  static Future<void> _finish(HttpResponse response, int status) async {
    try {
      response.statusCode = status;
      await response.close();
    } on Object {
      // The client is already gone; there is nobody to tell.
    }
  }

  /// Ends [reader]'s response as a failure the player will notice: a status if
  /// nothing was sent yet, otherwise a dropped connection (a clean close would
  /// look like a short song).
  Future<void> _abort(_Reader reader) async {
    final wasGone = reader.gone;
    reader.hangUp();
    if (wasGone) return;
    final response = reader.response;
    try {
      if (reader.sent) {
        // The headers are out, so the connection cannot be detached; failing
        // the response is what makes the HTTP server drop the connection.
        response
            .addError(const HttpException('the proxy gave up on this song'));
        await response.close();
      } else {
        response.headers.clear();
        response.statusCode = HttpStatus.badGateway;
        response.contentLength = 0;
        await response.close();
      }
    } on Object {
      // Already closed from the other side.
    }
  }

  /// Forwards the GET as it came, Range included, and streams the answer back.
  Future<void> _passThrough(
      _Reader reader, _Source source, HttpRequest request) async {
    final upstream = await _open(source.url, source.headers,
        range: request.headers.value(HttpHeaders.rangeHeader), anyStatus: true);
    final response = reader.response;
    response.statusCode = upstream.statusCode;
    for (final name in const [
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
    ]) {
      final value = upstream.headers.value(name);
      if (value != null) response.headers.set(name, value);
    }
    response.contentLength = upstream.contentLength;
    reader.sent = true;
    // The clock stops while the player is not reading (the stream is paused).
    await response.addStream(upstream.timeout(stallTimeout));
  }

  Future<void> _serveCached(
    _Reader reader,
    _Source source,
    _Cache cache,
    _Range? range,
  ) async {
    if (await cache.finalFile.exists()) {
      return _serveFinished(reader, cache, range);
    }
    final download = cache.download ?? _startDownload(cache);
    final head = await download.head.future;

    _Span? span;
    if (range != null && head.rangeOk) {
      span = range.resolve(head.total!);
      if (span == null) {
        _unsatisfiable(reader, head.total!);
        return;
      }
    }
    // Reading ahead of the download gets its own upstream request. A read from
    // the very start always follows the main download instead, and so does one
    // inside what has arrived.
    if (span != null && span.start > 0 && span.start >= download.written) {
      return _serveLeg(reader, source, head, span);
    }
    _begin(reader, head.contentType,
        rangeOk: head.rangeOk, total: head.total, span: span);
    await _pumpGrowing(
        reader, cache, download, span?.start ?? 0, span?.endEx ?? head.total);
  }

  Future<void> _serveFinished(
      _Reader reader, _Cache cache, _Range? range) async {
    final total = await cache.finalFile.length();
    final span = range?.resolve(total);
    if (range != null && span == null) {
      _unsatisfiable(reader, total);
      return;
    }
    _begin(reader, await cache.contentType(),
        rangeOk: true, total: total, span: span);
    reader.sent = true;
    await reader.response
        .addStream(cache.finalFile.openRead(span?.start, span?.endEx));
  }

  void _unsatisfiable(_Reader reader, int total) {
    final response = reader.response;
    response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
    response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
    response.contentLength = 0;
  }

  /// Streams `[span.start, span.endEx)` straight from a ranged upstream request.
  Future<void> _serveLeg(
      _Reader reader, _Source source, _Head head, _Span span) async {
    final upstream = await _open(source.url, source.headers,
        range: 'bytes=${span.start}-${span.endEx - 1}',
        expect: HttpStatus.partialContent);
    if (reader.gone) {
      await upstream.listen(null).cancel(); // frees the connection
      return;
    }
    _begin(reader, head.contentType,
        rangeOk: true, total: head.total, span: span);
    reader.sent = true;
    await reader.response.addStream(upstream.timeout(stallTimeout));
  }

  /// The status line and headers for a 200 (no [span]) or a 206.
  void _begin(
    _Reader reader,
    String contentType, {
    required bool rangeOk,
    required int? total,
    required _Span? span,
  }) {
    final response = reader.response;
    response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    if (rangeOk) response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    if (span == null) {
      response.statusCode = HttpStatus.ok;
      response.contentLength = total ?? -1;
    } else {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader,
          'bytes ${span.start}-${span.endEx - 1}/$total');
      response.contentLength = span.endEx - span.start;
    }
  }

  /// Copies `[start, endEx)` of the growing song to the reader, waiting for the
  /// download whenever it catches up. [endEx] is null when the length is
  /// unknown: the reader then runs to the end of the download.
  Future<void> _pumpGrowing(
    _Reader reader,
    _Cache cache,
    _Download download,
    int start,
    int? endEx,
  ) async {
    var position = start;
    while (!reader.gone && (endEx == null || position < endEx)) {
      if (position < download.written) {
        final wanted = min(_chunk, download.written - position);
        final n = endEx == null ? wanted : min(wanted, endEx - position);
        final bytes =
            await cache.readAt(position, n, finishedFirst: download.done);
        reader.sent = true;
        reader.response.add(bytes);
        await reader.response.flush();
        position += n;
      } else if (download.done) {
        return; // the end of a song whose length was never announced
      } else if (download.error != null) {
        throw download.error!;
      } else {
        await Future.any<void>(
            [download.nextProgress(), reader.goneSignal.future]);
      }
    }
  }

  // ── The download ───────────────────────────────────────────────────────────

  _Download _startDownload(_Cache cache) {
    final download = _Download();
    cache.download = download;
    _running.add(download);
    unawaited(_download(cache, download));
    return download;
  }

  /// One unranged GET of the whole song into `<path>.part`, exactly as
  /// `LockCachingAudioSource` fetched it. Never throws: the outcome is on
  /// [download], and every reader sees it.
  Future<void> _download(_Cache cache, _Download download) async {
    RandomAccessFile? out;
    try {
      final upstream = await _open(cache.url, cache.headers);
      final length = upstream.contentLength;
      final total = length >= 0 ? length : null;
      final acceptRanges =
          upstream.headers.value(HttpHeaders.acceptRangesHeader);
      final head = _Head(
        total: total,
        contentType: upstream.headers.contentType?.toString() ?? 'audio/mpeg',
        rangeOk:
            total != null && acceptRanges != null && acceptRanges != 'none',
      );
      await cache.partFile.parent.create(recursive: true);
      out = await cache.partFile.open(mode: FileMode.write);
      await cache.writeContentType(head.contentType);
      download.head.complete(head);

      await for (final chunk in upstream.timeout(stallTimeout)) {
        await out.writeFrom(chunk);
        download.written += chunk.length;
        download._wake();
      }
      await out.close();
      out = null;
      if (total != null && download.written != total) {
        throw HttpException(
            'the song ended at ${download.written} of $total bytes');
      }
      await cache.promote();
      download.done = true;
    } on Object catch (e) {
      download.error = e;
      if (kDebugMode && !_closed) debugPrint('AudioProxy: download failed: $e');
      if (!download.head.isCompleted) download.head.completeError(e);
      try {
        await out?.close();
        await cache.discardPart();
      } on Object {
        // Nothing more to clean up than the OS will let us.
      }
    } finally {
      // A failed download may be retried by the next request.
      cache.download = null;
      _running.remove(download);
      _forgetIfIdle(cache);
      download._wake();
      download.finished.complete();
    }
  }

  void _forgetIfIdle(_Cache cache) {
    if (cache.refs <= 0 &&
        cache.download == null &&
        identical(_caches[cache.path], cache)) {
      _caches.remove(cache.path);
    }
  }

  /// A GET to [url]. Throws unless the status is [expect] (any 2xx by default,
  /// anything at all with [anyStatus], for a caller that relays it).
  Future<HttpClientResponse> _open(
    String url,
    Map<String, String> headers, {
    String? range,
    int? expect,
    bool anyStatus = false,
  }) async {
    final request = await _client.getUrl(Uri.parse(url));
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == HttpHeaders.acceptEncodingHeader) continue;
      request.headers.set(entry.key, entry.value);
    }
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    final response = await request.close().timeout(stallTimeout, onTimeout: () {
      request.abort();
      throw TimeoutException('the upstream did not answer', stallTimeout);
    });
    final ok = anyStatus ||
        (expect == null
            ? response.statusCode >= 200 && response.statusCode < 300
            : response.statusCode == expect);
    if (!ok) {
      // Free the connection before reporting.
      await response
          .drain<void>()
          .timeout(const Duration(seconds: 2), onTimeout: () {});
      throw HttpException('upstream answered ${response.statusCode}',
          uri: Uri.parse(url));
    }
    return response;
  }

  /// How much of a file one read hands the socket.
  static const int _chunk = 64 * 1024;
}

/// One registered stream: where it comes from, and its cache if it has one.
class _Source {
  _Source(this.url, this.headers, this.cache);

  final String url;
  final Map<String, String> headers;
  final _Cache? cache;
  final Set<_Reader> readers = {};
}

/// One cache file, shared by every registration of the same path so that a song
/// registered twice (a retry, a return to an earlier track) is still written by
/// one download only.
class _Cache {
  _Cache(this.path, this.url, this.headers)
      : finalFile = File(path),
        partFile = File('$path.part'),
        headFile = File('$path.head'),
        _mimeFile = File('$path.mime');

  final String path;
  final File finalFile;
  final File partFile;

  /// The first bytes of the song, fetched with ranges ([AudioProxyServer.fetchHead]); never `finalFile`.
  final File headFile;
  final File _mimeFile;
  String url;
  Map<String, String> headers;
  int refs = 0;
  _Download? download;
  Future<HeadFetch>? headRun;
  HeadFetch? head;
  String? headKey;
  int headWantMs = 0, headDurationMs = 0; // what [head] was fetched for

  /// The content type recorded when the song was fetched (the same sidecar
  /// `LockCachingAudioSource` keeps), or the same default it falls back to.
  Future<String> contentType() async {
    try {
      return await _mimeFile.readAsString();
    } on FileSystemException {
      return 'audio/mpeg';
    }
  }

  Future<void> writeContentType(String type) async {
    try {
      await _mimeFile.writeAsString(type);
    } on FileSystemException {
      // The sidecar is a nicety; the song plays without it.
    }
  }

  /// Reads [length] bytes at [position] from the song as it is on disk right
  /// now. The handle is held for the read only, so nothing keeps the part file
  /// open across the rename that finishes it (Windows refuses that rename).
  /// The song may be renamed between choosing the file and opening it, so the
  /// other name is the fallback, and a few tries ride out the moment of the
  /// rename itself, when neither name can be opened.
  Future<Uint8List> readAt(int position, int length,
      {required bool finishedFirst}) {
    final order = finishedFirst ? [finalFile, partFile] : [partFile, finalFile];
    return _patiently(() async {
      FileSystemException? last;
      for (final file in order) {
        try {
          final handle = await file.open();
          try {
            await handle.setPosition(position);
            final bytes = await handle.read(length);
            if (bytes.length != length) {
              throw const FileSystemException('short read');
            }
            return bytes;
          } finally {
            await handle.close();
          }
        } on FileSystemException catch (e) {
          last = e;
        }
      }
      throw last!;
    });
  }

  /// `<path>.part` becomes `<path>`.
  Future<void> promote() => _patiently(() async {
        await partFile.rename(path);
      });

  /// Drops the part file of a download that did not finish.
  Future<void> discardPart() => _patiently(() async {
        if (await partFile.exists()) await partFile.delete();
      });

  /// Some platforms refuse to rename or delete a file somebody has open, and
  /// every reader here opens it for a moment at a time, so a short wait always
  /// gets through.
  static Future<T> _patiently<T>(Future<T> Function() op) async {
    for (var attempt = 0;; attempt++) {
      try {
        return await op();
      } on FileSystemException {
        if (attempt >= 4) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    }
  }
}

/// One download in flight (or just ended): its progress and its outcome.
class _Download {
  /// The upstream's answer, once it has one (or the failure that replaces it).
  final Completer<_Head> head = Completer<_Head>()..future.ignore();
  final Completer<void> finished = Completer<void>();
  int written = 0;
  bool done = false;
  Object? error;
  List<Completer<void>> _waiters = [];

  /// Completes the next time bytes arrive or the download ends.
  Future<void> nextProgress() {
    final waiter = Completer<void>();
    _waiters.add(waiter);
    return waiter.future;
  }

  void _wake() {
    final waiters = _waiters;
    _waiters = [];
    for (final waiter in waiters) {
      waiter.complete();
    }
  }
}

class _Head {
  const _Head(
      {required this.total, required this.contentType, required this.rangeOk});

  /// The full length, or null when the upstream did not say.
  final int? total;
  final String contentType;

  /// Ranges are honoured only for an upstream that announces its length and
  /// says it accepts them; anything else is served whole with a 200 and the
  /// player skips to where it wants to be.
  final bool rangeOk;
}

class _Reader {
  _Reader(this.response);

  final HttpResponse response;

  /// Bytes (or the headers with them) have been committed to the socket.
  bool sent = false;
  bool gone = false;
  final Completer<void> goneSignal = Completer<void>();

  void hangUp() {
    gone = true;
    if (!goneSignal.isCompleted) goneSignal.complete();
  }
}

/// A resolved byte range: `[start, endEx)`.
class _Span {
  const _Span(this.start, this.endEx);
  final int start;
  final int endEx;
}

/// A `Range: bytes=…` request header. One range only; anything else is ignored
/// and the whole song served, which is always a legal answer.
class _Range {
  const _Range(this.start, this.end);

  /// Null for a suffix range (`bytes=-500`).
  final int? start;

  /// Inclusive; null when open-ended. For a suffix range, the suffix length.
  final int? end;

  static _Range? parse(String? header) {
    if (header == null) return null;
    final m =
        RegExp(r'^\s*bytes\s*=\s*(\d*)\s*-\s*(\d*)\s*$').firstMatch(header);
    if (m == null || (m[1]!.isEmpty && m[2]!.isEmpty)) return null;
    final start = m[1]!.isEmpty ? null : int.parse(m[1]!);
    final end = m[2]!.isEmpty ? null : int.parse(m[2]!);
    if (start != null && end != null && end < start) return null;
    return _Range(start, end);
  }

  /// This range within a song of [total] bytes, or null if it cannot be met.
  _Span? resolve(int total) {
    if (start == null) {
      final n = end!;
      return n == 0 || total == 0 ? null : _Span(max(0, total - n), total);
    }
    if (start! >= total) return null;
    return _Span(start!, end == null ? total : min(end! + 1, total));
  }
}
