import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_motion.dart';

/// Artwork cut to a Material shape, morphing to [activeShape] while [active]
/// (say a circle that becomes a cookie while its song plays).
///
/// The image is decoded at the size it is shown, and only the clip moves in a
/// morph.
class M3ShapedArt extends StatefulWidget {
  const M3ShapedArt({
    super.key,
    required this.image,
    this.shape,
    this.activeShape,
    this.active = false,
    this.size,
    this.semanticLabel,
  });

  /// Null shows the placeholder.
  final ImageProvider? image;

  /// [M3Shapes.square] by default.
  final M3Polygon? shape;

  final M3Polygon? activeShape;
  final bool active;

  /// Width and height. Without it the art takes the box it is in.
  final double? size;

  /// Without one the art is decoration and screen readers skip it.
  final String? semanticLabel;

  @override
  State<M3ShapedArt> createState() => _M3ShapedArtState();
}

class _M3ShapedArtState extends State<M3ShapedArt>
    with SingleTickerProviderStateMixin {
  late final M3Spring _turn =
      M3Spring(vsync: this, value: widget.active ? 1 : 0);
  late M3Motion _motion;
  late _MorphClipper _clipper = _newClipper();

  /// Whether a picture has been shown, so that changing it shows no
  /// placeholder in between.
  bool _pictured = false;

  M3Polygon get _shape => widget.shape ?? M3Shapes.square;
  M3Polygon get _active => widget.activeShape ?? _shape;

  _MorphClipper _newClipper() =>
      _MorphClipper(M3Morph(_shape, _active), _turn);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    if (_motion.reduced) _turn.jumpTo(widget.active ? 1 : 0);
  }

  @override
  void didUpdateWidget(M3ShapedArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_clipper.morph.a != _shape || _clipper.morph.b != _active) {
      _clipper = _newClipper();
    }
    if (widget.active == oldWidget.active) return;
    final target = widget.active ? 1.0 : 0.0;
    if (_motion.reduced) {
      _turn.jumpTo(target);
    } else {
      _turn.animateTo(target, _motion.spatialDefault);
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  Widget _face(double side, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Icon(icon, size: side * 0.4, color: scheme.onSurfaceVariant),
      ),
    );
  }

  Widget _picture(BuildContext context, double side) {
    final image = widget.image;
    if (image == null) {
      _pictured = false;
      return _face(side, Icons.music_note_rounded);
    }
    final pixels = (side * MediaQuery.devicePixelRatioOf(context)).round();
    return Image(
      image: ResizeImage(image, width: pixels),
      width: side,
      height: side,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, synchronous) {
        if (frame != null) _pictured = true;
        return _pictured ? child : _face(side, Icons.music_note_rounded);
      },
      errorBuilder: (context, error, stack) =>
          _face(side, Icons.broken_image_rounded),
    );
  }

  Widget _cut(BuildContext context, double side) => SizedBox.square(
        dimension: side,
        child: RepaintBoundary(
          child: ClipPath(
            clipper: _clipper,
            clipBehavior: Clip.antiAlias,
            child: _picture(context, side),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final art = switch (widget.size) {
      final size? => _cut(context, size),
      null => LayoutBuilder(
          builder: (context, box) =>
              Center(child: _cut(context, box.biggest.shortestSide)),
        ),
    };
    final label = widget.semanticLabel;
    return label == null
        ? ExcludeSemantics(child: art)
        : Semantics(container: true, image: true, label: label, child: art);
  }
}

/// Writes into one path, again only for a new size or a new point of the morph.
class _MorphClipper extends CustomClipper<Path> {
  _MorphClipper(this.morph, this.turn) : super(reclip: turn);

  final M3Morph morph;
  final M3Spring turn;

  final Path _path = Path();
  Size? _size;
  double? _at;

  @override
  Path getClip(Size size) {
    if (size != _size || turn.value != _at) {
      _size = size;
      _at = turn.value;
      morph.writePath(turn.value, _path, Offset.zero & size);
    }
    return _path;
  }

  @override
  bool shouldReclip(_MorphClipper oldClipper) => oldClipper != this;
}
