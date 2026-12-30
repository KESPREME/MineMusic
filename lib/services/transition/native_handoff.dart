// What the listener sees while a NATIVE mix sits between its handoff and the player's own splice.
//
// The sink renders the incoming song inside the OUTGOING item's tail, and the player moves to the
// clipped incoming item only when the outgoing one ends. Until then the player's clock is the
// outgoing song's: it ran into -0:00 and stayed there while the new song was audible. The two-deck
// engine swaps the session at its handoff; the native path now shows [NativeHandoff]'s clock until
// the player really is on the incoming item.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'mix_plan.dart';

/// Positions are song time (ms), the clock the scrubber uses.
@immutable
class NativeHandoff {
  const NativeHandoff({
    required this.outgoingId,
    required this.incomingId,
    required this.takeoverMs,
    required this.cueMs,
    required this.resumeMs,
    required this.mixMs,
    required this.incomingDurationMs,
    this.outgoingDurationMs = 0,
    this.inRate = MixEnvelope.empty,
  });

  final String outgoingId;
  final String incomingId;

  /// The outgoing song's position where the renderer took over (mix time 0).
  final int takeoverMs;

  /// The incoming song's position at mix time 0, and where the clipped item starts (mix end).
  final int cueMs;
  final int resumeMs;

  /// How long the renderer plays the mix on the outgoing clock, ms.
  final int mixMs;

  /// The incoming song's length, ms (0 when unknown).
  final int incomingDurationMs;

  /// The outgoing song's length, ms (0 when unknown).
  final int outgoingDurationMs;

  /// How much of the mix is still to come when the outgoing song's file ends (0 when it does not end
  /// first, or nobody knows): the player is on the incoming item by then, and its clock starts at
  /// [resumeMs], this much AHEAD of what is heard, until the splice puts it right.
  int get overhangMs {
    if (outgoingDurationMs <= 0 || mixMs <= 0) return 0;
    final over = takeoverMs + mixMs - outgoingDurationMs;
    return over > 0 ? over : 0;
  }

  /// The outgoing item's clock when the player, already on the incoming item, says [incoming].
  Duration outgoingPosition(Duration incoming) =>
      incoming + _songTime(outgoingDurationMs) - _songTime(resumeMs);

  /// The plan's speed of the incoming song over mix time (empty = 1).
  final MixEnvelope inRate;

  /// The incoming song's length, or zero when unknown.
  Duration get incomingDuration => _songTime(incomingDurationMs);

  /// The incoming song's position when the outgoing item is at [outgoing]. The player's clock counts
  /// emitted frames, so what has passed since the takeover is mix time: the position is the cue plus
  /// the integral of [inRate], then on at normal speed through the outgoing item's trailing frames.
  /// The integral is scaled to end on [resumeMs] (the renderer's own number, equal to it but for
  /// rounding), so the splice never steps.
  Duration incomingPosition(Duration outgoing) {
    final t = outgoing.inMilliseconds - takeoverMs;
    if (t <= 0) return _songTime(cueMs);
    if (mixMs <= 0) return _songTime(resumeMs + t);
    if (t >= mixMs) return _songTime(resumeMs + t - mixMs);
    final share = inRate.integralTo(t.toDouble(), whenEmpty: 1) /
        inRate.integralTo(mixMs.toDouble(), whenEmpty: 1);
    return _songTime(cueMs + ((resumeMs - cueMs) * share).round());
  }
}

/// Holds the handoff in force and maps the player's readings through it.
///
/// "In force" lasts while the player is still on the outgoing item. It then moves to the clipped
/// incoming item, but its clock is not on the sound yet: the sink splices about a second later, and
/// until then the reading is off by what the outgoing file had left after the mix (behind, 0.3 s to
/// over 1 s), or, for a mix that outlasts the file ([NativeHandoff.overhangMs]), ahead by that much.
/// The view holds the reading on the sound until it sees the player's clock step there, for
/// [settleMs] of song at most; then, or on anything that is not one of the two items (a new window, a
/// skip), the handoff is dropped and readings pass as they are.
///
/// Whatever moves the shown position by more than the song itself did in that time is told to
/// [onCorrection]: the lyric clock may only take it as a jump.
class NativeHandoffView {
  NativeHandoffView({int Function()? nowMs, this.onCorrection}) : _nowMs = nowMs ?? _monotonic();

