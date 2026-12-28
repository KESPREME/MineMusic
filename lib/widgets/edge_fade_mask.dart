import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A `dstIn` [ShaderMask] that can stand aside.
///
/// A mask is an offscreen pass on every frame it is in the scene, whatever its
/// shader paints: one that fades nothing costs as much as one that fades. With
/// [faded] false the child is painted straight through, with no layer. The
/// widget stays where it is either way, so the child is never remounted when
/// the fade comes and goes.
class EdgeFadeMask extends SingleChildRenderObjectWidget {
  const EdgeFadeMask({
    super.key,
    required this.faded,
    required this.shaderCallback,
    super.child,
  });

  /// Whether the mask is applied.
  final bool faded;

  /// The mask: what is transparent in it is cut out of the child.
  final ShaderCallback shaderCallback;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderEdgeFadeMask(faded: faded, shaderCallback: shaderCallback);

  @override
  void updateRenderObject(BuildContext context, covariant RenderShaderMask renderObject) {
    (renderObject as _RenderEdgeFadeMask)
      ..faded = faded
      ..shaderCallback = shaderCallback;
  }
}

class _RenderEdgeFadeMask extends RenderShaderMask {
  _RenderEdgeFadeMask({required bool faded, required super.shaderCallback})
      : _faded = faded,
        super(blendMode: BlendMode.dstIn);

  bool _faded;
  set faded(bool value) {
    if (value == _faded) return;
    _faded = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _faded && child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_faded) {
      super.paint(context, offset);
      return;
    }
    layer = null;
    if (child != null) context.paintChild(child!, offset);
  }
}
