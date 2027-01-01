// The glass ribbon of the Mine Music logo, drawn in code.
//
// It is one strip between two edges, A and B. Every pose has the same number
// of points with the same landmarks (start, peak, valley, peak, valley, end),
// so any pose can become any other by moving points. Nothing here keeps time:
// the caller says where the ribbon is, and the painter draws it.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Stretches between landmarks, and the points in each.
const int kRibbonParts = 5;
const int kRibbonStep = 22;
const int kRibbonPoints = kRibbonParts * kRibbonStep + 1;

/// Points across the strip.
const int _rows = 9;

/// Where the two edges are. The logo is 1 wide, its middle at (0, 0).
class RibbonPose {
  RibbonPose._(this.ax, this.ay, this.bx, this.by);

  factory RibbonPose.blank() => RibbonPose._(
        Float32List(kRibbonPoints),
        Float32List(kRibbonPoints),
        Float32List(kRibbonPoints),
        Float32List(kRibbonPoints),
      );

  final Float32List ax, ay, bx, by;

  void copyFrom(RibbonPose o) {
    ax.setAll(0, o.ax);
    ay.setAll(0, o.ay);
    bx.setAll(0, o.bx);
    by.setAll(0, o.by);
  }

  /// Sets every point: [edge] is asked for edge A (side 0) and B (side 1) at 0
  /// (start) to 1 (end).
  void trace(Offset Function(double t, int side) edge) {
    for (var i = 0; i < kRibbonPoints; i++) {
      final t = i / (kRibbonPoints - 1);
      final a = edge(t, 0), b = edge(t, 1);
      ax[i] = a.dx;
      ay[i] = a.dy;
      bx[i] = b.dx;
      by[i] = b.dy;
    }
  }

  /// Becomes the pose [t] of the way from [from] to [to], the start of the
  /// ribbon leading and its end following by [trail].
  void flow(RibbonPose from, RibbonPose to, double t, {double trail = .35}) {
    for (var i = 0; i < kRibbonPoints; i++) {
      final late = i / (kRibbonPoints - 1) * trail;
      final x = ((t - late) / (1 - trail)).clamp(0.0, 1.0);
      final k = x * x * (3 - 2 * x);
      ax[i] = from.ax[i] + (to.ax[i] - from.ax[i]) * k;
      ay[i] = from.ay[i] + (to.ay[i] - from.ay[i]) * k;
      bx[i] = from.bx[i] + (to.bx[i] - from.bx[i]) * k;
      by[i] = from.by[i] + (to.by[i] - from.by[i]) * k;
    }
  }

  /// Becomes the pose [t] of the way from [from] to [to].
  void lerp(RibbonPose from, RibbonPose to, double t) {
    for (var i = 0; i < kRibbonPoints; i++) {
      ax[i] = from.ax[i] + (to.ax[i] - from.ax[i]) * t;
      ay[i] = from.ay[i] + (to.ay[i] - from.ay[i]) * t;
      bx[i] = from.bx[i] + (to.bx[i] - from.bx[i]) * t;
      by[i] = from.by[i] + (to.by[i] - from.by[i]) * t;
    }
  }

  /// Scales about the middle, then moves.
  void place(double scale, Offset at) {
    for (var i = 0; i < kRibbonPoints; i++) {
      ax[i] = ax[i] * scale + at.dx;
      ay[i] = ay[i] * scale + at.dy;
      bx[i] = bx[i] * scale + at.dx;
      by[i] = by[i] * scale + at.dy;
    }
  }

  /// The logo's M.
  static final RibbonPose mark = _trace();

  // Both edges of the logo, as curves between its landmarks, in the pixels of
  // assets/images/mine_music_mark.png.
  static const List<double> _a = [
    225, 546, //
    330, 332, 382, 138, 447, 138,
    466, 138, 500, 541, 552, 541,
    582, 541, 634, 260, 688, 260,
    704, 260, 728, 470, 764, 470,
    786, 470, 815, 384, 846, 384,
  ];
  static const List<double> _b = [
    334, 548, //
    400, 500, 470, 150, 514, 150,
    556, 150, 572, 497, 630, 497,
    668, 497, 712, 267, 738, 267,
    768, 267, 778, 449, 815, 449,
    833, 449, 851, 410, 851, 391,
  ];

