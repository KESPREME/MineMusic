import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/m3/components/m3_shaped_art.dart';
import 'package:music_streaming_app/m3/shapes/m3_shapes.dart';

const _side = 100.0;

/// An image that arrives, fails or never comes, without real decoding.
class _Art extends ImageProvider<_Art> {
  _Art(this.result);

  final Future<ImageInfo> result;

  @override
  Future<_Art> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_Art key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(result);
}

_Art _never() => _Art(Completer<ImageInfo>().future);

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

Widget _art({
  ImageProvider? image,
  bool active = false,
  String? label,
}) =>
    M3ShapedArt(
      image: image,
      size: _side,
      shape: M3Shapes.circle,
      activeShape: M3Shapes.cookie9Sided,
      active: active,
      semanticLabel: label,
    );

/// Which of a grid of points an outline covers.
List<bool> _cover(Path path) => [
      for (var x = 2.0; x < _side; x += 3)
        for (var y = 2.0; y < _side; y += 3) path.contains(Offset(x, y)),
    ];

List<bool> _shape(M3Polygon shape) => _cover(M3ShapeBorder(shape)
    .getOuterPath(const Rect.fromLTWH(0, 0, _side, _side)));

ClipPath _clip(WidgetTester tester) => tester.widget<ClipPath>(find.descendant(
    of: find.byType(M3ShapedArt), matching: find.byType(ClipPath)));

List<bool> _clipped(WidgetTester tester) =>
    _cover(_clip(tester).clipper!.getClip(const Size.square(_side)));

void main() {
  testWidgets('clips to its shape, anti-aliased and without a layer of its own',
      (tester) async {
    await tester.pumpWidget(_app(_art()));
    expect(tester.getSize(find.byType(M3ShapedArt)), const Size(_side, _side));
    expect(_clip(tester).clipBehavior, Clip.antiAlias);
    expect(_clipped(tester), _shape(M3Shapes.circle));
  });

  testWidgets('decodes at the size it is shown', (tester) async {
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(_art(image: _never())));
    final image = tester.widget<Image>(find.byType(Image)).image;
    expect(image, isA<ResizeImage>());
    expect((image as ResizeImage).width, 200);
  });

  testWidgets('takes its size from its box when given none', (tester) async {
    await tester.pumpWidget(_app(SizedBox(
      width: 80,
      height: 80,
      child: M3ShapedArt(image: _never()),
    )));
    final image = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect(image.width, 80 * tester.view.devicePixelRatio);
  });

  testWidgets('morphs to the active shape on a spring, and back',
      (tester) async {
    await tester.pumpWidget(_app(_art()));
    await tester.pumpWidget(_app(_art(active: true)));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 60));
    final between = _clipped(tester);
    expect(between, isNot(_shape(M3Shapes.circle)));
    expect(between, isNot(_shape(M3Shapes.cookie9Sided)));
    await tester.pumpAndSettle();
    expect(_clipped(tester), _shape(M3Shapes.cookie9Sided));

    await tester.pumpWidget(_app(_art()));
    await tester.pumpAndSettle();
    expect(_clipped(tester), _shape(M3Shapes.circle));
  });

  testWidgets('reduced motion changes shape at once', (tester) async {
    await tester.pumpWidget(_app(_art(), reduced: true));
    await tester.pumpWidget(_app(_art(active: true), reduced: true));
    expect(_clipped(tester), _shape(M3Shapes.cookie9Sided));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('keeps one path per size', (tester) async {
    await tester.pumpWidget(_app(_art()));
    final clipper = _clip(tester).clipper!;
    expect(clipper.getClip(const Size.square(_side)),
        same(clipper.getClip(const Size.square(_side))));
  });

  testWidgets('a tonal placeholder until the picture is there',
      (tester) async {
    final picture = (await tester.runAsync(
        () => createTestImage(width: 4, height: 4)))!;
    final arrives = Completer<ImageInfo>();
    await tester.pumpWidget(_app(_art(image: _Art(arrives.future))));
    expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);

    arrives.complete(ImageInfo(image: picture));
    await tester.pump();
    expect(find.byIcon(Icons.music_note_rounded), findsNothing);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isA<ui.Image>());

    // The old picture stays while the next one loads.
    await tester.pumpWidget(_app(_art(image: _never())));
    expect(find.byIcon(Icons.music_note_rounded), findsNothing);
  });

  testWidgets('no image and a broken image each have their own face',
      (tester) async {
    await tester.pumpWidget(_app(_art()));
    expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);
    expect(find.byType(Image), findsNothing);

    final fails = Completer<ImageInfo>();
    await tester.pumpWidget(_app(_art(image: _Art(fails.future))));
    fails.completeError(StateError('no such art'));
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.broken_image_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reads as a named picture, or not at all', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_app(_art(label: 'Cover of Blue')));
    expect(tester.getSemantics(find.byType(M3ShapedArt)),
        isSemantics(label: 'Cover of Blue', isImage: true));
    await tester.pumpWidget(_app(_art()));
    expect(find.bySemanticsLabel('Cover of Blue'), findsNothing);
    handle.dispose();
  });
}
