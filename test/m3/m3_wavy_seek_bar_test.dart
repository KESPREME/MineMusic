import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/m3/components/m3_wavy_seek_bar.dart';
import 'package:music_streaming_app/m3/tokens/m3_haptics.dart';

const _frame = Duration(milliseconds: 25);
const _length = Duration(minutes: 2, seconds: 37);
const _mid = Duration(minutes: 1, seconds: 6);

/// Track of 340 dp: the bar is 344 wide and the handle keeps 2 dp at each end.
const double _width = 344;

int get _holders => AmbientClock.instance.holders;

class _Seek {
  final position = ValueNotifier<Duration>(_mid);
  final starts = <void>[];
  final ends = <Duration>[];
  int cancels = 0;
}

Widget _app(
  _Seek seek, {
  bool playing = true,
  Duration duration = _length,
  bool reduced = false,
  bool ticking = true,
  TextDirection direction = TextDirection.ltr,
  double textScale = 1,
  Object? handover,
  Duration? markAt,
  Widget Function(Widget bar)? around,
}) {
  final Widget bar = SizedBox(
    width: _width,
    child: M3WavySeekBar(
      position: seek.position,
      duration: duration,
      playing: playing,
      handover: handover,
      markAt: markAt,
      onSeekStart: () => seek.starts.add(null),
      onSeekEnd: seek.ends.add,
      onSeekCancel: () => seek.cancels++,
    ),
  );
  return MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: TickerMode(
              enabled: ticking,
              child: around?.call(bar) ?? Center(child: bar),
            ),
          ),
        ),
      ),
    ),
  );
}

M3WavySeekBarState _state(WidgetTester tester) => tester
    .state<M3WavySeekBarState>(find.byType(M3WavySeekBar, skipOffstage: false));

Future<void> _frames(WidgetTester tester, [int count = 40]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(_frame);
  }
}

/// A point [dx] from the left edge of the bar, on its middle line.
Offset _at(WidgetTester tester, double dx) {
  final rect = tester.getRect(find.byType(M3WavySeekBar));
  return Offset(rect.left + dx, rect.center.dy);
}

