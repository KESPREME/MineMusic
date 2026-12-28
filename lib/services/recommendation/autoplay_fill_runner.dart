import 'dart:async';

/// Runs the radio fill for a song: one fill at a time, retried with backoff while the song plays.
///
/// What this replaces: the provider kept the in-flight fill in a field and its own retry called the
/// fill again, which first awaited that field - itself. So the first empty or failed radio response
/// (a flaky network, an empty `next` for a song played from Search) hung the fill forever, left the
/// field set, and every later fill for every later song hung behind it. Autoplay was dead until the
/// app restarted, and the song that ended found nothing queued and stopped.
///
/// Here the retry is a loop inside the one job, so nothing awaits itself. A second request for the
/// same song joins the job; a request for another song cancels the wait between attempts and
/// takes over.
class AutoplayFillRunner {
  AutoplayFillRunner({
    List<Duration> backoff = const <Duration>[
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 12),
    ],
  }) : backoff = List<Duration>.of(backoff);

  /// The waits between attempts: one retry per entry after the first attempt.
  List<Duration> backoff;

  String? _seed;
  Future<bool>? _job;
  Completer<void>? _cancel;

  /// A fill is in flight (an attempt or the wait before the next one).
  bool get isRunning => _job != null;

  /// Runs [attempt] for [seed] until it reports tracks ([true]), the retries are used up, or
  /// [stillWanted] says nobody needs the result any more. Returns whether tracks were found.
  Future<bool> run(
    String seed,
    Future<bool> Function() attempt, {
    bool Function()? stillWanted,
  }) async {
    while (_job != null) {
      if (_seed == seed) return _job!;
      // Several later songs can wait here at once (quick skips), so the job may already be cancelled.
      final cancel = _cancel;
      if (cancel != null && !cancel.isCompleted) cancel.complete();
      await _job!.catchError((Object _) => false);
      // Skipped past while waiting: no request for a song that is gone.
      if (stillWanted != null && !stillWanted()) return false;
    }
    final cancel = Completer<void>();
    final job = _loop(attempt, stillWanted, cancel);
    _seed = seed;
    _cancel = cancel;
    _job = job;
    try {
      return await job;
    } finally {
      if (identical(_job, job)) {
        _job = null;
        _seed = null;
        _cancel = null;
      }
    }
  }

  Future<bool> _loop(
    Future<bool> Function() attempt,
    bool Function()? stillWanted,
    Completer<void> cancel,
  ) async {
    for (var i = 0;; i++) {
      bool found;
      try {
        found = await attempt();
      } catch (_) {
        found = false;
      }
      if (found) return true;
      if (i >= backoff.length || cancel.isCompleted) return false;
      if (stillWanted != null && !stillWanted()) return false;
      await Future.any<void>(<Future<void>>[Future<void>.delayed(backoff[i]), cancel.future]);
      if (cancel.isCompleted) return false;
      if (stillWanted != null && !stillWanted()) return false;
    }
  }
}
