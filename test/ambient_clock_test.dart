import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/design/motion/ambient_loop.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';

/// THE CLOCK THIS FILE PINS.
///
/// On Impeller there is no raster cache, so any active Ticker submits a
/// whole-scene frame on every vsync, however small the thing it repaints. The
/// ambient clock is a Timer at ~40 Hz instead: a decorative loop that listens
/// to it requests one frame per step, and nothing at all when nobody listens.
///
/// All of it runs on fake time. `binding.delayed` advances the clock without
/// building a frame, which is how a vsync-driven app sees it: a frame happens
/// only if something asked for one.

const Duration _step = Motion.ambientFrame;

Future<void> _elapse(WidgetTester tester, Duration d) =>
    tester.binding.delayed(d);

void main() {
  group('AmbientClock', () {
    testWidgets('with no holders there is no timer and time does not pass',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      var ticks = 0;
      clock.addListener(() => ticks++);

      await _elapse(tester, const Duration(seconds: 2));

      expect(clock.isRunning, isFalse);
      expect(clock.elapsed, Duration.zero);
      expect(ticks, 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('one holder ticks at the step rate', (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      var ticks = 0;
      clock.addListener(() => ticks++);

      final handle = clock.acquire();
      await _elapse(tester, const Duration(seconds: 1));
      handle.release();

      final perSecond = 1000 ~/ _step.inMilliseconds;
      expect(ticks, inInclusiveRange(perSecond - 1, perSecond + 1));
      expect(clock.elapsed, _step * ticks);
    });

    testWidgets('a tick asks for one frame, and nothing asks for more',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final handle = clock.acquire();

      // A painter listening to the clock repaints per step. Between steps the
      // engine is not asked for anything, unlike a Ticker, which would.
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 10,
          height: 10,
          child: CustomPaint(painter: _RepaintOn(clock)),
        ),
      ));
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);

      await _elapse(tester, _step * 0.6);
      expect(tester.binding.hasScheduledFrame, isFalse,
          reason: 'no step yet, so no frame');

      await _elapse(tester, _step * 0.6);
      expect(tester.binding.hasScheduledFrame, isTrue,
          reason: 'the step repaints');

      await tester.pumpWidget(const SizedBox());
      handle.release();
    });

    testWidgets('holders are counted: the timer stops with the last one',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);

      final a = clock.acquire();
      final b = clock.acquire();
      expect(clock.holders, 2);
      expect(clock.isRunning, isTrue);

      a.release();
      expect(clock.isRunning, isTrue, reason: 'b still holds it');

      a.release(); // releasing twice must not take b's hold away
      expect(clock.holders, 1);
      expect(clock.isRunning, isTrue);

      b.release();
      expect(clock.holders, 0);
      expect(clock.isRunning, isFalse);
    });

    testWidgets('elapsed time only accumulates while held and resumes',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);

      var handle = clock.acquire();
      await _elapse(tester, _step * 10);
      handle.release();
      final stopped = clock.elapsed;
      expect(stopped, _step * 10);

      await _elapse(tester, const Duration(seconds: 5));
      expect(clock.elapsed, stopped, reason: 'unheld time must not count');

      handle = clock.acquire();
      await _elapse(tester, _step * 4);
      handle.release();
      expect(clock.elapsed, _step * 14,
          reason: 'continues from where it stopped, not from wall time');
    });

    testWidgets('phase is the fraction of a period, wrapping', (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final handle = clock.acquire();

      await _elapse(tester, _step * 5);
      expect(clock.phase(_step * 10), closeTo(0.5, 1e-12));
      await _elapse(tester, _step * 6);
      expect(clock.phase(_step * 10), closeTo(0.1, 1e-12));
      handle.release();
    });

    testWidgets('a backgrounded app gets no ticks, and resumes where it was',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      var ticks = 0;
      clock.addListener(() => ticks++);
      final handle = clock.acquire();

      await _elapse(tester, _step * 3);
      expect(ticks, 3);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      addTearDown(() => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      expect(clock.isRunning, isFalse);
      await _elapse(tester, const Duration(seconds: 3));
      expect(ticks, 3, reason: 'timers are not muted by the scheduler');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(clock.isRunning, isTrue);
      await _elapse(tester, _step * 2);
      expect(ticks, 5);
      expect(clock.elapsed, _step * 5);
      handle.release();
    });

    testWidgets('holding while backgrounded waits for the resume',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      addTearDown(() => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed));

      final handle = clock.acquire();
      expect(clock.isRunning, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(clock.isRunning, isTrue);
      handle.release();
      expect(clock.isRunning, isFalse);
    });

    testWidgets('an inactive (still drawn) app keeps ticking', (tester) async {
      // Frames are produced while inactive (a pulled shade, an unfocused
      // desktop window), so the loops keep moving, as a Ticker's would.
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final handle = clock.acquire();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(() => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed));
      expect(clock.isRunning, isTrue);
      handle.release();
    });
  });

  group('AmbientLoop', () {
    testWidgets('moves only while active and resumes from where it stopped',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final loop = AmbientLoop(period: _step * 10, clock: clock);
      var notifications = 0;
      loop.addListener(() => notifications++);

      expect(loop.value, 0);
      expect(loop.isAnimating, isFalse);

      loop.active = true;
      await _elapse(tester, _step * 4);
      expect(loop.value, closeTo(0.4, 1e-12));
      expect(notifications, 4);

      loop.active = false;
      final held = loop.value;
      await _elapse(tester, const Duration(seconds: 2));
      expect(loop.value, held);
      expect(notifications, 4, reason: 'an idle loop repaints nothing');

      loop.active = true;
      await _elapse(tester, _step * 2);
      expect(loop.value, closeTo(0.6, 1e-12));
      loop.dispose();
    });

    testWidgets('does not follow a clock that someone else is holding',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final other = clock.acquire();
      final loop = AmbientLoop(period: _step * 10, clock: clock);
      var notifications = 0;
      loop.addListener(() => notifications++);

      await _elapse(tester, _step * 5);

      expect(clock.isRunning, isTrue);
      expect(notifications, 0);
      expect(loop.value, 0);
      loop.dispose();
      other.release();
    });

    testWidgets('disposing an active loop gives the clock back',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final loop = AmbientLoop(period: _step * 10, clock: clock)..active = true;
      expect(clock.holders, 1);

      loop.dispose();

      expect(clock.holders, 0);
      expect(clock.isRunning, isFalse);
    });
  });

  group('AmbientLoopStateMixin', () {
    testWidgets('holds the clock while wanted, ticking, and not reduced',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final wanted = ValueNotifier<bool>(true);
      addTearDown(wanted.dispose);

      await tester.pumpWidget(_host(clock, wanted));
      expect(clock.holders, 1);

      wanted.value = false;
      await tester.pump();
      expect(clock.holders, 0, reason: 'the caller said it is not active');

      wanted.value = true;
      await tester.pump();
      expect(clock.holders, 1);

      await tester.pumpWidget(const SizedBox());
      expect(clock.holders, 0, reason: 'dispose releases');
    });

    testWidgets('a TickerMode(enabled: false) subtree never holds the clock',
        (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final wanted = ValueNotifier<bool>(true);
      addTearDown(wanted.dispose);

      Widget tree({required bool tickers}) => TickerMode(
            enabled: tickers,
            child: _host(clock, wanted),
          );

      await tester.pumpWidget(tree(tickers: false));
      expect(clock.holders, 0, reason: 'covered pages and hidden tabs');

      await tester.pumpWidget(tree(tickers: true));
      expect(clock.holders, 1, reason: 'uncovering resumes it');

      await tester.pumpWidget(tree(tickers: false));
      expect(clock.holders, 0, reason: 'covering again lets go');
    });

    testWidgets('reduced motion never holds the clock', (tester) async {
      final clock = AmbientClock();
      addTearDown(clock.dispose);
      final wanted = ValueNotifier<bool>(true);
      addTearDown(wanted.dispose);

      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _host(clock, wanted),
      ));

      expect(clock.holders, 0);
      expect(clock.isRunning, isFalse);
    });
  });
}

Widget _host(AmbientClock clock, ValueListenable<bool> wanted) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: ValueListenableBuilder<bool>(
        valueListenable: wanted,
        builder: (_, value, __) => _Host(clock: clock, wanted: value),
      ),
    );

class _Host extends StatefulWidget {
  const _Host({required this.clock, required this.wanted});

  final AmbientClock clock;
  final bool wanted;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with AmbientLoopStateMixin<_Host> {
  late final AmbientLoop _loop =
      AmbientLoop(period: _step * 10, clock: widget.clock);

  @override
  AmbientLoop get ambientLoop => _loop;

  @override
  bool get ambientWanted => widget.wanted;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _RepaintOn extends CustomPainter {
  _RepaintOn(Listenable repaint) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool shouldRepaint(_RepaintOn oldDelegate) => false;
}
