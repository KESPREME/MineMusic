import 'dart:async';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'audio_proxy_server.dart';

/// The one switch for the byte proxy. `false` puts playback back on just_audio's
/// own `LockCachingAudioSource` / header proxy, which run on the UI isolate.
const bool kIsolateAudioProxy = true;

/// Streamed audio bytes, off the UI isolate.
///
/// just_audio's `LockCachingAudioSource` (and its header proxy) is a Dart HTTP
/// server on the UI isolate: every byte of a song that is not cached yet goes
/// through its TLS socket, a copy, and a localhost socket to ExoPlayer, which on
/// Android costs about a seventh of the UI thread for as long as the song
/// downloads. This starts a long-lived isolate that owns a loopback HTTP server
/// ([AudioProxyServer]); the UI isolate only registers streams (a few strings)
/// and hands ExoPlayer the `http://127.0.0.1:<port>/s/<token>` it gets back. It
/// never sees a byte of audio.
///
/// It starts on the first [register]. If it cannot start, or keeps dying,
/// [register] answers null and the caller plays the way it did before.
class IsolateAudioProxy {
  IsolateAudioProxy({
    this.startTimeout = const Duration(seconds: 5),
    @visibleForTesting
    Future<Isolate> Function(SendPort ready, SendPort onExit)? spawn,
  }) : _spawn = spawn ?? _spawnServer;

  /// How long the isolate has to bind its port and say so.
  final Duration startTimeout;
  final Future<Isolate> Function(SendPort ready, SendPort onExit) _spawn;

  Future<_Link?>? _starting;
  _Link? _link;
  bool _disposed = false;
  bool _gaveUp = false;
  int _deaths = 0;

  /// token -> upstream URL, oldest first. A map keeps insertion order.
  final Map<String, String> _registered = {};

  /// A local URL that serves [url] with [headers] (the audio host's picky
  /// User-Agent, for one). With [cachePath] the song is cached to that file the
  /// way `LockCachingAudioSource` did (`<path>.part`, renamed when whole).
  ///
  /// Null when the proxy is not available; the caller then falls back.
  Future<Uri?> register({
    required String url,
    Map<String, String>? headers,
    String? cachePath,
  }) async {
    final link = await _ensureStarted();
    if (link == null || _disposed) return null;
    final token = _newToken();
    _registered[token] = url;
    link.commands.send(<Object?>[
      _register,
      token,
      url,
      Map<String, String>.of(headers ?? const {}),
      cachePath,
    ]);
    return Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: link.port,
        pathSegments: ['s', token]);
  }

  /// Starts downloading the song registered with [cachePath] without waiting for
  /// the player to ask for it, and completes when its cache file is whole (true).
  /// False when the song was not registered, the download failed, or the proxy is
  /// not available. A player request for the same song shares the download.
  Future<bool> prefetch(String cachePath) async =>
      await prefetchOutcome(cachePath) == PrefetchOutcome.done;

  /// [prefetch], saying why it did not finish.
  Future<PrefetchOutcome> prefetchOutcome(String cachePath) async {
    final link = await _ensureStarted();
    if (link == null || _disposed) return PrefetchOutcome.unavailable;
    final reply = ReceivePort();
    try {
      link.commands.send(<Object?>[_prefetch, cachePath, reply.sendPort]);
      final answer = await Future.any<Object?>([
        reply.first,
        link.exited.future.then((_) => null),
      ]);
      return answer is int && answer >= 0 && answer < PrefetchOutcome.values.length
          ? PrefetchOutcome.values[answer]
          : PrefetchOutcome.failed;
    } finally {
      reply.close();
    }
  }

  /// Fetches the first [wantMs] of the song registered with [cachePath] into `<cachePath>.head` with
  /// HTTP Range requests (see [AudioProxyServer.fetchHead]); [durationMs] is the song's own, which
  /// turns the milliseconds into bytes. Never throws: a proxy that is not there is
  /// [HeadOutcome.unavailable].
  Future<HeadFetch> fetchHead(String cachePath, {required int wantMs, required int durationMs}) async {
    final link = await _ensureStarted();
    if (link == null || _disposed) return const HeadFetch(HeadOutcome.unavailable);
    final reply = ReceivePort();
    try {
      link.commands.send(<Object?>[_head, cachePath, wantMs, durationMs, reply.sendPort]);
      final answer = await Future.any<Object?>([
        reply.first,
        link.exited.future.then((_) => null),
      ]);
      return HeadFetch.fromList(answer);
    } finally {
      reply.close();
    }
  }

  /// The URL [local] was registered for, or null if it is not one of ours.
  String? upstreamOf(Uri local) {
    final token = _tokenOf(local);
    return token == null ? null : _registered[token];
  }

  /// Unregisters every stream that is neither in [inUse] nor among the
  /// [keepRecent] newest. The newest are kept because a source is registered
  /// before the player holds it, and must survive until it does.
  void prune({required Iterable<Uri> inUse, int keepRecent = 6}) {
    final keep = <String>{
      ...inUse.map(_tokenOf).whereType<String>(),
      ..._registered.keys.toList().reversed.take(keepRecent),
    };
    final stale = _registered.keys.where((t) => !keep.contains(t)).toList();
    for (final token in stale) {
      _registered.remove(token);
      _link?.commands.send(<Object?>[_unregister, token]);
    }
  }

  /// Stops the isolate. A download that was not finished loses its part file.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final link = _link ?? await _starting?.catchError((Object _) => null);
    _link = null;
    if (link == null) return;
    link.commands.send(const <Object?>[_close]);
    // The isolate says goodbye by exiting; if it has not within a moment,
    // it is stopped.
    await link.exited.future
        .timeout(const Duration(seconds: 2), onTimeout: () {});
    link.isolate.kill(priority: Isolate.immediate);
    link.dispose();
  }

  // ── Start-up ───────────────────────────────────────────────────────────────

  Future<_Link?> _ensureStarted() {
    if (_disposed || _gaveUp) return Future<_Link?>.value();
    return _starting ??= _start();
  }

  Future<_Link?> _start() async {
    final ready = ReceivePort();
    final exit = ReceivePort();
    final exited = Completer<void>();
    _Link? link;
    exit.listen((_) {
      if (!exited.isCompleted) exited.complete();
      final started = link;
      if (started != null) _onExit(started);
    });
    Isolate? isolate;
    try {
      isolate = await _spawn(ready.sendPort, exit.sendPort);
      // The first thing it sends is [commands port, bound port], or a string if
      // it could not bind. Its exit would also end the wait.
      final reply = await Future.any<Object?>([
        ready.first,
        exited.future.then((_) => null),
      ]).timeout(startTimeout);
      if (reply is List &&
          reply.length == 2 &&
          reply[0] is SendPort &&
          reply[1] is int) {
        link =
            _Link(isolate, reply[0] as SendPort, reply[1] as int, exit, exited);
        _link = link;
        return link;
      }
      throw StateError('the audio proxy isolate did not start: $reply');
    } on Object catch (e) {
      if (kDebugMode) {
        debugPrint('AudioProxy: not available ($e); playing without it');
      }
      isolate?.kill(priority: Isolate.immediate);
      exit.close();
      _gaveUp = true;
      _starting = null;
      return null;
    } finally {
      ready.close();
    }
  }

  void _onExit(_Link link) {
    if (!link.exited.isCompleted) link.exited.complete();
    if (!identical(_link, link) || _disposed) return;
    // It died on its own. Streams it served are gone with it; the player's
    // retry builds new ones. Give it a few lives, then stop trying.
    if (kDebugMode) debugPrint('AudioProxy: the isolate exited unexpectedly');
    _link = null;
    _starting = null;
    link.dispose();
    if (++_deaths >= 3) _gaveUp = true;
  }

  // ── Tokens ─────────────────────────────────────────────────────────────────

  static final Random _random = Random.secure();

  /// Unguessable: any app on the phone can reach localhost.
  static String _newToken() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// The token in one of our URLs. Keyed by token alone, so a URL that outlives
  /// the isolate that issued it still maps back to its upstream.
  String? _tokenOf(Uri uri) {
    if (uri.host != '127.0.0.1' || uri.pathSegments.length != 2) return null;
    return uri.pathSegments[0] == 's' ? uri.pathSegments[1] : null;
  }
}

