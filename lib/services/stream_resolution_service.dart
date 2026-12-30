import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'innertube/innertube_service.dart';
import 'resolve_failure.dart';
import 'saavn_service.dart';

export 'resolve_failure.dart';

/// A resolved, playable stream URL plus metadata needed to play it.
@immutable
class ResolvedStream {
  final String url;
  final String source; // 'innertube' | 'saavn'
  final String? userAgent;

  /// The check of [url], for a link handed over before it had answered (see
  /// [StreamSource.trusted]). False: the link is no good and has been dropped,
  /// so asking again gets another. Null for a link that has passed.
  final Future<bool>? confirmed;

  const ResolvedStream({
    required this.url,
    required this.source,
    this.userAgent,
    this.confirmed,
  });
}

/// Result produced by a single resolution leg.
@immutable
class LegResult {
  final String url;
  final String source;
  final String? userAgent;

  const LegResult({required this.url, required this.source, this.userAgent});
}

/// Everything a resolution leg may need.
@immutable
class ResolveRequest {
  final String videoId;
  final String title;
  final String artist;
  final int? durationMs;

  const ResolveRequest({
    required this.videoId,
    this.title = '',
    this.artist = '',
    this.durationMs,
  });
}

typedef ResolutionLeg = Future<LegResult?> Function(ResolveRequest request);

typedef UrlValidator = Future<bool> Function(String url, String? userAgent);

/// One place a link can come from, and when it is asked.
@immutable
class StreamSource {
  const StreamSource(
    this.name,
    this.ask, {
    this.after = Duration.zero,
    this.lastResort = false,
    this.trusted = false,
  });

  final String name;
  final ResolutionLeg ask;

  /// Asked when this long has passed without a link that passed its check, or
  /// as soon as everything asked before it has failed.
  final Duration after;

  /// Asked only when everything else has failed.
  final bool lastResort;

  /// Its links are nearly always good, so one is handed over at once and
  /// checked beside whatever the caller does with it.
  final bool trusted;
}

/// Finds a playable link for a song: asks the sources in turn (a slow one does
/// not stop the next), checks what they answer, shares duplicate requests and
/// caches the result.
///
/// Design notes:
/// - Stream URLs are short-lived; cache TTL is deliberately conservative
///   (30 min) and callers re-resolve once on 403.
/// - Concurrent resolves for the same videoId share one in-flight future
///   (request coalescing) to prevent duplicate network stampedes.
/// - A source that failed for [failureThreshold] different songs in a row is
///   asked only when nothing else is left, for [cooldown], then given one clean
///   retry window. Asking again for the same song counts once, and a verdict on
///   the song itself (removed, region) counts for nothing.
class StreamResolutionService {
  StreamResolutionService({
    List<ResolutionLeg>? legs,
    List<StreamSource>? sources,
    UrlValidator? validate,
    this.cacheTtl = const Duration(minutes: 30),
    this.maxCacheEntries = 200,
    this.failureThreshold = 3,
    this.cooldown = const Duration(minutes: 10),
  })  : _sources = sources ??
            (legs == null
                ? _defaultSources()
                : [
                    for (var i = 0; i < legs.length; i++)
                      StreamSource('leg$i', legs[i]),
                  ]),
        _validate = validate ?? _defaultValidator;

  final List<StreamSource> _sources;
  final UrlValidator _validate;
  final Duration cacheTtl;
  final int maxCacheEntries;
  final int failureThreshold;
  final Duration cooldown;

  static final StreamResolutionService instance = StreamResolutionService();

  // --- Cache (insertion-ordered for LRU-style eviction) ---
  final LinkedHashMap<String, (ResolvedStream, DateTime)> _cache =
      LinkedHashMap();

  // --- In-flight coalescing ---
  final Map<String, Future<ResolvedStream?>> _inFlight = {};

  // --- What the first source was asked ahead of a tap ---
  final Map<String, (Future<LegResult?>, DateTime)> _ahead = {};

  // --- Sources whose link for a song failed its check ---
  final Map<String, (Set<int>, DateTime)> _rejected = {};

  // --- Health tracking (parallel to _sources) ---
  final List<Set<String>> _failures = [];
  final List<DateTime?> _demotedAt = [];

