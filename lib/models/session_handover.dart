import 'package:flutter/foundation.dart' show immutable;

/// A transition moved the session from one song to the next on its own.
///
/// Read-only, for the pictures: the bar, the times and the words play their
/// exchange for THIS and for nothing else, so a skip, a previous or a new play
/// keep the behaviour they always had. It is announced once, at the moment the
/// session moves (the native mix's handoff, the two-deck engine's swap), and it
/// stays the latest one until the next: a reader checks [toId] against the song
/// it is showing.
@immutable
class SessionHandover {
  const SessionHandover({
    required this.serial,
    required this.fromId,
    required this.toId,
  });

  /// Tells one handover from the next, also between the same two songs.
  final int serial;

  /// The song that was playing.
  final String fromId;

  /// The song the session is on now.
  final String toId;
}
