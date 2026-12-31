// lib/widgets/dock_flight.dart
//
// The two layers of the slide into the pill (see player_dock.dart):
//
//   * [DockSurface] holds the player. It translates it, clips it to the sheet's
//     rounded rect and paints the sheet's wash over it. The player is never laid
//     out again and nothing is put under an Opacity.
//   * [DockFlight] draws what travels: the artwork, the two lines and the
//     pill's glyphs, over the sheet.
//
// Both only repaint from one frame of the slide to the next.

import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'player_dock.dart';

/// The player as a sheet: slid down by [drop], and while [frame] is set clipped
/// to the sheet and painted over. With no frame it is the plain slide.
class DockSurface extends SingleChildRenderObjectWidget {
  const DockSurface({
    super.key,
    required this.drop,
    required this.frame,
    required this.pill,
    required this.tone,
    required this.accent,
    required super.child,
  });

  /// How far down the player is drawn.
  final double drop;
  final DockFrame? frame;

  /// The pill's bounds, whose touches pass through once the player is inert.
  final Rect? pill;

  /// The wash, and the glow the pill has at its cover's end.
  final Color tone;
  final Color accent;

  @override
  RenderDockSurface createRenderObject(BuildContext context) =>
      RenderDockSurface(drop, frame, pill, tone, accent);

  @override
  void updateRenderObject(BuildContext context, RenderDockSurface renderObject) {
    renderObject.update(drop, frame, pill, tone, accent);
  }
}

class RenderDockSurface extends RenderProxyBox {
  RenderDockSurface(this._drop, this._frame, this._pill, this._tone, this._accent);

  double _drop;
  DockFrame? _frame;
  Rect? _pill;
  Color _tone;
  Color _accent;

  double get drop => _drop;
  DockFrame? get frame => _frame;

  void update(double drop, DockFrame? frame, Rect? pill, Color tone, Color accent) {
    _pill = pill;
    if (drop == _drop && identical(frame, _frame) && tone == _tone && accent == _accent) return;
    if (drop != _drop) markNeedsSemanticsUpdate();
    _drop = drop;
    _frame = frame;
    _tone = tone;
    _accent = accent;
    markNeedsPaint();
  }

  final LayerHandle<ClipRRectLayer> _clip = LayerHandle<ClipRRectLayer>();

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.translateByDouble(0, _drop, 0, 1);

  void _paintPlayer(PaintingContext context, Offset offset) {
    final c = child;
    if (c != null) context.paintChild(c, offset + Offset(0, _drop));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final f = _frame;
    if (f == null) {
      _clip.layer = null;
      _paintPlayer(context, offset);
      return;
    }
    final origin = localToGlobal(Offset.zero);
    final shape = RRect.fromRectAndRadius(
        f.wash.shift(offset - origin), Radius.circular(f.washRadius));
    _paintShadow(context.canvas, shape, f.shadow);
    if (f.playerHidden) {
      _clip.layer = null;
    } else {
      final sheet = f.surface.shift(-origin);
      _clip.layer = context.pushClipRRect(
        needsCompositing,
        offset,
        sheet,
        RRect.fromRectAndRadius(sheet, Radius.circular(f.radius)),
        _paintPlayer,
        oldLayer: _clip.layer,
      );
    }
    _paintWash(context.canvas, shape, f);
  }

  /// Around the sheet only: inside it would darken the pill's glass as the wash
  /// draws back.
  void _paintShadow(Canvas canvas, RRect shape, double strength) {
    if (strength <= 0) return;
    canvas.save();
    canvas.clipPath(Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(shape.outerRect.inflate(48))
      ..addRRect(shape));
    canvas.drawRRect(
      shape.shift(const Offset(0, 5)),
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, 0.35 * strength)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, Shadow.convertRadiusToSigma(16)),
    );
    canvas.restore();
  }

  void _paintWash(Canvas canvas, RRect shape, DockFrame f) {
    if (f.washAlpha <= 0 || shape.outerRect.isEmpty) return;
    canvas.drawRRect(shape, Paint()..color = _tone.withValues(alpha: f.washAlpha));
    final glow = f.washAlpha * dockRamp(f.c, kDockInertFrom, kDockUncoverFrom);
    if (glow <= 0) return;
    canvas.drawRRect(
      shape,
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, glow)
        ..shader = RadialGradient(
          center: const Alignment(-0.85, -0.2),
          radius: 1.45,
          colors: [
            _accent.withValues(alpha: 0.28),
            _accent.withValues(alpha: 0.14),
            _accent.withValues(alpha: 0.04),
            _accent.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.32, 0.68, 1.0],
        ).createShader(shape.outerRect),
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final f = _frame;
    if (f != null) {
      final global = localToGlobal(position);
      final shape = RRect.fromRectAndRadius(f.wash, Radius.circular(f.washRadius));
      if (f.inert) {
        // The pill is what is meant there; elsewhere the sheet takes the touch
        // itself (a finger may catch it again), and the player none.
        if ((_pill?.contains(global) ?? false) || !shape.contains(global)) return false;
        result.add(BoxHitTestEntry(this, position));
        return true;
      }
      if (!RRect.fromRectAndRadius(f.surface, Radius.circular(f.radius)).contains(global)) {
        return false;
      }
    }
    final c = child;
    if (c == null || !size.contains(position)) return false;
    final hit = result.addWithPaintOffset(
      offset: Offset(0, _drop),
      position: position,
      hitTest: (result, moved) => c.hitTest(result, position: moved),
    );
    if (hit) result.add(BoxHitTestEntry(this, position));
    return hit;
  }
}

