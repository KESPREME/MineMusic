// What the listener sees while a NATIVE mix sits between its handoff and the player's own splice.
//
// The sink renders the incoming song inside the OUTGOING item's tail, and the player moves to the
// clipped incoming item only when the outgoing one ends. Until then the player's clock is the
// outgoing song's: it ran into -0:00 and stayed there while the new song was audible. The two-deck
// engine swaps the session at its handoff; the native path now shows [NativeHandoff]'s clock until
// the player really is on the incoming item.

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
/// "In force" lasts while the player is still on the outgoing item. Once it reports the incoming
/// item (the splice), or anything that is not the outgoing item (a new window, a skip), the real
/// clock is right again and the handoff is dropped. One exception: a mix that outlasts the outgoing
/// song's file ([NativeHandoff.overhangMs]) goes on while the player is already on the incoming item, and
/// its clock runs ahead of the sound until the splice; it is taken back by that much until then.
class NativeHandoffView {
  /// A mix that outlasts the outgoing file by less than this is not worth correcting for.
  static const int minOverhangMs = 150;

  NativeHandoff? _handoff;
  Duration? _shown;

  NativeHandoff? get handoff => _handoff;

  void begin(NativeHandoff handoff) {
    _handoff = handoff;
    _shown = null;
  }

  void clear() {
    _handoff = null;
    _shown = null;
  }

  bool _overhanging(NativeHandoff h, String? playerId) =>
      playerId == h.incomingId && _shown != null && h.overhangMs >= minOverhangMs;

  /// Whether the incoming song's clock is shown now, [playerId] being the window item the player is on.
  bool active(String? playerId) {
    final h = _handoff;
    if (h == null) return false;
    if (playerId != null && playerId != h.outgoingId) {
      if (!_overhanging(h, playerId)) clear();
      return false;
    }
    return true;
  }

  Duration position(Duration raw, String? playerId) {
    if (active(playerId)) return _shown = _handoff!.incomingPosition(raw);
    final h = _handoff;
    final shown = _shown;
    if (h == null || shown == null) return raw;
    // The splice steps the player's clock back onto the sound: from then on the reading as it is
    // carries on from what was shown, and the corrected one does not.
    final corrected = h.incomingPosition(h.outgoingPosition(raw));
    if ((corrected - shown).abs() <= (raw - shown).abs()) return _shown = corrected;
    clear();
    return raw;
  }
}

Duration _songTime(int ms) => Duration(microseconds: ms * Duration.microsecondsPerMillisecond);