// ── The isolate ──────────────────────────────────────────────────────────────

const String _register = 'r';
const String _unregister = 'u';
const String _prefetch = 'p';
const String _head = 'h';
const String _close = 'x';

Future<Isolate> _spawnServer(SendPort ready, SendPort onExit) =>
    Isolate.spawn<SendPort>(_serverMain, ready, onExit: onExit);

/// Isolate entry: binds the server, reports `[commands, port]`, then obeys.
Future<void> _serverMain(SendPort ready) async {
  final server = AudioProxyServer();
  final commands = ReceivePort();
  try {
    final port = await server.start();
    ready.send(<Object>[commands.sendPort, port]);
  } on Object catch (e) {
    ready.send('could not bind: $e');
    commands.close();
    return;
  }
  await for (final message in commands) {
    final m = message as List<Object?>;
    switch (m[0]) {
      case _register:
        server.register(
          m[1]! as String,
          m[2]! as String,
          (m[3]! as Map<Object?, Object?>).cast<String, String>(),
          m[4] as String?,
        );
      case _unregister:
        server.unregister(m[1]! as String);
      case _prefetch:
        final reply = m[2]! as SendPort;
        unawaited(server.prefetchOutcome(m[1]! as String).then((o) => reply.send(o.index)));
      case _head:
        final reply = m[4]! as SendPort;
        unawaited(server
            .fetchHead(m[1]! as String, wantMs: m[2]! as int, durationMs: m[3]! as int)
            .then((r) => reply.send(r.toList())));
      case _close:
        commands.close();
    }
  }
  await server.close();
}

class _Link {
  _Link(this.isolate, this.commands, this.port, this._exitPort, this.exited);

  final Isolate isolate;
  final SendPort commands;
  final int port;
  final ReceivePort _exitPort;

  /// Completes when the isolate has ended.
  final Completer<void> exited;

  void dispose() => _exitPort.close();
}