  /// The sink tells the delegate about a step over this (MixAudioSink.JUMP_US); a smaller one never
  /// reaches the player's clock, so there is nothing to wait for.
  static const int minStepMs = 100;

  /// A shown position that moved this far from where time alone put it is a correction.
  static const int announceMs = 60;

  /// How much song the splice is waited for past the point it is due from.
  static const int settleMs = 2000;

  /// Readings further apart than this had something in between (a pause): time says nothing then.
  static const int _maxGapMs = 1500;

  static int Function() _monotonic() {
    final watch = Stopwatch()..start();
    return () => watch.elapsedMilliseconds;
  }

  final int Function() _nowMs;

  /// Called with the shown position when it jumped.
  final void Function(Duration position)? onCorrection;

  NativeHandoff? _handoff;

  /// The player is on the incoming item.
  bool _left = false;

  /// The reading is still being mapped onto the sound.
  bool _holding = false;

  /// The reading at which the wait for the splice ends.
  int? _endRawMs;

  // The last reading seen and what was shown for it.
  int? _rawMs;
  int _shownMs = 0;
  int _atMs = 0;

  /// Whether a mix is still being seen through: the player's clock may yet step.
  bool get watching => _handoff != null;

  /// The handoff whose mapping is in force, or null once readings pass as they are.
  NativeHandoff? get handoff => !_left || _holding ? _handoff : null;

  void begin(NativeHandoff handoff) {
    clear();
    _handoff = handoff;
  }

  void clear() {
    _handoff = null;
    _left = false;
    _holding = false;
    _endRawMs = null;
    _rawMs = null;
  }

  /// Whether the incoming song's clock is shown for the OUTGOING item, [playerId] being the window
  /// item the player is on.
  bool active(String? playerId) {
    final h = _handoff;
    if (h == null) return false;
    if (playerId == null) return !_left;
    if (playerId == h.outgoingId && !_left) return true;
    // Nothing was ever shown, another item, or back to the outgoing one: all real changes.
    if (playerId != h.incomingId || _rawMs == null) {
      clear();
    } else if (!_left) {
      _left = true;
      _holding = true;
      // The player's next reading is the new item's, whatever its number.
      _rawMs = -1;
    }
    return false;
  }

  /// What to show for [raw]. Every listener of the position maps the same reading through here, so
  /// asking again for it changes nothing.
  Duration position(Duration raw, String? playerId, {bool playing = true}) {
    final outgoing = active(playerId);
    final h = _handoff;
    if (h == null) return raw;
    final rawMs = raw.inMilliseconds;
    if (rawMs == _rawMs) return _songTime(_shownMs);
    final now = _nowMs();
    if (outgoing || !_left) return _keep(rawMs, h.incomingPosition(raw).inMilliseconds, now);

    // On the incoming item. Where time alone puts the song since the last reading:
    final gap = now - _atMs;
    final expected = _shownMs + (playing && gap <= _maxGapMs ? gap : 0);
    final first = _endRawMs == null;
    final end = _endRawMs ??= math.max(rawMs, h.resumeMs + h.overhangMs) + settleMs;
    var shown = rawMs;
    if (_holding) {
      final corrected = h.incomingPosition(h.outgoingPosition(raw)).inMilliseconds;
      // Over when there is nothing to correct, when the reading itself is where the song is due
      // (the clock has stepped), or when the splice has had its time.
      _holding = h.outgoingDurationMs > 0 &&
          (corrected - rawMs).abs() >= minStepMs &&
          (corrected - expected).abs() < (rawMs - expected).abs() &&
          rawMs < end;
      if (_holding) shown = corrected;
    }
    _keep(rawMs, shown, now);
    if (rawMs >= end) clear();
    // (With the outgoing length unknown there is no telling what the first reading is off by: it
    // is not announced, only the step that follows it.)
    final blind = first && h.outgoingDurationMs <= 0;
    if (!blind && (shown - expected).abs() > announceMs) onCorrection?.call(_songTime(shown));
    return _songTime(shown);
  }

  Duration _keep(int rawMs, int shownMs, int now) {
    _rawMs = rawMs;
    _atMs = now;
    return _songTime(_shownMs = shownMs);
  }
}

Duration _songTime(int ms) => Duration(microseconds: ms * Duration.microsecondsPerMillisecond);
