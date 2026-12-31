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

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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
    required this.tint,
    required super.child,
  });

  /// How far down the player is drawn.
  final double drop;
  final DockFrame? frame;

  /// The pill's bounds, whose touches pass through once the player is inert.
  final Rect? pill;

  /// The wash, the glow the pill has at its cover's end, and its glass's tint.
  final Color tone;
  final Color accent;
  final Color tint;

  @override
  RenderDockSurface createRenderObject(BuildContext context) =>
      RenderDockSurface(drop, frame, pill, tone, accent, tint);

  @override
  void updateRenderObject(BuildContext context, RenderDockSurface renderObject) {
    renderObject.update(drop, frame, pill, tone, accent, tint);
  }
}

class RenderDockSurface extends RenderProxyBox {
  RenderDockSurface(
      this._drop, this._frame, this._pill, this._tone, this._accent, this._tint);

  double _drop;
  DockFrame? _frame;
  Rect? _pill;
  Color _tone;
  Color _accent;
  Color _tint;

  double get drop => _drop;
  DockFrame? get frame => _frame;

  void update(
      double drop, DockFrame? frame, Rect? pill, Color tone, Color accent, Color tint) {
    _pill = pill;
    if (drop == _drop &&
        identical(frame, _frame) &&
        tone == _tone &&
        accent == _accent &&
        tint == _tint) {
      return;
    }
    if (drop != _drop) markNeedsSemanticsUpdate();
    _drop = drop;
    _frame = frame;
    _tone = tone;
    _accent = accent;
    _tint = tint;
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
        f.surface.shift(offset - origin), Radius.circular(f.radius));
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
  /// gives way to it.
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

