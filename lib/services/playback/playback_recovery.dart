// lib/services/playback/playback_recovery.dart
//
// What to do when the player reports an error in the song it is on.
//
// One episode at a time, bound to the source epoch AND the song id it started
// for: a skip, a stop, a new window or a mix handoff moves one of the two, and
// whatever was in flight ends without touching the player.
//
// Never a loop. Every trip round either waits (for the network, or a backoff)
// or spends one of the song's reloads, of which there are a few per minute.

import 'dart:async';
import 'dart:math' as math;

import 'package:just_audio/just_audio.dart' show PlayerException;

/// What went wrong, as far as it can be told.
enum PlaybackFailure { expired, network, corrupt, unknown }

/// Why recovery stopped trying.
enum RecoveryStop {
  /// This song cannot be played. The caller moves on to the next one.
  unplayable,

  /// Several different songs in a row could not be played. Paused.
  repeatedFailures,

  /// The song's host stayed out of reach. Paused, with the song and position
  /// kept for the next press of play.
  unreachable,
}

/// A look at the source that failed: whether it is a file on this device, else
/// the HTTP status its URL answers with (null when it cannot be reached).
typedef SourceProbe = ({bool isFile, int? status});

/// The player says little: Android reports every source error as code 0,
/// whatever caused it. The probe is what tells an expired link from a dead
/// network from a file nothing can decode.
PlaybackFailure classifyFailure({
  required int? code,
  required String? message,
  required bool connected,
  required SourceProbe probe,
}) {
  if (probe.isFile) return PlaybackFailure.corrupt;
  final status = probe.status;
  if (!connected || status == null) return PlaybackFailure.network;
  if (status == 403 || status == 410) return PlaybackFailure.expired;
  if ((status == 200 || status == 206) && _isMediaError(code, message)) {
    return PlaybackFailure.corrupt;
  }
  return PlaybackFailure.unknown;
}

bool _isMediaError(int? code, String? message) {
  // 1 is ExoPlayer's renderer (decoder) error; 3000-4999 its parsing and
  // decoding codes.
  if (code == 1 || (code != null && code >= 3000 && code < 5000)) return true;
  final text = (message ?? '').toLowerCase();
  return text.contains('unrecognizedinputformat') ||
      text.contains('decoder') ||
      text.contains('mediacodec') ||
      text.contains('unsupported');
}

/// What recovery needs from the player.
abstract interface class RecoveryHost {
  /// Moves whenever a new source is installed or playback stops.
  int get epoch;

  /// The id of the song the player is on.
  String? get songId;

  /// How far into the song playback had got.
  Duration get position;

  /// Whether the listener wants to hear it (false once paused).
  bool get playWanted;

  bool get connected;
  Stream<bool> get connectivity;

  Future<SourceProbe> probe();

  /// Installs a freshly built source for [songId] at [at] (read just before
  /// installing), keeping the rest of the window. Throws when it cannot be
  /// loaded. Must install nothing once [stillWanted] is false; true when it
  /// did install.
  Future<bool> reload(
    String songId, {
    required Duration Function() at,
    required bool dropCache,
    required bool Function() stillWanted,
  });

  Future<void> seek(Duration to);
  void pause();

  /// [PlaybackRecovery.holding] may have changed.
  void stateChanged();

  void stopped(String songId, RecoveryStop why);
}

