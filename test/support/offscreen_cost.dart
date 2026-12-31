import 'dart:typed_data';
import 'dart:ui' show ClipOp;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A test-side proxy for "how many offscreen passes does this frame ask the GPU
/// for". Nothing here is a device number: it counts what the framework hands the
/// engine, not what the GPU spends on it.
///
/// The render tree is painted once more into a recording canvas, and every pass
/// Impeller makes an offscreen layer for is noted as it is pushed:
///
///  * an opacity with 0 < alpha < 255, a `ShaderMask`, a `BackdropFilter`, an
///    `ImageFiltered`, a `ColorFiltered`;
///  * every `canvas.saveLayer` a painter records (this is also where a clip with
///    [Clip.antiAliasWithSaveLayer] shows up).
///
/// Each pass carries the creator chain of the widget that owns it, so a number
/// that is too big says whose it is, and the rectangle it covers on screen, so a
/// pass the screen or a clip cuts out entirely is told apart from one that is
/// drawn: the engine skips the first kind, and the count that matters is of the
/// second ([OffscreenCost.total]).
class OffscreenPass {
  const OffscreenPass(this.kind, this.owner, this.onScreen);

  final String kind;
  final String owner;

  /// Whether any of it lands inside the screen and the clips above it.
  final bool onScreen;

  @override
  String toString() => '${onScreen ? '' : '(culled) '}$kind  <-  $owner';
}

class OffscreenCost {
  const OffscreenCost(this.passes);

  final List<OffscreenPass> passes;

  /// Passes that reach the screen: what a frame pays for.
  List<OffscreenPass> get drawn => passes.where((p) => p.onScreen).toList();

  /// Passes a frame is handed but that the screen or a clip cuts out whole.
  int get culled => passes.length - drawn.length;

  int get total => drawn.length;

  /// Drawn passes of one kind, e.g. `BackdropFilterLayer`.
  int count(String kind) => drawn.where((p) => p.kind == kind).length;

  /// Drawn passes whose owner chain contains [widget].
  int ownedBy(String widget) => drawn.where((p) => p.owner.contains(widget)).length;

  Map<String, int> get byKind {
    final out = <String, int>{};
    for (final p in drawn) {
      out[p.kind] = (out[p.kind] ?? 0) + 1;
    }
    return out;
  }

  String describe(String label) {
    final b = StringBuffer('$label: $total offscreen passes drawn, $culled more culled\n');
    final kinds = byKind.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    for (final e in kinds) {
      b.writeln('  ${e.value.toString().padLeft(3)} x ${e.key}');
    }
    final owners = <String, int>{};
    for (final p in passes) {
      final k = p.toString();
      owners[k] = (owners[k] ?? 0) + 1;
    }
    for (final e in owners.entries) {
      b.writeln('    ${e.value.toString().padLeft(3)} x ${e.key}');
    }
    return b.toString();
  }
}

/// The offscreen passes in what the tester last pumped.
///
/// The recording pass paints the render tree into a throwaway canvas. Every
/// `push*` below hands back the layer it was given, so the render objects keep
/// exactly the layers they had and a later pump is unaffected.
OffscreenCost measureOffscreenPasses(WidgetTester tester) {
  final view = tester.binding.renderViews.first;
  expect(view.debugLayer, isNotNull, reason: 'pump a frame first');
  final screen = Offset.zero & view.size;

  final canvas = _CountingCanvas(screen);
  final context = _CountingContext(canvas);
  canvas.context = context;
  context.paintChild(view, Offset.zero);
  context.dispose();
  return OffscreenCost(canvas.passes);
}

/// The pass this layer forces, or null when it is cheap.
String? _kindOf(Layer layer) {
  if (layer is OpacityLayer) {
    final a = layer.alpha ?? 255;
    // 255 paints straight through, 0 paints nothing.
    return (a > 0 && a < 255) ? 'OpacityLayer' : null;
  }
  if (layer is ShaderMaskLayer) return 'ShaderMaskLayer';
  if (layer is BackdropFilterLayer) return 'BackdropFilterLayer';
  if (layer is ImageFilterLayer) return 'ImageFilterLayer';
  if (layer is ColorFilterLayer) return 'ColorFilterLayer';
  return null;
}

