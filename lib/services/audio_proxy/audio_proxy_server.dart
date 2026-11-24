import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

/// How a prefetch ended: the song is whole on disk, nothing was registered under that cache path
/// (never registered, or the registration was pruned and its cache forgotten), the download
/// failed (upstream error, a short song, the server closed), or there is no proxy to ask.
enum PrefetchOutcome { done, unregistered, failed, unavailable }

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
      // A fresh registration carries a fresh signed URL; a download that is
      // not running yet (or died on a stale one) should use it.
      if (cache.download == null) {
        cache.url = url;
        cache.headers = headers;
      }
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
    await response.addStream(upstream);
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
    await reader.response.addStream(upstream);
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

      await for (final chunk in upstream) {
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
    final response = await request.close();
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
        _mimeFile = File('$path.mime');

  final String path;
  final File finalFile;
  final File partFile;
  final File _mimeFile;
  String url;
  Map<String, String> headers;
  int refs = 0;
  _Download? download;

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
