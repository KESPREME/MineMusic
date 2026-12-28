/// Keeps the harness alive when the app throws while a scenario runs.
///
/// In a `testWidgets` body an uncaught async error ends the test at once, so one
/// bug in the app loses every scenario after it. Run the whole body in
/// [runKeepingAsyncErrors] instead: an uncaught error is written down and the run
/// goes on, and the harness turns what was written down into error rows.
///
/// No Flutter imports, so `test/perf_guard_test.dart` can drive it directly.
library;

import 'dart:async';

/// The errors seen since the last [take].
class PerfErrorLog {
  final List<String> _errors = <String>[];

  void add(Object error) => _errors.add('$error'.split('\n').first);

  /// One line naming what happened since the last call, or null when nothing
  /// did. Repeats of one message are counted, not listed.
  String? take() {
    if (_errors.isEmpty) return null;
    final count = <String, int>{};
    for (final e in _errors) {
      count[e] = (count[e] ?? 0) + 1;
    }
    _errors.clear();
    return <String>[
      for (final e in count.entries) e.value == 1 ? e.key : '${e.key} (x${e.value})',
    ].join('; ');
  }
}

/// Runs [body] in one zone of its own. An error nothing awaited goes to [log]; an
/// error [body] itself throws still comes out of the returned future.
Future<T> runKeepingAsyncErrors<T>(
  Future<T> Function() body,
  PerfErrorLog log, {
  void Function(Object error, StackTrace stack)? onError,
}) {
  final done = Completer<T>();
  runZonedGuarded(() async {
    try {
      done.complete(await body());
    } catch (e, st) {
      done.completeError(e, st);
    }
  }, (e, st) {
    log.add(e);
    onError?.call(e, st);
  });
  return done.future;
}
