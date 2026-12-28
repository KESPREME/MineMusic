// The recovery state machine over a scripted player, on fake time.

import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/playback/playback_recovery.dart';

class _Host implements RecoveryHost {
  @override
  int epoch = 1;
  @override
  String? songId = 'a';
  @override
  Duration position = const Duration(seconds: 42);
  @override
  bool playWanted = true;
  @override
  bool connected = true;

  final network = StreamController<bool>.broadcast();
  @override
  Stream<bool> get connectivity => network.stream;

  SourceProbe answer = (isFile: false, status: 403);
  @override
  Future<SourceProbe> probe() async => answer;

  /// (song, position, cache dropped) for every source installed.
  final loads = <(String, Duration, bool)>[];
  int attempts = 0;

  /// Thrown by reload while set.
  Object? reloadError;
  Completer<void>? gate;

  @override
  Future<bool> reload(String id,
      {required Duration Function() at,
      required bool dropCache,
      required bool Function() stillWanted}) async {
    attempts++;
    final held = gate;
    if (held != null) await held.future;
    if (!ignoreCancel && !stillWanted()) return false;
    if (reloadError != null) throw reloadError!;
    loads.add((id, at(), dropCache));
    return true;
  }

  /// The source was already being installed when it was cancelled.
  bool ignoreCancel = false;

  final seeks = <Duration>[];
  @override
  Future<void> seek(Duration to) async => seeks.add(to);

  int pauses = 0;
  @override
  void pause() {
    pauses++;
    playWanted = false;
  }

  @override
  void stateChanged() {}

  final stops = <(String, RecoveryStop)>[];
  @override
  void stopped(String id, RecoveryStop why) => stops.add((id, why));

  void connect() {
    connected = true;
    network.add(true);
  }
}

