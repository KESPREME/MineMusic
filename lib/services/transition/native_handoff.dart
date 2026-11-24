// What the listener sees while a NATIVE mix sits between its handoff and the player's own splice.
//
// The sink renders the incoming song inside the OUTGOING item's tail, and the player moves to the
// clipped incoming item only when the outgoing one ends. Until then the player's clock is the
// outgoing song's: it ran into -0:00 and stayed there while the new song was audible. The two-deck
// engine swaps the session at its handoff; the native path now shows [NativeHandoff]'s clock until
// the player really is on the incoming item.

import 'package:flutter/foundation.dart';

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

  /// The incoming song's length, or zero when unknown.
  Duration get incomingDuration => _songTime(incomingDurationMs);

  /// The incoming song's position when the outgoing item is at [outgoing]: cue to resume across
  /// the mix, then on at normal speed through the outgoing item's trailing frames.
  Duration incomingPosition(Duration outgoing) {
    final t = outgoing.inMilliseconds - takeoverMs;
    if (t <= 0) return _songTime(cueMs);
    if (mixMs <= 0) return _songTime(resumeMs + t);
    if (t >= mixMs) return _songTime(resumeMs + t - mixMs);
    return _songTime(cueMs + ((resumeMs - cueMs) * t / mixMs).round());
  }
}

/// Holds the handoff in force and maps the player's readings through it.
///
/// "In force" lasts while the player is still on the outgoing item. Once it reports the incoming
/// item (the splice), or anything that is not the outgoing item (a new window, a skip), the real
/// clock is right again and the handoff is dropped.
class NativeHandoffView {
  NativeHandoff? _handoff;

  NativeHandoff? get handoff => _handoff;

  void begin(NativeHandoff handoff) => _handoff = handoff;

  void clear() => _handoff = null;

  /// Whether the incoming song's clock is shown now, [playerId] being the window item the player is on.
  bool active(String? playerId) {
    final h = _handoff;
    if (h == null) return false;
    if (playerId != null && playerId != h.outgoingId) {
      _handoff = null;
      return false;
    }
    return true;
  }

  Duration position(Duration raw, String? playerId) =>
      active(playerId) ? _handoff!.incomingPosition(raw) : raw;
}

Duration _songTime(int ms) => Duration(microseconds: ms * Duration.microsecondsPerMillisecond);