class PlaybackRecovery {
  PlaybackRecovery(
    this._host, {
    this.reloadsPerSongPerMinute = 3,
    this.failedSongsLimit = 3,
    this.unreachableLimit = 6,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final RecoveryHost _host;
  final int reloadsPerSongPerMinute;
  final int failedSongsLimit;
  final int unreachableLimit;
  final DateTime Function() _now;

  static const Duration _budgetWindow = Duration(minutes: 1);
  static const Duration _connectionPoll = Duration(seconds: 30);

  /// Playing this long without an error ends a run of failing songs.
  static const Duration healthyAfter = Duration(seconds: 5);

  /// Retries of an unexplained error before it is treated as a bad source.
  static const int _unknownRetries = 2;

  _Episode? _running;

  /// An episode waiting for the listener to press play.
  _Episode? _parked;

  (int, String)? _gaveUp;
  final Map<String, List<({DateTime at, bool dropped})>> _reloads = {};
  final Set<String> _failedInARow = <String>{};
  String? _progressSong;
  Duration _progressFrom = Duration.zero;

  /// The player's own state is not to be believed just now: the song on it has
  /// failed and is being (or will be) brought back.
  bool get holding => _isCurrent(_running) || _isCurrent(_parked);

  /// Where the held song will resume.
  Duration? get heldPosition => _isCurrent(_running)
      ? _running!.at
      : (_isCurrent(_parked) ? _parked!.at : null);

  bool _isCurrent(_Episode? e) =>
      e != null && e.epoch == _host.epoch && e.songId == _host.songId;

  bool _isLive(_Episode e) => identical(e, _running) && _isCurrent(e);

  /// The player reported an error in its current song.
  void onError({int? code, String? message}) {
    final songId = _host.songId;
    if (songId == null) return;
    if (holding) return; // already on it
    if (_gaveUp == (_host.epoch, songId)) return;
    _wake(_running);
    final e = _Episode(_host.epoch, songId, _host.position, code, message);
    if (!_host.playWanted) {
      _running = null;
      _parked = e;
      _host.stateChanged();
      return;
    }
    _parked = null;
    _start(e);
  }

  /// The listener (or a focus loss) paused: stop working, remember the song.
  void onPaused() {
    final e = _running;
    if (e == null) return;
    _running = null;
    _parked = e;
    _wake(e);
    _host.stateChanged();
  }

  /// Play was pressed. True when recovery takes it from here.
  bool onResume() {
    final e = _parked;
    if (e == null) return false;
    _parked = null;
    if (!_isCurrent(e)) return false;
    // Asked for by the listener: a fresh set of attempts.
    _reloads.remove(e.songId);
    _failedInARow.clear();
    _start(_Episode(e.epoch, e.songId, e.at, e.code, e.message)..asked = true);
    return true;
  }

  /// A seek while the song is held moves where it will resume. True when the
  /// player should be left alone.
  bool onSeek(Duration to) {
    final e = _isCurrent(_running)
        ? _running
        : (_isCurrent(_parked) ? _parked : null);
    if (e == null) return false;
    e.at = to;
    return true;
  }

  /// The song is audibly moving.
  void onProgress(String songId, Duration position) {
    if (_failedInARow.isEmpty) return;
    if (songId != _progressSong || position < _progressFrom) {
      _progressSong = songId;
      _progressFrom = position;
    } else if (position - _progressFrom >= healthyAfter) {
      _failedInARow.clear();
    }
  }

  /// Something else now decides what plays: a skip, a stop, a new window, a
  /// mix handoff. [forget]: the player is being moved, so a song given up
  /// earlier may be tried again; false while the player still sits on it.
  void cancel({bool forget = true}) {
    final had = _running != null || _parked != null;
    _wake(_running);
    _running = null;
    _parked = null;
    if (forget) _gaveUp = null;
    if (had) _host.stateChanged();
  }

  void _start(_Episode e) {
    _gaveUp = null;
    _running = e;
    _host.stateChanged();
    unawaited(_run(e));
  }

  Future<void> _run(_Episode e) async {
    try {
      while (_isLive(e)) {
        var failure = await _classify(e);
        if (!_isLive(e)) return;
        // Play was just pressed: try a fresh source now, not after a backoff.
        if (e.asked && _host.connected) failure = PlaybackFailure.expired;
        e.asked = false;

        var badSource = false;
        switch (failure) {
          case PlaybackFailure.network:
            if (!_host.connected) {
              await _waitForConnection(e);
            } else {
              // Connected, yet the song's host does not answer.
              if (++e.unreachable > unreachableLimit) {
                return _stop(e, RecoveryStop.unreachable);
              }
              await _sleep(e, _backoff(e.unreachable));
            }
          case PlaybackFailure.unknown:
            if (e.unknown < _unknownRetries) {
              await _sleep(e, _backoff(++e.unknown));
            } else {
              badSource = true;
            }
          case PlaybackFailure.corrupt:
            badSource = true;
          case PlaybackFailure.expired:
            break;
        }
        if (!_isLive(e)) return;

        final recent = _recentReloads(e.songId);
        // A bad source gets one fresh copy, not a string of them.
        if (badSource && recent.any((r) => r.dropped)) {
          return _stop(e, RecoveryStop.unplayable);
        }
        if (recent.length >= reloadsPerSongPerMinute) {
          if (failure != PlaybackFailure.network) {
            return _stop(e, RecoveryStop.unplayable);
          }
          // The network's fault, not the song's: wait for the budget.
          await _sleep(
              e, recent.first.at.add(_budgetWindow).difference(_now()));
          continue;
        }
        (_reloads[e.songId] ??= []).add((at: _now(), dropped: badSource));

        var used = e.at;
        try {
          final installed = await _host.reload(
            e.songId,
            at: () => used = e.at,
            dropCache: badSource,
            stillWanted: () => _isLive(e),
          );
          // Paused while it loaded: the good source is in, nothing is owed.
          if (installed && _parked?.songId == e.songId) {
            _parked = null;
            _host.stateChanged();
          }
          // A seek that landed while the source was loading.
          if (_isLive(e) && e.at != used) await _host.seek(e.at);
          return;
        } catch (error) {
          e.code = error is PlayerException ? error.code : null;
          e.message = '$error';
        }
      }
    } finally {
      if (identical(_running, e)) {
        _running = null;
        _host.stateChanged();
      }
    }
  }

  Future<PlaybackFailure> _classify(_Episode e) async {
    SourceProbe probe;
    try {
      probe = await _host.probe();
    } catch (_) {
      probe = (isFile: false, status: null);
    }
    return classifyFailure(
      code: e.code,
      message: e.message,
      connected: _host.connected,
      probe: probe,
    );
  }

  void _stop(_Episode e, RecoveryStop why) {
    _running = null;
    var reason = why;
    if (why == RecoveryStop.unplayable) {
      _failedInARow.add(e.songId);
      if (_failedInARow.length >= failedSongsLimit) {
        _failedInARow.clear();
        reason = RecoveryStop.repeatedFailures;
      }
    }
    if (reason == RecoveryStop.unplayable) {
      _gaveUp = (e.epoch, e.songId);
    } else {
      _parked = e;
      _host.pause();
    }
    _host.stateChanged();
    _host.stopped(e.songId, reason);
  }

  List<({DateTime at, bool dropped})> _recentReloads(String songId) {
    final since = _now().subtract(_budgetWindow);
    _reloads.removeWhere((_, list) {
      list.removeWhere((r) => !r.at.isAfter(since));
      return list.isEmpty;
    });
    return _reloads[songId] ?? const [];
  }

  static Duration _backoff(int attempt) =>
      Duration(seconds: math.min(30, 1 << attempt));

  Future<void> _sleep(_Episode e, Duration time) {
    final done = Completer<void>();
    final timer = Timer(time.isNegative ? Duration.zero : time, () {
      if (!done.isCompleted) done.complete();
    });
    e.wake = done;
    return done.future.whenComplete(timer.cancel);
  }

  void _wake(_Episode? e) {
    final wake = e?.wake;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  Future<void> _waitForConnection(_Episode e) async {
    while (_isLive(e) && !_host.connected) {
      final sub = _host.connectivity.listen((up) {
        if (up) _wake(e);
      });
      try {
        // The stream can miss a change, so look again now and then.
        await _sleep(e, _connectionPoll);
      } finally {
        unawaited(sub.cancel());
      }
    }
  }
}

class _Episode {
  _Episode(this.epoch, this.songId, this.at, this.code, this.message);

  final int epoch;
  final String songId;
  Duration at;
  int? code;
  String? message;
  int unknown = 0;
  int unreachable = 0;
  bool asked = false;
  Completer<void>? wake;
}