  /// visionOS answers in a few hundred ms with a link that plays. Android VR is
  /// asked if it has not after a moment, Saavn (another master of the song,
  /// which would shift lyrics and mixes) only later, and the token client only
  /// when all of them have failed: it costs a hidden WebView.
  static List<StreamSource> _defaultSources() {
    final saavn = SaavnService();
    final innertube = InnerTubeService.instance;
    // The URL's `c=` param names the client that signed it: googlevideo
    // rejects full playback when the user agent does not match.
    LegResult youtube(String url) => LegResult(
          url: url,
          source: 'innertube',
          userAgent: InnerTubeService.userAgentForStreamUrl(url),
        );
    return [
      StreamSource(
        'visionos',
        (r) async => youtube(await innertube.clientAudioUrl(
            r.videoId, YouTubeClientType.visionos)),
        trusted: true,
      ),
      StreamSource(
        'androidVr',
        (r) async => youtube(await innertube.clientAudioUrl(
            r.videoId, YouTubeClientType.androidVr)),
        after: const Duration(milliseconds: 1200),
      ),
      StreamSource(
        'saavn',
        (r) async {
          final url = await saavn.resolveStreamUrl(
            title: r.title,
            artist: r.artist,
            targetDurationMs: r.durationMs,
          );
          return url == null ? null : LegResult(url: url, source: 'saavn');
        },
        after: const Duration(milliseconds: 2500),
      ),
      StreamSource(
        'webRemix',
        (r) async => youtube(await innertube.webAudioUrl(r.videoId)),
        lastResort: true,
      ),
    ];
  }

  /// A playable URL for [request.videoId], or null.
  ///
  /// With [checkBeside] a link from a trusted source comes back before its
  /// check has answered (see [ResolvedStream.confirmed]): for the song that was
  /// just tapped, which loads while the check runs.
  ///
  /// [ResolveRequest.title]/[artist]/[durationMs] feed the Saavn matcher.
  Future<ResolvedStream?> resolve(ResolveRequest request,
      {bool checkBeside = false}) async {
    var stream = await _shared(request);
    if (checkBeside) return stream;
    // Each round leaves one source out, so this ends.
    for (var round = 0; round <= _sources.length; round++) {
      final check = stream?.confirmed;
      if (check == null || await check) return stream;
      stream = await _shared(request);
    }
    return null;
  }

  /// A quiet look ahead for a song that may be tapped: one request to the first
  /// source and no fallbacks. A resolve of the same song takes that answer as
  /// its own, and goes on to the other sources if there is none.
  Future<void> prefetch(ResolveRequest request) async {
    final id = request.videoId;
    if (cachedUrlFor(id) != null || _inFlight.containsKey(id)) return;
    if (_ahead.containsKey(id) || _isDemoted(0)) return;
    if (_rejectedFor(id).contains(0)) return;
    final asked = Future.sync(() => _sources.first.ask(request));
    _ahead[id] = (asked, DateTime.now());
    while (_ahead.length > 8) {
      _ahead.remove(_ahead.keys.first);
    }
    void drop() {
      if (identical(_ahead[id]?.$1, asked)) _ahead.remove(id);
    }

    try {
      if (await asked == null) drop();
    } catch (e) {
      drop(); // a resolve asks again, and reports what it is told
    }
  }

  Future<LegResult?>? _takeAhead(String id) {
    final entry = _ahead.remove(id);
    if (entry == null) return null;
    return DateTime.now().difference(entry.$2) > cacheTtl ? null : entry.$1;
  }

  Future<ResolvedStream?> _shared(ResolveRequest request) {
    final cached = cachedUrlFor(request.videoId);
    if (cached != null) return Future.value(cached);

    final inFlight = _inFlight[request.videoId];
    if (inFlight != null) return inFlight;

    late final Future<ResolvedStream?> future;
    future = _resolveUncached(request)
        // NOTE: block body on purpose — an expression body would return the
        // removed in-flight future and whenComplete would await itself.
        .whenComplete(() {
          // Only its own entry: [clearCache] may have made room for a newer one.
          if (identical(_inFlight[request.videoId], future)) {
            _inFlight.remove(request.videoId);
          }
        });
    _inFlight[request.videoId] = future;
    return future;
  }

