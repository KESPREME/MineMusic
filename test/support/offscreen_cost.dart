import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A test-side proxy for "how many offscreen passes does this frame ask the GPU
/// for". Nothing here is a device number: it counts what the framework hands the
/// engine, not what the GPU spends on it.
///
/// Two sources, because Impeller makes an offscreen pass (a `saveLayer`) for both:
///
///  * the LAYER tree: an [OpacityLayer] with 0 < alpha < 255, a
///    [ShaderMaskLayer], a [BackdropFilterLayer], an [ImageFilterLayer], a
///    [ColorFilterLayer], and a clip layer whose behaviour is
///    [Clip.antiAliasWithSaveLayer];
///  * the PICTURES: every `canvas.saveLayer` a painter records, found by painting
///    the render tree once into a recording canvas (this is also where a clip with
///    [Clip.antiAliasWithSaveLayer] that did not get a layer of its own shows up).
///
/// Each pass carries the creator chain of the widget that owns it, so a number
/// that is too big says whose it is.
class OffscreenPass {
  const OffscreenPass(this.kind, this.owner);

  final String kind;
  final String owner;

  @override
  String toString() => '$kind  <-  $owner';
}

class OffscreenCost {
  const OffscreenCost(this.layers, this.saveLayers);

  /// From the layer tree.
  final List<OffscreenPass> layers;

  /// `canvas.saveLayer` calls recorded while painting the render tree.
  final List<OffscreenPass> saveLayers;

  int get total => layers.length + saveLayers.length;

  /// Passes of one kind across both sources, e.g. `BackdropFilterLayer`.
  int count(String kind) => [...layers, ...saveLayers].where((p) => p.kind == kind).length;

  Map<String, int> get byKind {
    final out = <String, int>{};
    for (final p in [...layers, ...saveLayers]) {
      out[p.kind] = (out[p.kind] ?? 0) + 1;
    }
    return out;
  }