  /// The whole sheet, until the very end: what rides on it always has a card
  /// behind it. It takes on the pill's look before it gives way to the pill.
  void _paintWash(Canvas canvas, RRect shape, DockFrame f) {
    if (f.washAlpha <= 0 || shape.outerRect.isEmpty) return;
    canvas.drawRRect(shape, Paint()..color = _tone.withValues(alpha: f.washAlpha));
    final glow = f.washAlpha * dockRamp(f.c, kDockInertFrom, 0.85);
    if (glow <= 0) return;
    _paintGradient(
      canvas,
      shape,
      glow,
      RadialGradient(
        center: const Alignment(-0.85, -0.2),
        radius: 1.45,
        colors: [
          _accent.withValues(alpha: 0.28),
          _accent.withValues(alpha: 0.14),
          _accent.withValues(alpha: 0.04),
          _accent.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.32, 0.68, 1.0],
      ),
    );
    final look = f.washAlpha * f.pillLook;
    if (look <= 0) return;
    // The mini player's own tint, sideways wash and hairline (mini_player.dart).
    canvas.drawRRect(shape, Paint()..color = _tint.withValues(alpha: _tint.a * look));
    _paintGradient(
      canvas,
      shape,
      look,
      LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          _accent.withValues(alpha: 0.12),
          _accent.withValues(alpha: 0.03),
          _accent.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.40, 0.85],
      ),
    );
    final border = Color.lerp(Colors.white.withValues(alpha: 0.18), _accent, 0.22)!;
    canvas.drawRRect(
      shape.deflate(_kHairline / 2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _kHairline
        ..color = border.withValues(alpha: border.a * look),
    );
  }

  static const double _kHairline = 0.85;

  static void _paintGradient(Canvas canvas, RRect shape, double alpha, Gradient gradient) {
    canvas.drawRRect(
      shape,
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, alpha)
        ..shader = gradient.createShader(shape.outerRect),
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final f = _frame;
    if (f != null) {
      final global = localToGlobal(position);
      final shape = RRect.fromRectAndRadius(f.surface, Radius.circular(f.radius));
      if (f.inert) {
        // The pill is what is meant there; elsewhere the sheet takes the touch
        // itself (a finger may catch it again), and the player none.
        if ((_pill?.contains(global) ?? false) || !shape.contains(global)) return false;
        result.add(BoxHitTestEntry(this, position));
        return true;
      }
      if (!shape.contains(global)) return false;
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
    required this.open,
    required this.mini,
    required this.pill,
    required this.playerWords,
    required this.miniWords,
    required this.miniControls,
  });

  final DockFrame frame;

  /// The player's own image (same cache entry).
  final WidgetBuilder sleeve;

  /// The resting places: the player's artwork, the pill's cover and the pill.
  final Rect open;
  final Rect mini;
  final Rect pill;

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

  final List<({DockText setting, double width, TextPainter painter})> _painters = [];

  /// [text] laid out as at its end, or ellipsized into [width].
  TextPainter _painterFor(DockText text, double width) {
    for (final p in _painters) {
      if (p.width == width && p.setting.sameSetting(text)) return p.painter;
    }
    final painter = width.isFinite ? text.painter(within: width) : text.painter();
    _painters.add((setting: text, width: width, painter: painter));
    return painter;
  }

  void _drop() {
    for (final p in _painters) {
      p.painter.dispose();
    }
    _painters.clear();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  /// Too little room to say anything in.
  static const double _kNarrowest = 16;

  List<DockDrawn> _draw() {
    // Before anything is taken for this frame: a change of song or a long
    // flight leaves old layouts behind.
    if (_painters.length >= 96) _drop();
    final drawn = <DockDrawn>[];
    final lines = dockLines(
      widget.frame,
      open: widget.open,
      mini: widget.mini,
      pill: widget.pill,
      playerWords: widget.playerWords,
      miniWords: widget.miniWords,
      miniControls: widget.miniControls,
    );
    for (final line in lines) {
      if (line.alpha <= 0 || line.maxWidth < _kNarrowest) continue;
      var painter = _painterFor(line.form, double.infinity);
      if (painter.width * line.scale > line.maxWidth) {
        // In steps, so a moving edge does not set the words again every frame.
        painter = _painterFor(line.form, (line.maxWidth / line.scale / 8).floor() * 8.0);
      }
      drawn.add((line: line, painter: painter));
    }
    return drawn;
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
      side: math.max(widget.open.width, widget.open.height),
      drawn: _draw(),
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
    // On the sheet and nowhere else.
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(
        _frame.surface.shift(shift), Radius.circular(_frame.radius)));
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
    canvas.restore();
  }

  static Rect _areaOf(DockDrawn d, Offset shift) {
    final at = d.line.anchor + shift;
    final scale = d.line.scale;
    return Rect.fromLTWH(at.dx, at.dy - d.painter.height * scale / 2, d.painter.width * scale,
        d.painter.height * scale);
  }

  /// The share of the hero's height its soft lower edge takes when open, and
  /// the fade below which the edge is simply hard.
  static const double _kSoftBand = 0.42, _kHard = 0.005;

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
      if (fade <= _kHard) {
        _mask.layer = null;
        scaled(context, offset);
        return;
      }
      final layer = _mask.layer ??= ShaderMaskLayer();
      layer
        // Always clear at the very foot, over a band that narrows: a foot left
        // partly there would be a hard line from the first frame.
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
          stops: [0.0, 1.0 - _kSoftBand * fade, 1.0],
        ).createShader(Offset.zero & window.size)
        ..maskRect = window.shift(offset)
        ..blendMode = BlendMode.dstIn;
      context.pushLayer(layer, scaled, offset);
    }

    _clip.layer = context.pushClipRRect(
      // The soft edge is a layer of its own, which a clip on the canvas would
      // not reach: a picture from the device or a placeholder has none.
      needsCompositing || _frame.edgeFade > _kHard,
      offset,
      window,
      RRect.fromRectAndRadius(window, Radius.circular(_frame.coverCorner)),
      soft,
      oldLayer: _clip.layer,
    );
  }
}
