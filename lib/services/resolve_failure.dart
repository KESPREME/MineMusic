/// One source that had no playable link for a song, and why.
///
/// [reason] goes to the log: keep it short, with no address, id, cookie or token.
class ResolveFailure implements Exception {
  const ResolveFailure(
    this.client, {
    this.status,
    required this.reason,
    this.aboutTheSong = false,
    this.refusedSession = false,
    this.refusedConnection = false,
  });

  final String client;

  /// The HTTP status, when the answer itself was refused.
  final int? status;
  final String reason;

  /// Removed, region-locked and the like: the song's fault, not the source's.
  final bool aboutTheSong;

  /// The session id the request carried was refused: a new one is wanted.
  final bool refusedSession;

  /// The connection the request went over was refused: a new one is wanted.
  final bool refusedConnection;

  @override
  String toString() => 'client=$client'
      '${status == null ? '' : ' status=$status'} reason=$reason';
}
