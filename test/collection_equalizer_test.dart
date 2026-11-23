import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/design/motion/ambient_clock.dart';
import 'package:music_streaming_app/design/tokens/motion.dart';
import 'package:music_streaming_app/widgets/collection/collection_kit.dart';

import 'support/frame_budget.dart';

/// THE ICON THIS FILE PINS.
///
/// `CollectionEqualizer` (playlist and liked-songs rows) used to repeat() an
/// AnimationController and rebuild a Row of three Containers on every tick:
/// a build, a layout and a paint per vsync for 20x18 pixels, and a whole-scene
/// frame per vsync on Impeller. It now draws the same bars with one painter on
/// the ~40 Hz ambient clock. The picture must not change, so it is compared with
/// the Row it replaced, reproduced below.

const Color _accent = CollectionStyle.accent;

/// The old animated tree for [value] (null: the resting pose), verbatim.
Widget _legacy(double? value) {
  const phases = [0.0, 0.33, 0.66];
  const rest = [0.45, 0.8, 0.6];
  double wave(double t) {
    final x = t * 2 - 1;
    return 1 - 2 * x * x;
  }

  return SizedBox(
    width: 20,
    height: 18,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < 3; i++)
          Container(
            width: 4,
            height: 18 *
                (value != null
                    ? 0.3 + 0.7 * (0.5 + 0.5 * wave((value + phases[i]) % 1))
                    : rest[i]),
            decoration: BoxDecoration(
              color: _accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
      ],
    ),
  );
}

Widget _framed(GlobalKey key, Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: const Color(0xFF101010),
            child: Padding(padding: const EdgeInsets.all(4), child: child),
          ),
        ),
      ),
    );

Future<ByteData> _snapshot(WidgetTester tester, GlobalKey key) async {
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 4.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!;
  }))!;
}

int _maxDiff(ByteData a, ByteData b) {
  expect(a.lengthInBytes, b.lengthInBytes);
  var max = 0;
  for (var i = 0; i < a.lengthInBytes; i++) {
    final d = (a.getUint8(i) - b.getUint8(i)).abs();
    if (d > max) max = d;
  }
  return max;
}

Future<ByteData> _legacySnapshot(WidgetTester tester, double? value) async {
  final key = GlobalKey();
  await tester.pumpWidget(_framed(key, _legacy(value)));
  return _snapshot(tester, key);
}

void main() {
  testWidgets('resting: draws the same picture as the Row it replaced',
      (tester) async {
    final legacy = await _legacySnapshot(tester, null);

    final key = GlobalKey();
    await tester.pumpWidget(
        _framed(key, const CollectionEqualizer(playing: false)));
    final modern = await _snapshot(tester, key);

    expect(_maxDiff(legacy, modern), lessThanOrEqualTo(2));
  });

  // Steps of the ambient clock; the loop's value is steps * step / 900.
  final stepMs = Motion.ambientFrame.inMilliseconds;
  for (final steps in [0, 3, 7, 12, 20, 27]) {
    testWidgets('dancing after $steps steps: draws the same picture',
        (tester) async {
      final legacy = await _legacySnapshot(tester, steps * stepMs / 900);

      final key = GlobalKey();
      await tester.pumpWidget(
          _framed(key, const CollectionEqualizer(playing: true)));
      await tester.pump(Motion.ambientFrame * steps);
      final modern = await _snapshot(tester, key);

      expect(_maxDiff(legacy, modern), lessThanOrEqualTo(2));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('playing asks for frames at the ambient rate, not 120',
      (tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: CollectionEqualizer(playing: true),
    ));
    await tester.pump();

    final frames = await framesRequestedOver(tester, const Duration(seconds: 1));
    final perSecond = 1000 ~/ stepMs;
    expect(frames, inInclusiveRange(perSecond - 2, perSecond + 1));
  });

  testWidgets('paused asks for no frames and lets the clock go',
      (tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: CollectionEqualizer(playing: false),
    ));
    await tester.pump();

    expect(AmbientClock.instance.isRunning, isFalse);
    expect(await framesRequestedOver(tester, const Duration(seconds: 1)), 0);
  });

  testWidgets('stopping the track stops the loop; starting it again resumes',
      (tester) async {
    final playing = ValueNotifier<bool>(true);
    addTearDown(playing.dispose);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: ValueListenableBuilder<bool>(
        valueListenable: playing,
        builder: (_, value, __) => CollectionEqualizer(playing: value),
      ),
    ));
    expect(AmbientClock.instance.isRunning, isTrue);

    playing.value = false;
    await tester.pump();
    expect(AmbientClock.instance.isRunning, isFalse);

    playing.value = true;
    await tester.pump();
    expect(AmbientClock.instance.isRunning, isTrue);
  });

  testWidgets('reduced motion keeps it still', (tester) async {
    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(disableAnimations: true),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: CollectionEqualizer(playing: true),
      ),
    ));

    expect(AmbientClock.instance.isRunning, isFalse);
    expect(await framesRequestedOver(tester, const Duration(seconds: 1)), 0);
  });

  testWidgets('keeps its 20x18 footprint and its semantics label',
      (tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: CollectionEqualizer(playing: false)),
    ));
    expect(tester.getSize(find.byType(CollectionEqualizer)), const Size(20, 18));
    expect(find.bySemanticsLabel('Paused'), findsOneWidget);
  });
}
