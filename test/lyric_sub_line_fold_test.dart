import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/lyrics/lyric_sub_line.dart';
import 'package:music_streaming_app/services/lyrics/lyrics_translation_service.dart';

/// THE TIMING SOURCE OF THE TRANSLATION FOLD.
///
/// The sub-line opens over [subLineOpenMs] and closes over [subLineCloseMs], on a
/// linear curve. A 16 ms timer still drives the notifications, but the progress
/// comes from real elapsed time, so a late timer (a slow frame, a busy isolate)
/// does not stretch the fold, and a 120 Hz screen is not stepped in fixed 16 ms
/// chunks. Only the clock changed: the curve, the lengths and the end states are
/// what they were.

const List<String> _lyric = ['ねこが 好き', 'これは テスト です'];
const List<String> _english = ['I like cats', 'this is a test'];
const List<String> _roman = ['Neko ga suki', 'kore wa tesutodesu'];

/// A controller whose clock the test holds, answering every request at once.
class _Fold {
  _Fold() {
    controller = SubLineController(
      transformer: ({
        required trackId,
        required lines,
        required kind,
        required targetLanguage,
        cancel,
      }) async =>
          LyricsTransformReady(
            lines: kind == LyricsTransform.translate ? _english : _roman,
            sourceLanguage: 'ja',
            fromCache: false,
          ),
      haptics: (_) {},
      elapsedMicros: () => nowUs,
    );
    controller.addListener(() => notified++);
  }

  late final SubLineController controller;

  /// What the controller's clock says, microseconds.
  int nowUs = 0;
  int notified = 0;

  Future<SubLineTap> show(SubLineMode mode) => controller.show(mode,
      trackKey: 't', sourceLines: _lyric, targetLanguage: 'en');
}

/// One timer fire, [ms] of real time after the last. A late timer is a [ms]
/// larger than 16 with the same single fire.
Future<void> _fire(WidgetTester tester, _Fold f, double ms) async {
  f.nowUs += (ms * 1000).round();
  await tester.pump(const Duration(milliseconds: 16));
}

/// The curve as it was: linear in elapsed time, from where it began.
double _open(double elapsedMs, {int baseMs = 0}) =>
    ((baseMs + elapsedMs) / subLineOpenMs).clamp(0.0, 1.0);

void main() {
  testWidgets('opens to exactly the same end state in the same time', (tester) async {
    final f = _Fold();
    await f.show(SubLineMode.translated);
    expect(f.controller.progress, 0);
    expect(f.controller.shownMode, SubLineMode.translated);
    final started = f.notified;

    var fires = 0;
    while (f.controller.progress < 1 && fires < 100) {
      await _fire(tester, f, 16);
      fires++;
      expect(f.controller.progress, closeTo(_open(fires * 16.0), 1e-9),
          reason: 'fire $fires');
    }
    expect(fires, 29, reason: '460 ms of 16 ms fires: the 29th is the first at or past it');
    expect(f.controller.progress, 1.0);
    expect(f.controller.shownMode, SubLineMode.translated);
    expect(f.notified - started, 29, reason: 'one listener call per fire');

    await _fire(tester, f, 16);
    expect(f.notified - started, 29, reason: 'the timer is gone once it is open');
    f.controller.dispose();
  });

  testWidgets('the progress is the curve at the real elapsed time', (tester) async {
    final f = _Fold();
    await f.show(SubLineMode.translated);
    // A 120 Hz frame is 8.33 ms; the timer still fires on its own 16 ms.
    for (var k = 1; k <= 20; k++) {
      await _fire(tester, f, 8.333);
      expect(f.controller.progress, closeTo(_open(k * 8.333), 1e-3), reason: 'fire $k');
    }
    f.controller.dispose();
  });

  testWidgets('one slow frame does not lengthen the fold', (tester) async {
    final f = _Fold();
    await f.show(SubLineMode.translated);
    for (var k = 0; k < 5; k++) {
      await _fire(tester, f, 16);
    }
    await _fire(tester, f, 100); // a stall
    expect(f.controller.progress, closeTo(_open(180), 1e-9),
        reason: 'it catches up to where real time has put it');

    var guard = 0;
    while (f.controller.progress < 1 && guard++ < 100) {
      await _fire(tester, f, 16);
    }
    expect(f.controller.progress, 1.0);
    expect(f.nowUs, inInclusiveRange(460000, 460000 + 16000),
        reason: 'open 460 ms after it began, give or take the last fire');
    f.controller.dispose();
  });

  Future<void> openFully(WidgetTester tester, _Fold f, SubLineMode mode) async {
    await f.show(mode);
    var guard = 0;
    while (f.controller.progress < 1 && guard++ < 100) {
      await _fire(tester, f, 16);
    }
    expect(f.controller.progress, 1.0);
  }

  testWidgets('closes on the same line over 260 ms', (tester) async {
    final f = _Fold();
    await openFully(tester, f, SubLineMode.translated);

    final closedAt = f.nowUs;
    await f.show(SubLineMode.original);
    expect(f.controller.shownMode, SubLineMode.translated,
        reason: 'the old words stay painted while they fold away');
    await _fire(tester, f, 13);
    expect(f.controller.progress, closeTo(1 - 13 / subLineCloseMs, 1e-9));
    await _fire(tester, f, 39);
    expect(f.controller.progress, closeTo(1 - 52 / subLineCloseMs, 1e-9));

    var guard = 0;
    while (f.controller.shownMode != SubLineMode.original && guard++ < 100) {
      await _fire(tester, f, 16);
    }
    expect(f.controller.progress, 0.0);
    expect(f.controller.shownMode, SubLineMode.original);
    expect(f.nowUs - closedAt, inInclusiveRange(260000, 260000 + 16000));
    f.controller.dispose();
  });

  testWidgets('a switch closes the old transform, then opens the new one from nothing',
      (tester) async {
    final f = _Fold();
    await openFully(tester, f, SubLineMode.translated);
    await f.show(SubLineMode.romanized);

    var guard = 0;
    while (f.controller.shownMode != SubLineMode.romanized && guard++ < 100) {
      await _fire(tester, f, 16);
    }
    expect(f.controller.progress, 0, reason: 'never two scripts in one gap');

    await _fire(tester, f, 100);
    expect(f.controller.progress, closeTo(_open(100), 1e-9),
        reason: 'the new fold counts from when it began, not from the close');
    f.controller.dispose();
  });

  testWidgets('a fold turned round half way carries on from where it stopped',
      (tester) async {
    final f = _Fold();
    await f.show(SubLineMode.translated);
    for (var k = 0; k < 6; k++) {
      await _fire(tester, f, 32); // 192 ms
    }
    final half = f.controller.progress;
    expect(half, closeTo(_open(192), 1e-9));

    await f.show(SubLineMode.original); // changed their mind: it starts to close
    await _fire(tester, f, 52);
    final folded = f.controller.progress;
    expect(folded, closeTo(half - 52 / subLineCloseMs, 1e-9));

    await f.show(SubLineMode.translated); // and back again
    await _fire(tester, f, 46);
    final base = (folded * subLineOpenMs).round();
    expect(f.controller.progress, closeTo(_open(46, baseMs: base), 1e-9));
    f.controller.dispose();
  });
}