/// A line or a glyph of the slide, as drawn.
typedef DockDrawn = ({DockLine line, TextPainter painter});

/// What travels over the sheet at [frame].
class DockFlight extends StatefulWidget {
  const DockFlight({
    super.key,
    required this.frame,
    required this.sleeve,
    required this.openCover,
    required this.playerWords,
    required this.miniWords,
    required this.miniControls,
  });

  final DockFrame frame;

  /// The player's own image (same cache entry), and the size it has open.
  final WidgetBuilder sleeve;
  final Size openCover;

  /// Title then artist, at each end, and the pill's glyphs.
  final List<DockText> playerWords;
  final List<DockText> miniWords;
  final List<DockText> miniControls;

  @override
  State<DockFlight> createState() => _DockFlightState();
}

class _DockFlightState extends State<DockFlight> {
  /// The copy of the artwork, built once for the flight: building it looks at
  /// the file system for a picture on the device.
  Widget? _art;
  WidgetBuilder? _artFrom;

  final List<({DockText setting, TextPainter painter})> _painters = [];

  TextPainter _painterFor(DockText text) {
    for (final p in _painters) {
      if (p.setting.sameSetting(text)) return p.painter;
    }
    // A change of song in mid-flight leaves the old settings behind.
    if (_painters.length >= 24) {
      for (final p in _painters) {
        p.painter.dispose();
      }
      _painters.clear();
    }
    final painter = text.painter();
    _painters.add((setting: text, painter: painter));
    return painter;
  }

  @override
  void dispose() {
    for (final p in _painters) {
      p.painter.dispose();
    }
    super.dispose();
  }

  /// The title and artist. A line with only one end has nothing to become: the
  /// player's leaves with its details, the pill's comes in with its controls.
  Iterable<DockLine> _lines() sync* {
    final f = widget.frame;
    final open = widget.playerWords, pill = widget.miniWords;
    for (var i = 0; i < math.max(open.length, pill.length); i++) {
      if (i < open.length && i < pill.length) {
        yield dockLine(f.c, open: open[i], pill: pill[i]);
      } else if (i < open.length) {
        final alpha = 1 - dockRamp(f.c, kDockFadeFrom, kDockFadeTo);
        // Under the title it belongs to, on its way to the pill.
        final to = pill.isEmpty
            ? open[i].rect.centerLeft
            : pill.last.rect.centerLeft + Offset(0, pill.last.rect.height);
        yield DockLine(
          form: open[i],
          anchor: Offset.lerp(open[i].rect.centerLeft, to, f.c)!,
          scale: open[i].scale * (1 - 0.35 * f.c),
          alpha: alpha,
        );
      } else {
        yield DockLine(
          form: pill[i],
          anchor: pill[i].rect.centerLeft,
          scale: pill[i].scale,
          alpha: f.controls,
        );
      }
    }
    for (final glyph in widget.miniControls) {
      yield DockLine(
        form: glyph,
        anchor: glyph.rect.centerLeft,
        scale: glyph.scale,
        alpha: f.controls,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!identical(_artFrom, widget.sleeve)) {
      _artFrom = widget.sleeve;
      _art = SizedBox.expand(child: widget.sleeve(context));
    }
    return _DockFlightPaint(
      frame: widget.frame,
      // A square as large as the longer side: scaled and cut to the window it
      // shows what BoxFit.cover would at both ends (see MorphFixedLayout).
      side: math.max(widget.openCover.width, widget.openCover.height),
      drawn: [
        for (final line in _lines())
          if (line.alpha > 0) (line: line, painter: _painterFor(line.form)),
      ],
      child: _art,
    );
  }
}

class _DockFlightPaint extends SingleChildRenderObjectWidget {
  const _DockFlightPaint({
    required this.frame,
    required this.side,
    required this.drawn,
    super.child,
  });