void main() {
  final felt = <M3Haptic>[];
  setUp(() {
    felt.clear();
    M3Haptics.debugReset();
    M3Haptics.perform = felt.add;
  });
  tearDown(M3Haptics.debugReset);

  testWidgets('playing mid song waves on one hold of the clock',
      (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek));
    await _frames(tester, 2);
    expect(_state(tester).debugAmplitude, 1);
    expect(_holders, 1);
    final before = _state(tester).debugPhase;
    await _frames(tester, 10);
    // One wavelength a second: a quarter in ten steps of 25 ms.
    expect((_state(tester).debugPhase - before) % 1, closeTo(0.25, 1e-6));
  });

  testWidgets('pause flattens without overshoot and lets the clock go',
      (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek));
    await _frames(tester);
    await tester.pumpWidget(_app(seek, playing: false));
    expect(_holders, 0);
    var last = _state(tester).debugAmplitude;
    final seen = <double>[];
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 8));
      final now = _state(tester).debugAmplitude;
      expect(now, lessThanOrEqualTo(last));
      expect(now, greaterThanOrEqualTo(0));
      seen.add(last = now);
    }
    expect(seen.where((a) => a > 0 && a < 1), isNotEmpty, reason: 'a spring');
    expect(last, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the wave resumes where it stopped', (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek));
    await _frames(tester, 13);
    await tester.pumpWidget(_app(seek, playing: false));
    final stopped = _state(tester).debugPhase;
    expect(stopped, greaterThan(0));
    await _frames(tester, 37);
    await tester.pumpWidget(_app(seek));
    expect(_state(tester).debugPhase, stopped);
    expect(_holders, 1);
  });

  testWidgets('flat near both ends, and no clock there', (tester) async {
    final seek = _Seek()..position.value = const Duration(seconds: 2);
    await tester.pumpWidget(_app(seek));
    await _frames(tester);
    expect(_state(tester).debugAmplitude, 0);
    expect(_holders, 0);

    seek.position.value = _mid;
    await _frames(tester);
    expect(_state(tester).debugAmplitude, 1);
    expect(_holders, 1);

    seek.position.value = _length - const Duration(seconds: 2);
    await _frames(tester);
    expect(_state(tester).debugAmplitude, 0);
    expect(_holders, 0);
  });

  testWidgets('a hidden app, TickerMode off and reduced motion hold nothing',
      (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek));
    await _frames(tester, 4);
    expect(_holders, 1);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(_holders, 0);
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(_holders, 1);

    await tester.pumpWidget(_app(seek, ticking: false));
    expect(_holders, 0);
    await tester.pumpWidget(_app(seek));
    expect(_holders, 1);

    await tester.pumpWidget(_app(seek, reduced: true));
    await tester.pump();
    expect(_holders, 0);
    expect(_state(tester).debugAmplitude, 0);
  });

  testWidgets('scrolled out of sight it lets go, and comes back',
      (tester) async {
    final seek = _Seek();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_app(seek,
        around: (bar) => ListView(
              controller: scroll,
              children: [
                Center(child: bar),
                const SizedBox(height: 2000),
              ],
            )));
    await _frames(tester, 4);
    expect(_holders, 1);
    scroll.jumpTo(120); // out of view, still mounted in the cache extent
    await _frames(tester, 20);
    expect(find.byType(M3WavySeekBar, skipOffstage: false), findsOneWidget);
    expect(_holders, 0);
    scroll.jumpTo(0);
    await _frames(tester, 4);
    expect(_holders, 1);
  });

  testWidgets('moves between position events, at most a second ahead',
      (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek));
    await _frames(tester, 2);
    final start = _state(tester).debugFraction;
    await _frames(tester, 20);
    expect(_state(tester).debugFraction - start,
        closeTo(500 / _length.inMilliseconds, 1e-4));
    await _frames(tester, 80);
    expect(_state(tester).debugFraction,
        closeTo((_mid.inMilliseconds + 1000) / _length.inMilliseconds, 1e-4));
  });

  testWidgets('drag seeks exactly to both ends, flat and off the clock',
      (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek));
    await _frames(tester);
    final gesture = await tester.startGesture(_at(tester, 172));
    await gesture.moveTo(_at(tester, 200));
    await gesture.moveTo(_at(tester, -80));
    expect(_holders, 0);
    await _frames(tester);
    expect(_state(tester).debugAmplitude, 0);
    expect(_state(tester).debugFraction, 0);
    await gesture.up();
    expect(seek.starts, hasLength(1));
    expect(seek.ends, [Duration.zero]);

    final again = await tester.startGesture(_at(tester, 100));
    await again.moveTo(_at(tester, 140));
    await again.moveTo(_at(tester, _width + 80));
    await again.up();
    expect(seek.ends.last, _length);
  });

  testWidgets('the handle follows the finger to the millisecond',
      (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek));
    await _frames(tester);
    final gesture = await tester.startGesture(_at(tester, 100));
    await gesture.moveTo(_at(tester, 130));
    await gesture.moveTo(_at(tester, 2 + 340 / 4));
    await gesture.up();
    expect(seek.ends.single, const Duration(milliseconds: 39250));
    expect(_state(tester).debugFraction, closeTo(0.25, 1e-3),
        reason: 'it stays there until the player reports');
  });

  testWidgets('a tap seeks', (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek));
    await _frames(tester);
    await tester.tapAt(_at(tester, 172));
    expect(seek.starts, hasLength(1));
    expect(seek.ends, [const Duration(milliseconds: 78500)]);
  });

  testWidgets('one step of haptics for each ten seconds crossed',
      (tester) async {
    var now = Duration.zero;
    M3Haptics.clock = () => now;
    final seek = _Seek();
    await tester.pumpWidget(_app(seek, duration: const Duration(seconds: 100)));
    await _frames(tester);
    final gesture = await tester.startGesture(_at(tester, 2));
    await gesture.moveTo(_at(tester, 40));
    felt.clear();
    // 3.4 dp a second of song: from 11 s to 49 s a finger passes 20, 30, 40.
    for (var dx = 40.0; dx <= 170; dx += 2) {
      now += const Duration(milliseconds: 50);
      await gesture.moveTo(_at(tester, dx));
    }
    await gesture.up();
    expect(felt, List.filled(3, M3Haptic.step));
  });

  testWidgets('a cancelled drag restores', (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek, playing: false));
    final was = _state(tester).debugFraction;
    final gesture = await tester.startGesture(_at(tester, 100));
    await gesture.moveTo(_at(tester, 300));
    expect(_state(tester).debugFraction, isNot(closeTo(was, 0.1)));
    await gesture.cancel();
    await tester.pump();
    expect(seek.ends, isEmpty);
    expect(seek.cancels, 1);
    expect(_state(tester).debugFraction, was);
  });

  testWidgets('right to left runs from the right', (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek, direction: TextDirection.rtl));
    await _frames(tester);
    final gesture = await tester.startGesture(_at(tester, 172));
    await gesture.moveTo(_at(tester, 120));
    await gesture.moveTo(_at(tester, -40));
    await gesture.up();
    expect(seek.ends, [_length]);
    await tester.tapAt(_at(tester, _width - 1));
    expect(seek.ends.last, Duration.zero);
  });

  testWidgets('a vertical swipe scrolls instead of seeking', (tester) async {
    final seek = _Seek();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(_app(seek,
        around: (bar) => ListView(
              controller: scroll,
              children: [
                Center(child: bar),
                const SizedBox(height: 2000),
              ],
            )));
    await _frames(tester);
    final gesture = await tester.startGesture(_at(tester, 100));
    await gesture.moveBy(const Offset(6, -30));
    await gesture.moveBy(const Offset(6, -30));
    await gesture.up();
    expect(scroll.offset, greaterThan(0));
    expect(seek.starts, isEmpty);
    expect(seek.ends, isEmpty);
  });

  testWidgets('a screen reader hears the time and can step five seconds',
      (tester) async {
    final handle = tester.ensureSemantics();
    final seek = _Seek();
    await tester.pumpWidget(_app(seek,
        playing: false, markAt: const Duration(minutes: 2, seconds: 10)));
    final node = tester.getSemantics(find.byType(M3WavySeekBar));
    expect(
        node,
        isSemantics(
          label: 'Seek',
          hint: 'AutoMix at 2:10',
          value: '1:06 of 2:37',
          increasedValue: '1:11 of 2:37',
          decreasedValue: '1:01 of 2:37',
          isSlider: true,
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ));
    final owner = tester.binding.renderViews.first.owner!.semanticsOwner!;
    owner.performAction(node.id, SemanticsAction.increase);
    await tester.pump();
    expect(seek.ends, [const Duration(minutes: 1, seconds: 11)]);
    owner.performAction(node.id, SemanticsAction.decrease);
    await tester.pump();
    expect(seek.ends.last, _mid);
    expect(seek.starts, hasLength(2));
    seek.position.value = const Duration(seconds: 90);
    await tester.pump();
    expect(tester.getSemantics(find.byType(M3WavySeekBar)),
        isSemantics(value: '1:30 of 2:37'));
    handle.dispose();
  });

  testWidgets('arrow keys step, mirrored right to left', (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek, playing: false));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(seek.ends, [const Duration(minutes: 1, seconds: 11)]);
    await tester
        .pumpWidget(_app(seek, playing: false, direction: TextDirection.rtl));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(seek.ends.last, _mid);
  });

  testWidgets('a handover drains the old fill once', (tester) async {
    final seek = _Seek()..position.value = const Duration(seconds: 150);
    await tester.pumpWidget(_app(seek, handover: 1));
    await _frames(tester);
    expect(_state(tester).debugPass, 1);
    seek.position.value = const Duration(seconds: 8);
    await tester.pumpWidget(
        _app(seek, handover: 2, duration: const Duration(seconds: 200)));
    expect(_state(tester).debugPass, 0);
    expect(_state(tester).debugDrainFrom, closeTo(150 / 157, 1e-3));
    await _frames(tester, 6);
    expect(_state(tester).debugPass, inExclusiveRange(0, 1));
    await _frames(tester, 80);
    expect(_state(tester).debugPass, 1);
    expect(tester.takeException(), isNull);
    // Clearing the token is not another handover.
    await tester.pumpWidget(_app(seek, duration: const Duration(seconds: 200)));
    expect(_state(tester).debugPass, 1);
  });

  testWidgets('no handover with reduced motion', (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek, handover: 1, reduced: true));
    await _frames(tester);
    await tester.pumpWidget(_app(seek, handover: 2, reduced: true));
    expect(_state(tester).debugPass, 1);
  });

  testWidgets('48 dp tall, and nothing to do without a length', (tester) async {
    final seek = _Seek();
    await tester.pumpWidget(_app(seek, duration: Duration.zero));
    await _frames(tester, 4);
    expect(tester.getSize(find.byType(M3WavySeekBar)).height, 48);
    expect(_holders, 0);
    await tester.tapAt(_at(tester, 100));
    expect(seek.ends, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the time bubble paints at large text, both directions',
      (tester) async {
    final seek = _Seek();
    for (final direction in TextDirection.values) {
      await tester.pumpWidget(
          _app(seek, textScale: 1.3, direction: direction, playing: false));
      final gesture = await tester.startGesture(_at(tester, 40));
      await gesture.moveTo(_at(tester, 80));
      await gesture.moveTo(_at(tester, 0));
      await _frames(tester);
      expect(find.byType(M3WavySeekBar), paints..paragraph());
      await gesture.up();
      await _frames(tester);
      expect(find.byType(M3WavySeekBar), isNot(paints..paragraph()));
    }
    expect(tester.takeException(), isNull);
  });
}
