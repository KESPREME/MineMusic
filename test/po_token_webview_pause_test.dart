import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/potoken/po_token_webview.dart';

class _FakeOps implements PoTokenWebViewOps {
  final List<String> log = [];
  Object? pauseError;
  Object? resumeError;
  late PoTokenWebGenerator generator;

  /// When true, a mint is answered right after its script is evaluated.
  bool autoAnswer = true;

  int get pauses => log.where((e) => e == 'pause').length;
  int get resumes => log.where((e) => e == 'resume').length;

  @override
  Future<void> pause() async {
    log.add('pause');
    if (pauseError != null) throw pauseError!;
  }

  @override
  Future<void> resume() async {
    log.add('resume');
    if (resumeError != null) throw resumeError!;
  }

  @override
  Future<void> evaluate(String source) async {
    log.add('evaluate');
    final match = RegExp(r'var requestKey = "([^"]+)"').firstMatch(source);
    if (autoAnswer && match != null) {
      await generator
          .debugOnJsCall(['onObtainPoTokenResult', match.group(1), '1,2,3']);
    }
  }
}

/// A generator whose BotGuard session just became ready (as `onMinterCreated`
/// does in production).
Future<(PoTokenWebGenerator, _FakeOps)> _readyGenerator() async {
  final ops = _FakeOps();
  final gen = PoTokenWebGenerator.forTesting(ops);
  ops.generator = gen;
  await gen.debugOnJsCall(['onMinterCreated']);
  return (gen, ops);
}

const _delay = Duration(seconds: 2);
const _almost = Duration(milliseconds: 1999);
const _tick = Duration(milliseconds: 2);

void main() {
  test('a session is rebuilt once it is 6 hours old, not before', () async {
    var now = DateTime(2026);
    var starts = 0;
    final ops = _FakeOps();
    late final PoTokenWebGenerator gen;
    gen = PoTokenWebGenerator.forTesting(
      ops,
      now: () => now,
      start: () async {
        starts++;
        unawaited(gen.debugOnJsCall(['onMinterCreated']));
      },
    );
    ops.generator = gen;

    await gen.ensureReady();
    now = now.add(const Duration(hours: 5, minutes: 59));
    await gen.ensureReady();
    expect(starts, 1);

    now = now.add(const Duration(minutes: 1));
    expect(await gen.generate('video'), isNotEmpty);
    expect(starts, 2);
    await gen.dispose();
  });

  testWidgets('pauses the WebView 2 s after BotGuard is ready', (t) async {
    final (_, ops) = await _readyGenerator();
    await t.pump(_almost);
    expect(ops.pauses, 0);
    await t.pump(_tick);
    expect(ops.pauses, 1);
  });

  testWidgets('pauses once, 2 s after a mint completes', (t) async {
    final (gen, ops) = await _readyGenerator();
    await t.pump(_delay);
    expect(ops.pauses, 1);

    final token = gen.generate('abc');
    await t.pump();
    expect(await token, isNotEmpty);
    expect(ops.resumes, 1);
    expect(ops.log.last, 'evaluate');
    await t.pump(_almost);
    expect(ops.pauses, 1);
    await t.pump(_tick);
    expect(ops.pauses, 2);
  });

  testWidgets('back-to-back mints resume once and pause once afterwards',
      (t) async {
    final (gen, ops) = await _readyGenerator();
    await t.pump(_delay);
    ops.log.clear();

    await gen.generate('visitor');
    await t.pump(const Duration(milliseconds: 500));
    await gen.generate('video');

    expect(ops.resumes, 1);
    expect(ops.pauses, 0);
    await t.pump(_delay);
    expect(ops.log, ['resume', 'evaluate', 'evaluate', 'pause']);
  });

  testWidgets('a mint while paused resumes before it evaluates', (t) async {
    final (gen, ops) = await _readyGenerator();
    await t.pump(_delay);
    ops.log.clear();

    await gen.generate('abc');
    expect(ops.log, ['resume', 'evaluate']);
    await gen.dispose();
  });

  testWidgets('does not pause while a request is still pending', (t) async {
    final (gen, ops) = await _readyGenerator();
    await t.pump(_delay);
    ops.log.clear();
    ops.autoAnswer = false;

    Object? error;
    gen.generate('abc').then<void>((_) {}, onError: (Object e) {
      error = e;
    });
    await t.pump(const Duration(seconds: 10));
    expect(ops.pauses, 0);
    // The 15 s generate timeout fires; the 2 s debounce then pauses.
    await t.pump(const Duration(seconds: 5));
    expect(error, isNotNull);
    await t.pump(_delay);
    expect(ops.pauses, 1);
    await gen.dispose();
  });

  testWidgets('dispose cancels the pending pause', (t) async {
    final (gen, ops) = await _readyGenerator();
    await gen.dispose();
    await t.pump(const Duration(seconds: 10));
    expect(ops.pauses, 0);
  });

  testWidgets('a failing pause is swallowed and the mint still runs',
      (t) async {
    final (gen, ops) = await _readyGenerator();
    ops.pauseError = Exception('pause failed');
    await t.pump(_delay);
    expect(ops.pauses, 1);

    expect(await gen.generate('abc'), isNotEmpty);
    expect(ops.log, ['pause', 'evaluate']);
    await gen.dispose(); // cancels the pause timer the mint scheduled
  });

  testWidgets('a failing resume is swallowed and the mint still runs',
      (t) async {
    final (gen, ops) = await _readyGenerator();
    await t.pump(_delay);
    ops.resumeError = Exception('resume failed');

    expect(await gen.generate('abc'), isNotEmpty);
    expect(ops.log, ['pause', 'resume', 'evaluate']);
    await gen.dispose();
  });

  testWidgets('a set-up that fails once is tried again by the next request', (t) async {
    final ops = _FakeOps();
    var starts = 0;
    late final PoTokenWebGenerator gen;
    gen = PoTokenWebGenerator.forTesting(ops, start: () async {
      if (++starts == 1) throw Exception('no network');
      await gen.debugOnJsCall(['onMinterCreated']);
    });
    await expectLater(gen.ensureReady(), throwsException);
    await gen.ensureReady();
    expect(gen.isReady, isTrue);
    expect(starts, 2);
    await gen.dispose();
  });

  testWidgets('a set-up the page reports as failed is not taken for ready', (t) async {
    final ops = _FakeOps();
    var starts = 0;
    late final PoTokenWebGenerator gen;
    gen = PoTokenWebGenerator.forTesting(ops, start: () async {
      await gen.debugOnJsCall(
          ++starts == 1 ? ['onJsInitializationError', 'bad'] : ['onMinterCreated']);
    });
    await expectLater(gen.ensureReady(), throwsException);
    expect(gen.isReady, isFalse);
    await gen.ensureReady();
    expect(starts, 2);
    await gen.dispose();
  });

  testWidgets('two requests at once share one set-up', (t) async {
    final ops = _FakeOps();
    var starts = 0;
    late final PoTokenWebGenerator gen;
    gen = PoTokenWebGenerator.forTesting(ops, start: () async {
      starts++;
      await gen.debugOnJsCall(['onMinterCreated']);
    });
    await Future.wait([gen.ensureReady(), gen.ensureReady()]);
    expect(starts, 1);
    await gen.dispose();
  });
}