  String describe(String label) {
    final b = StringBuffer('$label: $total offscreen passes '
        '(${layers.length} layers + ${saveLayers.length} saveLayers)\n');
    final kinds = byKind.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    for (final e in kinds) {
      b.writeln('  ${e.value.toString().padLeft(3)} x ${e.key}');
    }
    final owners = <String, int>{};
    for (final p in [...layers, ...saveLayers]) {
      final k = '${p.kind}  <-  ${p.owner}';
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
/// The recording pass paints the render tree once more into a throwaway canvas.
/// Every `push*` below hands back the layer it was given, so the render objects
/// keep exactly the layers they had and a later pump is unaffected.
OffscreenCost measureOffscreenPasses(WidgetTester tester) {
  final view = tester.binding.renderViews.first;
  final root = view.debugLayer;
  expect(root, isNotNull, reason: 'pump a frame first');

  // Layer -> the render object that keeps it, to name an owner.
  final owners = <Layer, RenderObject>{};
  void index(RenderObject r) {
    final l = r.debugLayer;
    if (l != null) owners[l] = r;
    r.visitChildren(index);
  }

  index(view);

  // Paint the render tree once into a recording canvas: this finds the pictures'
  // own saveLayers, and who pushed each layer.
  final canvas = _CountingCanvas();
  final context = _CountingContext(canvas);
  canvas.context = context;
  context.paintChild(view, Offset.zero);

  final layers = <OffscreenPass>[];
  // [boundary] is the nearest layer above that a render object keeps a handle
  // to: a layer nobody holds (one a painter makes afresh every frame) is named
  // by what it sits in.
  void walk(Layer layer, String boundary, bool faded) {
    final mine = owners[layer];
    final here = mine == null ? boundary : _ownerOf(mine);
    final kind = _kindOf(layer);
    if (kind != null) {
      final owner = context.pushedBy[layer] ??
          '${faded ? '[under fade] ' : ''}(in $here)';
      layers.add(OffscreenPass(kind, owner));
    }
    if (layer is ContainerLayer) {
      for (Layer? c = layer.firstChild; c != null; c = c.nextSibling) {
        walk(c, here, faded || (layer is OpacityLayer && kind != null));
      }
    }
  }

  walk(root!, '?', false);
  context.dispose();

  return OffscreenCost(layers, canvas.passes);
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
  if (layer is ClipRRectLayer && layer.clipBehavior == Clip.antiAliasWithSaveLayer) {
    return 'ClipRRectLayer(saveLayer)';
  }
  if (layer is ClipPathLayer && layer.clipBehavior == Clip.antiAliasWithSaveLayer) {
    return 'ClipPathLayer(saveLayer)';
  }
  if (layer is ClipRectLayer && layer.clipBehavior == Clip.antiAliasWithSaveLayer) {
    return 'ClipRectLayer(saveLayer)';
  }
  return null;
}

String _ownerOf(RenderObject? r) {
  if (r == null) return '?';
  final creator = r.debugCreator;
  if (creator is! DebugCreator) return r.runtimeType.toString();
  // The widget that made it, then the nearest widgets above it that say what
  // part of the app it is in: layout plumbing is skipped.
  const plumbing = {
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
  final names = <String>[creator.element.widget.runtimeType.toString()];
  creator.element.visitAncestorElements((e) {
    final n = e.widget.runtimeType.toString();
    if (!plumbing.contains(n) && !n.startsWith('_Inherited')) names.add(n);
    return names.length < 5;
  });
  return names.join(' < ');
}

class _CountingCanvas extends TestRecordingCanvas {
  late _CountingContext context;
  final List<OffscreenPass> passes = [];

  // Painters that ask the canvas where it is (the glass does) need an answer; a
  // flat identity is enough, since only the passes are counted.
  @override
  Float64List getTransform() => Matrix4.identity().storage;

  @override
  Rect getLocalClipBounds() => const Rect.fromLTWH(0, 0, 100000, 100000);

  @override
  Rect getDestinationClipBounds() => const Rect.fromLTWH(0, 0, 100000, 100000);

  @override
  void saveLayer(Rect? bounds, Paint paint) {
    passes.add(OffscreenPass('canvas.saveLayer', context.currentOwner));
    super.saveLayer(bounds, paint);
  }
}

/// Paints a render tree into a recording canvas, remembering which render object
/// is being painted, and handing every composited layer back as it found it.
class _CountingContext extends TestRecordingPaintingContext {
  _CountingContext(super.canvas);

  final List<RenderObject> _stack = [];

  /// How many Opacity widgets the painting is inside of.
  int _fade = 0;

  /// Who pushed each layer, for the ones no render object keeps a handle to.
  final Map<Layer, String> pushedBy = {};

  String get currentOwner {
    // The nearest painted render object that was made by a widget.
    for (var i = _stack.length - 1; i >= 0; i--) {
      if (_stack[i].debugCreator is DebugCreator) {
        return (_fade > 0 ? '[under fade] ' : '') + _ownerOf(_stack[i]);
      }
    }
    return '?';
  }

  @override
  void pushLayer(Layer childLayer, PaintingContextCallback painter, Offset offset,
      {Rect? childPaintBounds}) {
    pushedBy[childLayer] = currentOwner;
    super.pushLayer(childLayer, painter, offset, childPaintBounds: childPaintBounds);
  }

  @override
  void paintChild(RenderObject child, Offset offset) {
    // An opacity is a repaint boundary of its own: it has no pushOpacity call to
    // hook, so what is under one is known from the layer it kept.
    final layer = child.debugLayer;
    final fades = layer is OpacityLayer && (layer.alpha ?? 255) > 0 && (layer.alpha ?? 255) < 255;
    if (fades) _fade++;
    _stack.add(child);
    super.paintChild(child, offset);
    _stack.removeLast();
    if (fades) _fade--;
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
    // Counted from the layer tree; here only the child's own passes matter.
    _fade++;
    painter(this, offset);
    _fade--;
    return oldLayer ?? OpacityLayer();
  }
}
