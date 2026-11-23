import 'package:flutter_test/flutter_test.dart';

/// How many frames a vsync-driven engine would produce over [span].
///
/// The engine produces a frame only when something asked for one. A `Ticker`
/// asks on every vsync, so a tree with one running loops at the display rate; a
/// `Timer` that repaints a painter asks only when it fires. `binding.delayed`
/// advances fake time without building a frame, so [WidgetTester.pump] is called
/// only after a vsync at which a frame was requested.
///
/// At the 8 ms default (a 120 Hz display) an always-animating tree returns 125
/// for one second and an idle one returns 0.
Future<int> framesRequestedOver(
  WidgetTester tester,
  Duration span, {
  Duration vsync = const Duration(milliseconds: 8),
}) async {
  var frames = 0;
  for (var t = Duration.zero; t < span; t += vsync) {
    await tester.binding.delayed(vsync);
    if (tester.binding.hasScheduledFrame) {
      frames++;
      await tester.pump();
    }
  }
  return frames;
}
