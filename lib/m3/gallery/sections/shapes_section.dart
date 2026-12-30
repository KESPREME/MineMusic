import 'package:flutter/material.dart';

import '../../motion/m3_spring.dart';
import '../../shapes/m3_shapes.dart';
import '../../tokens/m3_motion.dart';
import '../gallery_tape.dart';

/// All 35 shapes. On the tape the large one turns into the next every beat.
class ShapesSection extends StatefulWidget {
  const ShapesSection({super.key});

  @override
  State<ShapesSection> createState() => _ShapesSectionState();
}

class _ShapesSectionState extends State<ShapesSection>
    with SingleTickerProviderStateMixin {
  /// A walk through the shapes most unlike their neighbour.
  static final List<M3Polygon> _walk = [
    M3Shapes.circle,
    M3Shapes.cookie9Sided,
    M3Shapes.clover4Leaf,
    M3Shapes.softBurst,
    M3Shapes.heart,
    M3Shapes.sunny,
    M3Shapes.gem,
    M3Shapes.flower,
  ];
  static final List<M3Morph> _morphs = [
    for (var i = 0; i < _walk.length; i++)
      M3Morph(_walk[i], _walk[(i + 1) % _walk.length]),
  ];

  late final M3Spring _spring = M3Spring(vsync: this, value: 0);
  ValueNotifier<int>? _beat;
  late M3Motion _motion;
  int _step = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion = M3Motion.of(context);
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_next);
    _beat = beat..addListener(_next);
  }

  /// The first beat makes the first morph; each later one starts the next.
  void _next() {
    if (_spring.target == 1) {
      setState(() => _step = (_step + 1) % _morphs.length);
      _spring.jumpTo(0);
    }
    if (_motion.reduced) {
      _spring.jumpTo(1);
    } else {
      _spring.animateTo(1, _motion.spatialDefault);
    }
  }

  @override
  void dispose() {
    _beat?.removeListener(_next);
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: RepaintBoundary(
            child: CustomPaint(
              size: const Size.square(220),
              painter: _MorphPainter(_morphs[_step], _spring, scheme.primary),
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, box) {
            final side = (box.maxWidth - 4 * 12) / 5;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final (i, shape) in M3Shapes.all.indexed)
                  SizedBox.square(
                    dimension: side,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: M3ShapeBorder(shape),
                        color: [
                          scheme.primaryContainer,
                          scheme.secondaryContainer,
                          scheme.tertiaryContainer,
                        ][i % 3],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _MorphPainter extends CustomPainter {
  _MorphPainter(this.morph, this.at, this.color) : super(repaint: at);

  final M3Morph morph;
  final M3Spring at;
  final Color color;

  final Path _path = Path();

  @override
  void paint(Canvas canvas, Size size) {
    morph.writePath(at.value, _path, Offset.zero & size);
    canvas.drawPath(_path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_MorphPainter old) =>
      morph != old.morph || at != old.at || color != old.color;
}