// Layout plumbing is not worth naming: the owner chain skips it to say what part
// of the app a pass is in.
const _plumbing = {
  'Positioned', 'Stack', 'Padding', 'IgnorePointer', 'ClipRect', 'ClipRRect',
  'Align', 'Center', 'SizedBox', 'ConstrainedBox', 'DecoratedBox', 'Container',
  'RepaintBoundary', 'Builder', 'AnimatedBuilder', 'LayoutBuilder', 'Column',
  'Row', 'Flexible', 'Expanded', 'Transform', 'KeyedSubtree', 'Semantics',
  'MergeSemantics', 'ExcludeSemantics', 'DefaultTextStyle', 'Listener',
  'GestureDetector', 'RawGestureDetector', '_GestureSemantics', 'Offstage',
  'TickerMode', 'MediaQuery', 'Theme', 'InheritedWidget', 'Material',
  'AnimatedDefaultTextStyle', 'InkWell', 'ValueListenableBuilder',
  'NotificationListener', 'FocusScope', 'Focus', 'Actions', 'Shortcuts',
  'PhysicalModel', 'PhysicalShape', 'ColoredBox', 'LimitedBox', 'FittedBox',
};

String _ownerOf(RenderObject r) {
  final creator = r.debugCreator;
  if (creator is! DebugCreator) return r.runtimeType.toString();
  final names = <String>[creator.element.widget.runtimeType.toString()];
  creator.element.visitAncestorElements((e) {
    final n = e.widget.runtimeType.toString();
    if (!_plumbing.contains(n) && !n.startsWith('_Inherited')) names.add(n);
    return names.length < 5;
  });
  return names.join(' < ');
}

class _State {
  _State(this.matrix, this.clip);

  Matrix4 matrix;
  Rect clip;

  _State copy() => _State(matrix.clone(), clip);
}

/// A recording canvas that also knows where it is: the matrix and the clip, so
/// a pass can be placed on the screen.
class _CountingCanvas extends TestRecordingCanvas {
  _CountingCanvas(Rect screen) : _stack = [_State(Matrix4.identity(), screen)];

  late _CountingContext context;
  final List<OffscreenPass> passes = [];
  final List<_State> _stack;

  _State get _top => _stack.last;

  Rect toScreen(Rect local) => MatrixUtils.transformRect(_top.matrix, local);

  bool reaches(Rect local) {
    final r = toScreen(local).intersect(_top.clip);
    return r.width > 0 && r.height > 0;
  }

  void _intersectClip(Rect local) {
    _top.clip = _top.clip.intersect(toScreen(local));
  }

  @override
  void save() {
    _stack.add(_top.copy());
    super.save();
  }

  @override
  void restore() {
    if (_stack.length > 1) _stack.removeLast();
    super.restore();
  }

  @override
  void translate(double dx, double dy) => _top.matrix.translateByDouble(dx, dy, 0, 1);

  @override
  void scale(double sx, [double? sy]) => _top.matrix.scaleByDouble(sx, sy ?? sx, 1, 1);

  @override
  void transform(Float64List matrix4) => _top.matrix.multiply(Matrix4.fromList(matrix4));

  @override
  void clipRect(Rect rect, {ClipOp clipOp = ClipOp.intersect, bool doAntiAlias = true}) {
    if (clipOp == ClipOp.intersect) _intersectClip(rect);
  }

  @override
  void clipRRect(RRect rrect, {bool doAntiAlias = true}) => _intersectClip(rrect.outerRect);

  @override
  void clipPath(Path path, {bool doAntiAlias = true}) => _intersectClip(path.getBounds());

  // Painters that ask the canvas where it is (the glass does) need an answer.
  @override
  Float64List getTransform() => _top.matrix.storage;

  @override
  Rect getLocalClipBounds() => const Rect.fromLTWH(0, 0, 100000, 100000);

  @override
  Rect getDestinationClipBounds() => const Rect.fromLTWH(0, 0, 100000, 100000);

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    final local = bounds ?? context.currentBounds;
    passes.add(OffscreenPass(
      'canvas.saveLayer',
      context.currentOwner,
      local == null || reaches(local),
    ));
    _stack.add(_top.copy());
    super.saveLayer(bounds, paint);
  }
}