  static RibbonPose _trace() {
    final pose = RibbonPose.blank();
    void edge(List<double> c, Float32List xs, Float32List ys) {
      for (var part = 0; part < kRibbonParts; part++) {
        final o = part * 6;
        for (var k = 0; k <= kRibbonStep; k++) {
          final t = k / kRibbonStep, u = 1 - t;
          double at(int n) =>
              u * u * u * c[o + n] +
              3 * u * u * t * c[o + 2 + n] +
              3 * u * t * t * c[o + 4 + n] +
              t * t * t * c[o + 6 + n];
          final i = part * kRibbonStep + k;
          xs[i] = (at(0) - 538) / 626;
          ys[i] = (at(1) - 343) / 626;
        }
      }
    }

    edge(_a, pose.ax, pose.ay);
    edge(_b, pose.bx, pose.by);
    return pose;
  }
}

/// What the ribbon is made of.
class RibbonInk {
  const RibbonInk({
    required this.deep,
    required this.body,
    required this.lit,
    required this.rim,
    this.solid = 1,
    this.density = 1,
  });

  /// Clear glass on a dark page: the logo.
  static const RibbonInk ice = RibbonInk(
    deep: Color(0xFF1B2230),
    body: Color(0xFF8795B5),
    lit: Color(0xFFF4F8FF),
    rim: Color(0xFFFFFFFF),
  );

  final Color deep, body, lit, rim;

  /// 0 to 1: how much of the ribbon there is.
  final double solid;

  /// 0 to 1: how much of the page its body hides; the edges stay crisp.
  final double density;

  RibbonInk faded(double by) =>
      RibbonInk(
          deep: deep,
          body: body,
          lit: lit,
          rim: rim,
          solid: solid * by,
          density: density);

  static RibbonInk lerp(RibbonInk a, RibbonInk b, double t) => RibbonInk(
        deep: Color.lerp(a.deep, b.deep, t)!,
        body: Color.lerp(a.body, b.body, t)!,
        lit: Color.lerp(a.lit, b.lit, t)!,
        rim: Color.lerp(a.rim, b.rim, t)!,
        solid: a.solid + (b.solid - a.solid) * t,
        density: a.density + (b.density - a.density) * t,
      );
}

/// Draws ribbons. Keeps its buffers, so one per ribbon on screen.
class RibbonBrush {
  final Float32List _xy = Float32List(kRibbonPoints * _rows * 2);
  final Int32List _colors = Int32List(kRibbonPoints * _rows);
  final Paint _fill = Paint()..isAntiAlias = true;
  final Paint _line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..isAntiAlias = true;

  // The triangles of one stretch; the same for every stretch.
  static final Uint16List _indices = () {
    final out = Uint16List(kRibbonStep * (_rows - 1) * 6);
    var n = 0;
    for (var i = 0; i < kRibbonStep; i++) {
      for (var r = 0; r < _rows - 1; r++) {
        final p = i * _rows + r;
        out[n++] = p;
        out[n++] = p + 1;
        out[n++] = p + _rows;
        out[n++] = p + 1;
        out[n++] = p + _rows + 1;
        out[n++] = p + _rows;
      }
    }
    return out;
  }();

  /// [drawn] is how much of the length is there (0 to 1, from the start).
  /// [light] moves the reflections along the strip.
  void paint(
    Canvas canvas,
    RibbonPose pose,
    RibbonInk ink, {
    double drawn = 1,
    double light = 0,
    double rimWidth = 1.4,
  }) {
    if (ink.solid <= 0.004 || drawn <= 0) return;
    _shade(pose, ink, light);
    final end = (drawn.clamp(0.0, 1.0)) * (kRibbonPoints - 1);
    // The far end first: in the logo each leg passes in front of the next.
    for (var part = kRibbonParts - 1; part >= 0; part--) {
      final first = part * kRibbonStep;
      if (first >= end) continue;
      final last = math.min(first + kRibbonStep, end.ceil());
      final steps = last - first;
      final from = first * _rows;
      final count = (steps + 1) * _rows;
      final vertices = Vertices.raw(
        VertexMode.triangles,
        Float32List.sublistView(_xy, from * 2, (from + count) * 2),
        colors: Int32List.sublistView(_colors, from, from + count),
        indices: Uint16List.sublistView(
            _indices, 0, steps * (_rows - 1) * 6),
      );
      canvas.drawVertices(vertices, BlendMode.dst, _fill);
      vertices.dispose();
      _rim(canvas, pose, ink, first, last, rimWidth,
          open: part > 0, closed: last < kRibbonPoints - 1);
    }
  }