void main() {
  const at = Duration(seconds: 42);

  void run(void Function(FakeAsync time, _Host host, PlaybackRecovery r) body) {
    fakeAsync((time) {
      final host = _Host();
      final clock = time.getClock(DateTime(2027));
      final r = PlaybackRecovery(host, now: clock.now);
      body(time, host, r);
      r.cancel();
      time.flushTimers();
      expect(time.pendingTimers, isEmpty);
    });
  }

  void tick(FakeAsync time, [int seconds = 0]) {
    time.elapse(Duration(seconds: seconds));
    time.flushMicrotasks();
  }

  test('the probe decides what kind of failure it was', () {
    PlaybackFailure of(int? status,
            {bool connected = true,
            bool isFile = false,
            int? code = 0,
            String? message = 'Source error'}) =>
        classifyFailure(
            code: code,
            message: message,
            connected: connected,
            probe: (isFile: isFile, status: status));

    expect(of(403), PlaybackFailure.expired);
    expect(of(410), PlaybackFailure.expired);
    expect(of(null), PlaybackFailure.network);
    expect(of(200, connected: false), PlaybackFailure.network);
    expect(of(null, isFile: true), PlaybackFailure.corrupt);
    expect(of(206, code: 1), PlaybackFailure.corrupt);
    expect(of(206, message: 'UnrecognizedInputFormatException'),
        PlaybackFailure.corrupt);
    // A good URL and a bare "Source error": could be anything.
    expect(of(206), PlaybackFailure.unknown);
    expect(of(500), PlaybackFailure.unknown);
  });

  test('an expired link is replaced at once, at the same position', () {
    run((time, host, r) {
      r.onError(code: 0);
      expect(r.holding, isTrue);
      tick(time);
      expect(host.loads, [('a', at, false)]);
      expect(r.holding, isFalse);
    });
  });

  test('without a network it waits, then resumes by itself', () {
    run((time, host, r) {
      host
        ..connected = false
        ..answer = (isFile: false, status: null);
      r.onError();
      tick(time, 600);
      expect(host.attempts, 0);
      expect(r.holding, isTrue);

      host.answer = (isFile: false, status: 206);
      host.connect();
      tick(time, 5);
      expect(host.loads, [('a', at, false)]);
    });
  });

  test('a pause while waiting stops the work; play brings the song back', () {
    run((time, host, r) {
      host.connected = false;
      r.onError();
      tick(time, 5);
      host.playWanted = false;
      r.onPaused();
      host.connect();
      tick(time, 600);
      expect(host.attempts, 0);
      expect(time.pendingTimers, isEmpty);
      expect(r.holding, isTrue);

      host.playWanted = true;
      expect(r.onResume(), isTrue);
      tick(time);
      expect(host.loads, [('a', at, false)]);
    });
  });

  test('play loads a fresh source at once, without a backoff', () {
    run((time, host, r) {
      host
        ..answer = (isFile: false, status: 206)
        ..playWanted = false;
      r.onError();
      host.playWanted = true;
      r.onResume();
      tick(time);
      expect(host.loads, [('a', at, false)]);
    });
  });

  test('an error while already paused waits for play', () {
    run((time, host, r) {
      host.playWanted = false;
      r.onError();
      tick(time, 60);
      expect(host.attempts, 0);
      expect(r.holding, isTrue);
    });
  });

  test('a song given up stays given up until the player moves', () {
    run((time, host, r) {
      host
        ..answer = (isFile: true, status: null)
        ..reloadError = StateError('gone');
      r.onError();
      tick(time, 1);
      r.cancel(forget: false); // another song asked for, not yet loaded
      r.onError();
      tick(time, 1);
      expect(host.stops, hasLength(1), reason: 'one skip, not two');
    });
  });

  test('a skip, a stop or a new window ends it', () {
    run((time, host, r) {
      host.connected = false;
      r.onError();
      tick(time, 1);
      r.cancel();
      host.connect();
      tick(time, 600);
      expect(host.attempts, 0);
    });
  });

  test('it never installs over another song or another window', () {
    for (final move in <void Function(_Host)>[
      (h) => h.songId = 'b',
      (h) => h.epoch++,
    ]) {
      run((time, host, r) {
        host
          ..answer = (isFile: false, status: 500) // backs off first
          ..connected = true;
        r.onError();
        tick(time, 1);
        move(host);
        tick(time, 600);
        expect(host.attempts, 0);
      });
      run((time, host, r) {
        host.gate = Completer<void>();
        r.onError();
        tick(time);
        move(host);
        host.gate!.complete();
        tick(time, 600);
        expect(host.loads, isEmpty);
        expect(r.holding, isFalse);
      });
    }
  });

  test('a bad source gets one fresh copy, then is skipped', () {
    run((time, host, r) {
      host.answer = (isFile: false, status: 206);
      r.onError(code: 1);
      tick(time);
      expect(host.loads, [('a', at, true)], reason: 'the cache is dropped');

      r.onError(code: 1);
      tick(time);
      expect(host.loads, hasLength(1));
      expect(host.stops, [('a', RecoveryStop.unplayable)]);

      // A late report of the same failure changes nothing.
      r.onError(code: 1);
      tick(time, 60);
      expect(host.stops, hasLength(1));
    });
  });

  test('an unexplained error backs off, then is treated as a bad source', () {
    run((time, host, r) {
      host
        ..answer = (isFile: false, status: 500)
        ..reloadError = StateError('nope');
      r.onError();
      tick(time);
      expect(host.attempts, 0);
      tick(time, 2);
      expect(host.attempts, 1);
      tick(time, 4);
      // The second retry, then at once the one fresh copy.
      expect(host.attempts, 3);
      tick(time, 600);
      expect(host.attempts, 3);
      expect(host.stops, [('a', RecoveryStop.unplayable)]);
      expect(r.holding, isFalse, reason: 'nothing stays latched');
    });
  });

  test('a song gets a few reloads a minute, no more', () {
    run((time, host, r) {
      for (var i = 0; i < 3; i++) {
        r.onError();
        tick(time, 1);
      }
      expect(host.loads, hasLength(3));
      r.onError();
      tick(time, 1);
      expect(host.loads, hasLength(3));
      expect(host.stops, [('a', RecoveryStop.unplayable)]);
    });
    run((time, host, r) {
      for (var i = 0; i < 4; i++) {
        r.onError();
        tick(time, 61);
      }
      expect(host.loads, hasLength(4), reason: 'spread out, they are fine');
      expect(host.stops, isEmpty);
    });
  });

  test('three failing songs in a row pause instead of racing on', () {
    run((time, host, r) {
      host
        ..answer = (isFile: true, status: null)
        ..reloadError = StateError('gone');
      for (final song in ['a', 'b', 'c']) {
        host.songId = song;
        host.epoch++;
        r.cancel();
        r.onError();
        tick(time, 1);
      }
      expect(host.stops.map((s) => s.$2), [
        RecoveryStop.unplayable,
        RecoveryStop.unplayable,
        RecoveryStop.repeatedFailures,
      ]);
      expect(host.pauses, 1);
      expect(r.holding, isTrue, reason: 'play tries this song again');
    });
  });

  test('a song that plays for a while ends the run of failures', () {
    run((time, host, r) {
      host
        ..answer = (isFile: true, status: null)
        ..reloadError = StateError('gone');
      for (final song in ['a', 'b', 'c', 'd']) {
        host.songId = song;
        host.epoch++;
        r.cancel();
        if (song == 'c') {
          r.onProgress('good', Duration.zero);
          r.onProgress('good', const Duration(seconds: 6));
        }
        r.onError();
        tick(time, 1);
      }
      expect(host.stops.map((s) => s.$2).toSet(), {RecoveryStop.unplayable});
    });
  });

  test('a host that stays out of reach pauses, keeping the song', () {
    run((time, host, r) {
      host
        ..answer = (isFile: false, status: null)
        ..reloadError = StateError('unreachable');
      r.onError();
      tick(time, 600);
      expect(host.stops, [('a', RecoveryStop.unreachable)]);
      expect(host.pauses, 1);
      expect(r.holding, isTrue);
      expect(r.heldPosition, at);
    });
  });

  test('a pause while the fresh source loads leaves nothing owed', () {
    run((time, host, r) {
      host
        ..gate = Completer<void>()
        ..ignoreCancel = true;
      r.onError();
      tick(time);
      r.onPaused();
      host.gate!.complete();
      tick(time);
      expect(host.loads, hasLength(1));
      expect(r.holding, isFalse);
      expect(r.onResume(), isFalse, reason: 'a plain play will do');
    });
  });

  test('a seek while held moves where it resumes', () {
    run((time, host, r) {
      host.connected = false;
      r.onError();
      tick(time, 1);
      expect(r.onSeek(const Duration(seconds: 90)), isTrue);
      host.connect();
      tick(time, 5);
      expect(host.loads, [('a', const Duration(seconds: 90), false)]);
      expect(r.onSeek(Duration.zero), isFalse, reason: 'nothing held now');
    });
  });
}