  Future<ResolvedStream?> _resolveUncached(ResolveRequest request) {
    final id = request.videoId;
    final epoch = _epoch;
    final rejected = _rejectedFor(id);
    final waiting = <int>{
      for (var i = 0; i < _sources.length; i++)
        if (!rejected.contains(i)) i,
    };
    if (waiting.isEmpty) waiting.addAll([for (var i = 0; i < _sources.length; i++) i]);

    // 0: healthy, 1: last resort, 2: demoted.
    final rank = <int, int>{
      for (final i in waiting)
        i: _isDemoted(i) ? 2 : (_sources[i].lastResort ? 1 : 0),
    };

    final done = Completer<ResolvedStream?>();
    final timers = <Timer>[];
    var running = 0;

    void finish(ResolvedStream? stream) {
      if (done.isCompleted) return;
      for (final timer in timers) {
        timer.cancel();
      }
      if (stream != null && epoch == _epoch) {
        _cache[id] = (stream, DateTime.now());
        _evictIfNeeded();
      }
      done.complete(stream);
    }

    Future<void> ask(int i) async {
      final source = _sources[i];
      try {
        final result = await ((i == 0 ? _takeAhead(id) : null) ??
            Future.sync(() => source.ask(request)));
        if (done.isCompleted) return;
        if (result == null) {
          _failed(i, id, ResolveFailure(source.name, reason: 'no link'));
        } else if (source.trusted) {
          finish(_handOver(id, i, result));
        } else {
          final valid = await _validate(result.url, result.userAgent);
          if (done.isCompleted) return;
          if (valid) {
            _recordSuccess(i);
            finish(ResolvedStream(
              url: result.url,
              source: result.source,
              userAgent: result.userAgent,
            ));
          } else {
            _failed(i, id, ResolveFailure(source.name, reason: 'link refused'));
          }
        }
      } on ResolveFailure catch (failure) {
        if (!done.isCompleted) _failed(i, id, failure);
      } catch (e) {
        // Only the type: an error's text can carry the address asked.
        if (!done.isCompleted) {
          _failed(i, id,
              ResolveFailure(source.name, reason: e.runtimeType.toString()));
        }
      }
    }

    late final void Function() askNext;
    void start(int i) {
      if (done.isCompleted || !waiting.remove(i)) return;
      running++;
      unawaited(ask(i).whenComplete(() {
        running--;
        if (running == 0 && !done.isCompleted) askNext();
      }));
    }

    // Nothing is being asked: take the next group rather than sit out its delay.
    askNext = () {
      if (waiting.isEmpty) return finish(null);
      int order(int a, int b) => rank[a] != rank[b]
          ? rank[a]! - rank[b]!
          : _sources[a].after.compareTo(_sources[b].after);
      final first = waiting.reduce((a, b) => order(a, b) <= 0 ? a : b);
      for (final i in waiting.where((i) => order(i, first) == 0).toList()) {
        start(i);
      }
    };

    for (final i in waiting.toList()) {
      if (rank[i] != 0) continue;
      final after = _sources[i].after;
      if (after == Duration.zero) {
        start(i);
      } else {
        timers.add(Timer(after, () => start(i)));
      }
    }
    if (running == 0) askNext();
    return done.future;
  }

  /// A trusted source's link, checked while the caller loads it. A link that
  /// fails is dropped and its source left out of the next resolve of [id].
  ResolvedStream _handOver(String id, int i, LegResult result) {
    final epoch = _epoch;
    late final ResolvedStream stream;
    final confirmed = _validate(result.url, result.userAgent)
        .catchError((Object _) => false)
        .then((ok) {
      if (ok) {
        _recordSuccess(i);
      } else if (epoch == _epoch) {
        _failed(i, id,
            ResolveFailure(_sources[i].name, reason: 'link refused'));
        final set = _rejectedFor(id)..add(i);
        _rejected[id] = (set, DateTime.now());
        while (_rejected.length > maxCacheEntries) {
          _rejected.remove(_rejected.keys.first);
        }
        if (identical(_cache[id]?.$1, stream)) _cache.remove(id);
      }
      return ok;
    });
    return stream = ResolvedStream(
      url: result.url,
      source: result.source,
      userAgent: result.userAgent,
      confirmed: confirmed,
    );
  }

