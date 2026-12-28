import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import '../test_driver/perf_guard.dart';

void main() {
  test('an error nothing awaits is logged and the body goes on', () async {
    final log = PerfErrorLog();
    final result = await runKeepingAsyncErrors(() async {
      unawaited(Future<void>.error(StateError('boom')));
      Timer.run(() => throw ArgumentError('later'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return 7;
    }, log);
    expect(result, 7);
    final line = log.take()!;
    expect(line, contains('boom'));
    expect(line, contains('later'));
    expect(log.take(), isNull, reason: 'taken errors are not reported twice');
  });

  test('what the body throws still comes out', () async {
    final log = PerfErrorLog();
    await expectLater(
      runKeepingAsyncErrors<void>(() async => throw StateError('mine'), log),
      throwsStateError,
    );
    expect(log.take(), isNull);
  });

  test('repeats are counted and only the first line kept', () {
    final log = PerfErrorLog()
      ..add('bad\nstack here')
      ..add('bad\nother stack')
      ..add('worse');
    expect(log.take(), 'bad (x2); worse');
  });
}