  final DockFrame frame;
  final double side;
  final List<DockDrawn> drawn;

  @override
  RenderDockFlight createRenderObject(BuildContext context) => RenderDockFlight(frame, side, drawn);

  @override
  void updateRenderObject(BuildContext context, RenderDockFlight renderObject) =>
      renderObject.update(frame, side, drawn);
}

class RenderDockFlight extends RenderBox with RenderObjectWithChildMixin<RenderBox> {
  RenderDockFlight(this._frame, this._side, this._drawn);

  DockFrame _frame;
  double _side;
  List<DockDrawn> _drawn;

  DockFrame get frame => _frame;
  List<DockDrawn> get drawn => _drawn;

  void update(DockFrame frame, double side, List<DockDrawn> drawn) {
    if (side != _side) {
      _side = side;
      markNeedsLayout();
    }
    _frame = frame;
    _drawn = drawn;
    markNeedsPaint();
  }

  final LayerHandle<ClipRRectLayer> _clip = LayerHandle<ClipRRectLayer>();
  final LayerHandle<ShaderMaskLayer> _mask = LayerHandle<ShaderMaskLayer>();
  final LayerHandle<TransformLayer> _scale = LayerHandle<TransformLayer>();

  @override
  void dispose() {
    _clip.layer = null;
    _mask.layer = null;
    _scale.layer = null;
    super.dispose();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performLayout() => child?.layout(BoxConstraints.tight(Size.square(_side)));

  Matrix4 _artTransform(Offset origin) {
    final window = _frame.cover.shift(-origin);
    final scale = math.max(window.width, window.height) / _side;
    return Matrix4.identity()
      ..translateByDouble(window.center.dx, window.center.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-_side / 2, -_side / 2, 0, 1);
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_artTransform(localToGlobal(Offset.zero)));

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    final origin = localToGlobal(Offset.zero);
    _paintCover(context, offset, origin);
    final canvas = context.canvas;
    final shift = offset - origin;
    // Lines coming or going at the same strength share one layer: the pill's
    // three glyphs are one pass, not three.
    for (var i = 0; i < _drawn.length;) {
      final alpha = _drawn[i].line.alpha;
      var j = i + 1;
      while (j < _drawn.length && _drawn[j].line.alpha == alpha) {
        j++;
      }
      if (alpha < 1) {
        var area = _areaOf(_drawn[i], shift);
        for (var k = i + 1; k < j; k++) {
          area = area.expandToInclude(_areaOf(_drawn[k], shift));
        }
        canvas.saveLayer(area.inflate(8), Paint()..color = Color.fromRGBO(0, 0, 0, alpha));
      }
      for (var k = i; k < j; k++) {
        final d = _drawn[k];
        final at = d.line.anchor + shift;
        canvas.save();
        canvas.translate(at.dx, at.dy);
        canvas.scale(d.line.scale);
        d.painter.paint(canvas, Offset(0, -d.painter.height / 2));
        canvas.restore();
      }
      if (alpha < 1) canvas.restore();
      i = j;
    }
  }

  static Rect _areaOf(DockDrawn d, Offset shift) {
    final at = d.line.anchor + shift;
    final scale = d.line.scale;
    return Rect.fromLTWH(at.dx, at.dy - d.painter.height * scale / 2, d.painter.width * scale,
        d.painter.height * scale);
  }

  void _paintCover(PaintingContext context, Offset offset, Offset origin) {
    final art = child;
    if (art == null || _frame.cover.isEmpty) return;
    final window = _frame.cover.shift(-origin);
    void scaled(PaintingContext context, Offset offset) {
      _scale.layer = context.pushTransform(
        needsCompositing,
        offset,
        _artTransform(origin),
        (context, offset) => context.paintChild(art, offset),
        oldLayer: _scale.layer,
      );
    }

    void soft(PaintingContext context, Offset offset) {
      final fade = _frame.edgeFade;
      if (fade <= 0.02) {
        _mask.layer = null;
        scaled(context, offset);
        return;
      }
      final layer = _mask.layer ??= ShaderMaskLayer();
      layer
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFFFFFFFF),
            const Color(0xFFFFFFFF),
            Color.fromRGBO(255, 255, 255, 1 - fade),
          ],
          stops: const [0.0, 0.58, 1.0],
        ).createShader(Offset.zero & window.size)
        ..maskRect = window.shift(offset)
        ..blendMode = BlendMode.dstIn;
      context.pushLayer(layer, scaled, offset);
    }

    _clip.layer = context.pushClipRRect(
      needsCompositing,
      offset,
      window,
      RRect.fromRectAndRadius(window, Radius.circular(_frame.coverCorner)),
      soft,
      oldLayer: _clip.layer,
    );
  }
}