  Set<int> _rejectedFor(String videoId) {
    final entry = _rejected[videoId];
    if (entry == null) return <int>{};
    if (DateTime.now().difference(entry.$2) > cacheTtl) {
      _rejected.remove(videoId);
      return <int>{};
    }
    return entry.$1;
  }

  /// One line for the log, release builds included, and a mark against the
  /// source unless the fault is the song's.
  void _failed(int i, String videoId, ResolveFailure failure) {
    debugPrint('StreamResolution: failed $failure');
    if (!failure.aboutTheSong) _recordFailure(i, videoId);
  }

  bool _isDemoted(int index) {
    if (index >= _failures.length) return false;
    if (_failures[index].length < failureThreshold) return false;
    final at = _demotedAt[index];
    if (at == null) return false;
    if (DateTime.now().difference(at) >= cooldown) {
      // Cooldown elapsed — give the source a clean retry window.
      _failures[index].clear();
      _demotedAt[index] = null;
      return false;
    }
    return true;
  }

  void _recordSuccess(int index) {
    _ensureHealthLists();
    _failures[index].clear();
    _demotedAt[index] = null;
  }

  void _recordFailure(int index, String videoId) {
    _ensureHealthLists();
    _failures[index].add(videoId);
    if (_failures[index].length >= failureThreshold) {
      _demotedAt[index] = DateTime.now();
    }
  }

  void _ensureHealthLists() {
    while (_failures.length < _sources.length) {
      _failures.add({});
      _demotedAt.add(null);
    }
  }

  ResolvedStream? cachedUrlFor(String videoId) {
    final entry = _cache[videoId];
    if (entry == null) return null;
    final (stream, timestamp) = entry;
    if (DateTime.now().difference(timestamp) > cacheTtl) {
      _cache.remove(videoId);
      return null;
    }
    return stream;
  }

  /// Drop a bad cached URL (e.g. after a 403 mid-playback).
  void invalidate(String videoId) {
    _cache.remove(videoId);
    _ahead.remove(videoId);
  }

  /// Everything held about [videoId]: the listener is trying it afresh.
  void forget(String videoId) {
    invalidate(videoId);
    _rejected.remove(videoId);
  }

  void _evictIfNeeded() {
    while (_cache.length > maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Forgets everything, resolves still running included: their URLs are signed
  /// for the session that is being left.
  void clearCache() {
    _epoch++;
    _cache.clear();
    _inFlight.clear();
    _rejected.clear();
    _ahead.clear();
  }

  int _epoch = 0;

  /// What the check reads: a few KB just past the first MiB (some links are
  /// refused only from there on), or the end of a shorter song.
  @visibleForTesting
  static (int, int) checkedRange(String url) {
    const mib = 1 << 20, probe = 4096;
    final length = int.tryParse(Uri.tryParse(url)?.queryParameters['clen'] ?? '');
    if (length == null || length >= mib + probe) return (mib, mib + probe - 1);
    return (max(0, length - probe), max(0, length - 1));
  }

  static Future<bool> _defaultValidator(String url, String? userAgent) async {
    HttpClient? client;
    try {
      client = HttpClient();
      client.connectionTimeout = const Duration(milliseconds: 2500);
      final request = await client
          .openUrl('GET', Uri.parse(url))
          .timeout(const Duration(milliseconds: 2500));
      final (from, to) = checkedRange(url);
      request.headers.set('Range', 'bytes=$from-$to');
      if (userAgent != null) request.headers.set('User-Agent', userAgent);
      // Bounded too: a host that takes the request and says nothing would hold
      // this video's resolve (and everyone sharing it) for ever.
      final response =
          await request.close().timeout(const Duration(seconds: 4));
      // A file shorter than the start of the range, of unknown length.
      if (response.statusCode == 416) {
        return Uri.parse(url).queryParameters['clen'] == null;
      }
      // A host that ignores Range would send the whole song: leave it unread.
      if (response.statusCode == 200) return true;
      if (response.statusCode != 206) return false;
      await response.drain<void>().timeout(const Duration(seconds: 4));
      return true;
    } catch (_) {
      return false;
    } finally {
      client?.close(force: true);
    }
  }
}