  void _rim(Canvas canvas, RibbonPose p, RibbonInk ink, int first, int last,
      double width, {required bool open, required bool closed}) {
    Path edge(Float32List xs, Float32List ys) {
      final path = Path()..moveTo(xs[first], ys[first]);
      for (var i = first + 1; i <= last; i++) {
        path.lineTo(xs[i], ys[i]);
      }
      return path;
    }

    final a = edge(p.ax, p.ay), b = edge(p.bx, p.by);
    // A soft wide line under a thin sharp one reads as the thickness of glass.
    _line
      ..strokeWidth = width * 3.2
      ..color = ink.rim.withValues(alpha: .13 * ink.solid);
    canvas
      ..drawPath(a, _line)
      ..drawPath(b, _line);
    _line
      ..strokeWidth = width
      ..color = ink.rim.withValues(alpha: .74 * ink.solid);
    canvas
      ..drawPath(a, _line)
      ..drawPath(b, _line);
    void cap(int i) =>
        canvas.drawLine(Offset(p.ax[i], p.ay[i]), Offset(p.bx[i], p.by[i]), _line);
    if (!open) cap(first);
    if (last == kRibbonPoints - 1 || closed && last % kRibbonStep != 0) cap(last);
  }

  void _shade(RibbonPose p, RibbonInk ink, double light) {
    var n = 0;
    for (var i = 0; i < kRibbonPoints; i++) {
      final i0 = i == 0 ? 0 : i - 1;
      final i1 = i == kRibbonPoints - 1 ? i : i + 1;
      final dx = (p.ax[i1] + p.bx[i1] - p.ax[i0] - p.bx[i0]);
      final dy = (p.ay[i1] + p.by[i1] - p.ay[i0] - p.by[i0]);
      final len = math.sqrt(dx * dx + dy * dy) + 1e-6;
      final flat = (dx / len).abs();
      final fall = dy / len; // below 0 going up, above 0 coming down
      // Which way it bends, from the change of direction.
      final p0 = math.max(i - 3, 0), p1 = math.min(i + 3, kRibbonPoints - 1);
      final bendY = (p.ay[p0] + p.by[p0] + p.ay[p1] + p.by[p1]) / 2 -
          (p.ay[i] + p.by[i]);
      final crest = (bendY / (len * .8)).clamp(-1.0, 1.0);
      final t = i / (kRibbonPoints - 1);
      // A bend bulges between its edges, as a real strip's outline does.
      final wx = p.bx[i] - p.ax[i], wy = p.by[i] - p.ay[i];
      final nearEnd = math.min(1.0, math.min(i, kRibbonPoints - 1 - i) / 8);
      final bulge = -crest * nearEnd * flat * flat * math.sqrt(wx * wx + wy * wy) * .1;
      for (var r = 0; r < _rows; r++) {
        final v = r / (_rows - 1);
        _xy[n * 2] = p.ax[i] + wx * v;
        _xy[n * 2 + 1] = p.ay[i] + wy * v + bulge * 4 * v * (1 - v);
        _colors[n] = _tone(ink, t, v, flat, fall, crest, light);
        n++;
      }
    }
  }

  static int _tone(RibbonInk ink, double t, double v, double flat, double fall,
      double crest, double light) {
    final up = fall < 0 ? -fall : 0.0;
    final down = fall > 0 ? fall : 0.0;
    // Crests catch the lamp above; the legs are seen edge on and go dark.
    final bend = flat * flat * crest;
    var l = .17 + (bend > 0 ? .95 : -.30) * bend;
    l += .12 * down - .05 * up * v;
    // Two soft panes of light, sliding with [light].
    l += .30 * _pane(t * 2.35 + v * .34 - light, .30);
    l += .15 * _pane(t * 3.9 - v * .5 - light * 1.7 + .55, .16);
    // Glass brightens towards its edges.
    final e = (v * 2 - 1).abs();
    l += .26 * e * e * e * e;
    l = l.clamp(0.0, 1.0);
    final Color c = l < .5
        ? Color.lerp(ink.deep, ink.body, l * 2)!
        : Color.lerp(ink.body, ink.lit, (l - .5) * 2)!;
    final a = (.80 + .20 * math.min(1, l * 1.5)) * ink.solid * ink.density;
    return c.withValues(alpha: a).toARGB32();
  }

  /// A bump of half width [w] around every whole number.
  static double _pane(double x, double w) {
    final d = (x - x.roundToDouble()).abs() / w;
    if (d >= 1) return 0;
    final k = 1 - d * d;
    return k * k;
  }
}
