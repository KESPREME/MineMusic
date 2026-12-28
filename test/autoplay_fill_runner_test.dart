import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/recommendation/autoplay_fill_runner.dart';

const _short = Duration(milliseconds: 10);

void main() {
  AutoplayFillRunner make({int retries = 3}) =>
      AutoplayFillRunner(backoff: List.filled(retries, _short));

  test('retries an empty answer with backoff and stops at the first one that finds tracks', () async {
    final runner = make();
    var calls = 0;
    final found = await runner.run('a', () async => ++calls == 3);
    expect(found, isTrue);
    expect(calls, 3);
    expect(runner.isRunning, isFalse);
  });

  test('a throwing attempt counts as empty, and the retries are bounded', () async {
    final runner = make(retries: 2);
    var calls = 0;
    final found = await runner.run('a', () async {
      calls++;
      throw StateError('network');
    });
    expect(found, isFalse);
    expect(calls, 3, reason: 'the first attempt and one per backoff entry');
    expect(runner.isRunning, isFalse, reason: 'a failed fill does not block the next one');
  });

  test('the end of the song asks while the fill is in flight: it joins that fill and gets its result', () async {
    final runner = make();
    final gate = Completer<bool>();
    final first = runner.run('a', () => gate.future);
    var secondAttempts = 0;
    final second = runner.run('a', () async {
      secondAttempts++;
      return true;
    });
    gate.complete(true);
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(secondAttempts, 0, reason: 'one request, not two');
  });

  test('a fill for another song takes over and stops the old song\'s retries', () async {
    final runner = AutoplayFillRunner(backoff: const [Duration(seconds: 30)]);
    var oldCalls = 0;
    final old = runner.run('a', () async {
      oldCalls++;
      return false;
    });
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final next = runner.run('b', () async => true);
    expect(await next, isTrue);
    expect(await old, isFalse);
    expect(oldCalls, 1, reason: 'it did not wait out its 30 s backoff');
  });

  test('nobody wants the result any more: no more attempts', () async {
    final runner = make();
    var calls = 0;
    var wanted = true;
    final found = await runner.run('a', () async {
      calls++;
      wanted = false;
      return false;
    }, stillWanted: () => wanted);
    expect(found, isFalse);
    expect(calls, 1);
  });

  test('a retry never waits on its own job (the hang this class replaced)', () async {
    final runner = make();
    var calls = 0;
    final found = await runner.run('a', () async => ++calls == 2).timeout(const Duration(seconds: 5));
    expect(found, isTrue);
  });

  test('quick skips: many songs waiting on one fill do not break it, and only the last one asks', () async {
    final runner = make();
    var current = 'a';
    final gate = Completer<bool>();
    final asked = <String>[];
    Future<bool> ask(String id) => runner.run(id, () async {
          asked.add(id);
          return id == 'a' ? await gate.future : true;
        }, stillWanted: () => current == id);
    final all = <Future<bool>>[ask('a')];
    for (final id in ['b', 'c', 'd', 'e']) {
      current = id;
      all.add(ask(id));
    }
    gate.complete(false);
    expect(await Future.wait(all), [false, false, false, false, true]);
    expect(asked, ['a', 'e']);
    expect(runner.isRunning, isFalse);
  });
}