/// Paints a render tree into a recording canvas, remembering which render object
/// is being painted, and handing every composited layer back as it found it.
class _CountingContext extends TestRecordingPaintingContext {
  _CountingContext(this._canvas) : super(_canvas);

  final _CountingCanvas _canvas;
  final List<RenderObject> _stack = [];
  final List<Offset> _offsets = [];

  /// How many fading opacities the painting is inside of.
  int _fade = 0;

  String get currentOwner {
    // The nearest painted render object that was made by a widget.
    for (var i = _stack.length - 1; i >= 0; i--) {
      if (_stack[i].debugCreator is DebugCreator) {
        return (_fade > 0 ? '[under fade] ' : '') + _ownerOf(_stack[i]);
      }
    }
    return '?';
  }

  /// The box being painted, in the canvas's own coordinates.
  Rect? get currentBounds =>
      _stack.isEmpty ? null : _stack.last.paintBounds.shift(_offsets.last);

  void _note(String kind, Rect? local) {
    _canvas.passes.add(OffscreenPass(
      kind,
      currentOwner,
      local == null || _canvas.reaches(local),
    ));
  }

  @override
  void pushLayer(Layer childLayer, PaintingContextCallback painter, Offset offset,
      {Rect? childPaintBounds}) {
    final kind = _kindOf(childLayer);
    if (kind != null) {
      _note(kind, childPaintBounds ?? currentBounds);
    }
    super.pushLayer(childLayer, painter, offset, childPaintBounds: childPaintBounds);
  }

  @override
  void paintChild(RenderObject child, Offset offset) {
    // An opacity is a repaint boundary of its own: it has no `pushOpacity` call to
    // hook, so what is under one is known from the layer it kept.
    final layer = child.debugLayer;
    final alpha = layer is OpacityLayer ? (layer.alpha ?? 255) : 255;
    final fades = alpha > 0 && alpha < 255;
    _stack.add(child);
    _offsets.add(offset);
    if (fades) {
      _note('OpacityLayer', child.paintBounds.shift(offset));
      _fade++;
    }
    super.paintChild(child, offset);
    if (fades) _fade--;
    _offsets.removeLast();
    _stack.removeLast();
  }

  // The layers belong to the real frame: each push returns the one it was given
  // and records nothing, so the render objects' handles do not change.
  @override
  ClipRectLayer? pushClipRect(bool needsCompositing, Offset offset, Rect clipRect,
      PaintingContextCallback painter,
      {Clip clipBehavior = Clip.hardEdge, ClipRectLayer? oldLayer}) {
    super.pushClipRect(needsCompositing, offset, clipRect, painter,
        clipBehavior: clipBehavior, oldLayer: oldLayer);
    return oldLayer;
  }

  @override
  ClipRRectLayer? pushClipRRect(bool needsCompositing, Offset offset, Rect bounds,
      RRect clipRRect, PaintingContextCallback painter,
      {Clip clipBehavior = Clip.antiAlias, ClipRRectLayer? oldLayer}) {
    super.pushClipRRect(needsCompositing, offset, bounds, clipRRect, painter,
        clipBehavior: clipBehavior, oldLayer: oldLayer);
    return oldLayer;
  }

  @override
  ClipPathLayer? pushClipPath(bool needsCompositing, Offset offset, Rect bounds,
      Path clipPath, PaintingContextCallback painter,
      {Clip clipBehavior = Clip.antiAlias, ClipPathLayer? oldLayer}) {
    super.pushClipPath(needsCompositing, offset, bounds, clipPath, painter,
        clipBehavior: clipBehavior, oldLayer: oldLayer);
    return oldLayer;
  }

  @override
  TransformLayer? pushTransform(bool needsCompositing, Offset offset, Matrix4 transform,
      PaintingContextCallback painter,
      {TransformLayer? oldLayer}) {
    super.pushTransform(needsCompositing, offset, transform, painter, oldLayer: oldLayer);
    return oldLayer;
  }

  @override
  OpacityLayer pushOpacity(Offset offset, int alpha, PaintingContextCallback painter,
      {OpacityLayer? oldLayer}) {
    if (alpha > 0 && alpha < 255) {
      _note('OpacityLayer', currentBounds);
      _fade++;
    }
    painter(this, offset);
    if (alpha > 0 && alpha < 255) _fade--;
    return oldLayer ?? OpacityLayer();
  }
}
