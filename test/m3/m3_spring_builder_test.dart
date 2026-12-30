import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/motion/m3_spring_builder.dart';

class _Log {
  final values = <double>[];
  int outer = 0;
}

Widget _app(_Log log, double target, {bool reduced = false}) => MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: Builder(builder: (context) {
        log.outer++;
        return M3SpringBuilder(
          target: target,
          spring: (m) => m.spatialFast,
          builder: (context, value, child) {
            log.values.add(value);
            return child!;
          },
          child: const SizedBox(),
        );
      }),
    );

void main() {
  testWidgets('starts on the target without moving', (tester) async {
    final log = _Log();
    await tester.pumpWidget(_app(log, 1));
    expect(log.values, [1]);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('springs to a new target, rebuilding only the builder',
      (tester) async {
    final log = _Log();
    await tester.pumpWidget(_app(log, 0));
    await tester.pumpWidget(_app(log, 1));
    final outer = log.outer;
    await tester.pumpAndSettle(const Duration(milliseconds: 8));
    expect(log.values.where((v) => v > 0.1 && v < 0.9), isNotEmpty);
    expect(log.values.any((v) => v > 1), isTrue, reason: 'spatial overshoot');
    expect(log.values.last, 1);
    expect(log.outer, outer);
  });

  testWidgets('reduced motion jumps', (tester) async {
    final log = _Log();
    await tester.pumpWidget(_app(log, 0, reduced: true));
    await tester.pumpWidget(_app(log, 1, reduced: true));
    expect(log.values.last, 1);
    expect(log.values.where((v) => v != 0 && v != 1), isEmpty);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('turning reduced motion on mid-flight finishes at once',
      (tester) async {
    final log = _Log();
    await tester.pumpWidget(_app(log, 0));
    await tester.pumpWidget(_app(log, 1));
    await tester.pump(const Duration(milliseconds: 30));
    expect(log.values.last, lessThan(1));
    await tester.pumpWidget(_app(log, 1, reduced: true));
    expect(log.values.last, 1);
  });
}
