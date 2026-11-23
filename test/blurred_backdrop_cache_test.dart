import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/widgets/blurred_backdrop.dart';

/// THE SHARED BAKE CACHE.
///
/// A wash is baked once per (artwork, size, blur, scale, alignment). Every
/// [BlurredBackdrop] that asks for the same one again - the song sheet opened a
/// second time for the same track, the Now Playing screen re-entered - is handed
/// the picture that was already made, in its first frame, instead of showing
/// nothing while it is baked again.

const Size _box = Size(180, 260);

Future<Uint8List> _png(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
      .drawRect(const Rect.fromLTWH(0, 0, 32, 32), Paint()..color = color);
  final image = await recorder.endRecording().toImage(32, 32);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return bytes!.buffer.asUint8List();
}

/// Real async work (decode, bake) finishing under the fake clock.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _mount(
  WidgetTester tester,
  ImageProvider image, {
  double sigma = 45,
  double scale = 1.4,
  Alignment alignment = Alignment.topCenter,
  Size size = _box,
}) =>
    tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: BlurredBackdrop(
            image: image,
            sigma: sigma,
            scale: scale,
            alignment: alignment,
          ),
        ),
      ),
    ));

Future<void> _unmount(WidgetTester tester) =>
    tester.pumpWidget(const SizedBox.shrink());

void main() {
  testWidgets('a wash baked before is on screen in the first frame',
      (tester) async {
    final image = MemoryImage((await tester.runAsync(() => _png(Colors.red)))!);

    await _mount(tester, image);
    expect(find.byType(RawImage), findsNothing, reason: 'nothing baked yet');
    await _settle(tester);
    expect(find.byType(RawImage), findsOneWidget);

    await _unmount(tester);
    await _mount(tester, image);
    // No settle, no async: the first frame already has the wash.
    expect(find.byType(RawImage), findsOneWidget,
        reason: 'the bake from the last visit is reused');
    final raw = tester.widget<RawImage>(find.byType(RawImage));
    expect(raw.image!.width, 45);
    expect(raw.image!.height, 65);
  });

  testWidgets('a reused wash does not fade in again', (tester) async {
    final image =
        MemoryImage((await tester.runAsync(() => _png(Colors.green)))!);
    await _mount(tester, image);
    await _settle(tester);
    await _unmount(tester);

    await _mount(tester, image);
    // A wash that arrives later fades in from nothing; a reused one is the
    // switcher's first child and is simply there, at full opacity.
    final fade = tester.widget<FadeTransition>(find.ancestor(
      of: find.byType(RawImage),
      matching: find.byType(FadeTransition),
    ));
    expect(fade.opacity.value, 1.0);
  });

  testWidgets('a different blur, scale, alignment or size is a different wash',
      (tester) async {
    final image = MemoryImage((await tester.runAsync(() => _png(Colors.blue)))!);
    await _mount(tester, image);
    await _settle(tester);
    await _unmount(tester);

    for (final variant in <Future<void> Function()>[
      () => _mount(tester, image, sigma: 60),
      () => _mount(tester, image, scale: 1.6),
      () => _mount(tester, image, alignment: Alignment.center),
      () => _mount(tester, image, size: const Size(200, 260)),
    ]) {
      await variant();
      expect(find.byType(RawImage), findsNothing,
          reason: 'none of these was baked, so nothing may be borrowed');
      await _unmount(tester);
    }
  });

  testWidgets('a mounted backdrop that changes back to a cached wash takes it',
      (tester) async {
    final image = MemoryImage((await tester.runAsync(() => _png(Colors.red)))!);
    await _mount(tester, image, sigma: 45);
    await _settle(tester);
    await _mount(tester, image, sigma: 60);
    await _settle(tester);
    final sixty = tester.widget<RawImage>(find.byType(RawImage)).image;

    // The 45 wash is still in the cache: no bake, no wait.
    await _mount(tester, image, sigma: 45);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1)); // the cross-fade ends
    final raw = tester.widget<RawImage>(find.byType(RawImage));
    expect(raw.image, isNot(same(sixty)));
    expect(raw.image!.debugDisposed, isFalse);
  });

  testWidgets('the last few washes are all kept', (tester) async {
    final washes = <MemoryImage>[
      for (var i = 0; i < 3; i++)
        MemoryImage(
            (await tester.runAsync(() => _png(Color(0xFF200000 + i * 50))))!),
    ];
    for (final wash in washes) {
      await _unmount(tester);
      await _mount(tester, wash);
      await _settle(tester);
    }
    for (final wash in washes) {
      await _unmount(tester);
      await _mount(tester, wash);
      expect(find.byType(RawImage), findsOneWidget,
          reason: 'three washes fit in the cache');
    }
  });

  testWidgets('only the last few washes are kept', (tester) async {
    final first = MemoryImage((await tester.runAsync(() => _png(Colors.red)))!);
    await _mount(tester, first);
    await _settle(tester);

    // Five more distinct washes push the first one out of a small cache.
    for (var i = 0; i < 5; i++) {
      final other = MemoryImage(
          (await tester.runAsync(() => _png(Color(0xFF000000 + i * 40))))!);
      await _unmount(tester);
      await _mount(tester, other);
      await _settle(tester);
    }

    await _unmount(tester);
    await _mount(tester, first);
    expect(find.byType(RawImage), findsNothing,
        reason: 'evicted: it has to be baked again');
    await _settle(tester);
    expect(find.byType(RawImage), findsOneWidget);
  });

  testWidgets('a wash still on screen survives its eviction from the cache',
      (tester) async {
    final shown = MemoryImage((await tester.runAsync(() => _png(Colors.red)))!);
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          SizedBox(
            width: _box.width,
            height: _box.height,
            child: BlurredBackdrop(image: shown, sigma: 45, scale: 1.4),
          ),
        ],
      ),
    ));
    await _settle(tester);
    final onScreen = tester.widget<RawImage>(find.byType(RawImage)).image!;

    // Wash after wash, in a second backdrop, until the first has been evicted.
    for (var i = 0; i < 6; i++) {
      final other = MemoryImage(
          (await tester.runAsync(() => _png(Color(0xFF101010 + i * 30))))!);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            SizedBox(
              width: _box.width,
              height: _box.height,
              child: BlurredBackdrop(image: shown, sigma: 45, scale: 1.4),
            ),
            SizedBox(
              width: _box.width,
              height: _box.height,
              child: BlurredBackdrop(image: other, sigma: 45, scale: 1.4),
            ),
          ],
        ),
      ));
      await _settle(tester);
    }

    expect(onScreen.debugDisposed, isFalse,
        reason: 'the cache letting go must not free what is being drawn');
    expect(tester.takeException(), isNull);
    expect(find.byType(RawImage), findsNWidgets(2));
  });
}
