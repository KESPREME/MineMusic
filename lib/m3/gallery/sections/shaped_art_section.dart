import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../components/m3_press.dart';
import '../../components/m3_shaped_art.dart';
import '../../shapes/m3_shapes.dart';
import '../gallery_tape.dart';

/// A cover drawn from two scheme colours, so the gallery needs no network and
/// no asset.
@immutable
class GalleryArt extends ImageProvider<GalleryArt> {
  const GalleryArt(this.from, this.to);

  final Color from;
  final Color to;

  @override
  Future<GalleryArt> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(GalleryArt key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_draw());

  Future<ImageInfo> _draw() async {
    const side = 256;
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawPaint(Paint()
        ..shader = ui.Gradient.linear(
            Offset.zero, const Offset(256, 256), [from, to]))
      ..drawCircle(const Offset(176, 92), 56, Paint()..color = from)
      ..drawCircle(const Offset(72, 184), 36, Paint()..color = to);
    final picture = recorder.endRecording();
    final image = await picture.toImage(side, side);
    picture.dispose();
    return ImageInfo(image: image);
  }

  @override
  bool operator ==(Object other) =>
      other is GalleryArt && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// Shaped artwork: morphing while "playing", waiting, missing and broken. On
/// the tape every beat starts or stops playback.
class ShapedArtSection extends StatefulWidget {
  const ShapedArtSection({super.key});

  @override
  State<ShapedArtSection> createState() => _ShapedArtSectionState();
}

class _ShapedArtSectionState extends State<ShapedArtSection> {
  static final ImageProvider _broken = MemoryImage(Uint8List(4));

  bool _tapped = false;

  Widget _case(String caption, Widget art) => SizedBox(
        width: 96,
        child: Column(
          children: [
            art,
            const SizedBox(height: 4),
            Text(caption,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium),
          ],
        ),
      );

  Widget _playing(
    String caption,
    ImageProvider art,
    M3Polygon shape,
    M3Polygon activeShape,
    bool playing,
  ) =>
      _case(
        caption,
        M3Press(
          toggled: playing,
          semanticLabel: 'Play $caption',
          onTap: () => setState(() => _tapped = !_tapped),
          stateLayerShape: (_) => M3ShapeBorder(playing ? activeShape : shape),
          builder: (context, pressed, states) => M3ShapedArt(
            image: art,
            size: 96,
            shape: shape,
            activeShape: activeShape,
            active: playing,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final warm = GalleryArt(scheme.primary, scheme.tertiaryContainer);
    final cool = GalleryArt(scheme.tertiary, scheme.primaryContainer);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      child: ValueListenableBuilder<int>(
        valueListenable: GalleryTape.of(context),
        builder: (context, beat, _) {
          final playing = _tapped != beat.isOdd;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Shaped art', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _playing('Circle to cookie', warm, M3Shapes.circle,
                      M3Shapes.cookie9Sided, playing),
                  _playing('Square to sunny', cool, M3Shapes.square,
                      M3Shapes.sunny, playing),
                  _playing('A long caption that wraps onto more lines', warm,
                      M3Shapes.pill, M3Shapes.softBurst, playing),
                  _case(
                      'No art',
                      const M3ShapedArt(
                          image: null,
                          size: 96,
                          semanticLabel: 'No cover')),
                  _case(
                      'Broken',
                      M3ShapedArt(
                          image: _broken,
                          size: 96,
                          shape: M3Shapes.clover4Leaf,
                          semanticLabel: 'Cover could not be loaded')),
                  _case(
                    'Right to left',
                    Directionality(
                      textDirection: TextDirection.rtl,
                      child: M3ShapedArt(
                          image: cool, size: 96, shape: M3Shapes.arch),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
