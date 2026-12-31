// lib/widgets/player_dock.dart
//
// The slide between the open player and the mini player pill: its geometry, and
// where its two ends are.
// Plan: docs/PLAN-motion-perf-downloads.md (P3). The idea of a docking artwork is
// BitChord's PlayerDock (GPLv3; no code copied).
//
// The sheet BECOMES the pill. One progress value drives one surface from the
// whole screen to the pill's bounds, and with it the cover, the two lines of
// text and the pill's controls. The ends live in different subtrees (the pill in
// the nav bar or floating, the player inside its own navigator), so nothing is
// shared layout: each end reports itself here, the overlay meets them in screen
// coordinates and draws the travelling copies (dock_flight.dart).
//
// Rules that keep it cheap and legal:
//   * Rects are read from the previous frame's layout during the overlay's
//     build. Nothing here triggers a rebuild.
//   * Hiding the real cover, words and controls while their copies fly is a
//     paint-level gate (markNeedsPaint), so it may be flipped mid-build and
//     costs no layout.
//   * When an end is missing (pill hidden, a player subroute, reduce motion)
//     the overlay keeps its plain slide. Nothing is guessed. With lyrics or
//     the queue open, the small header is the end that docks.

import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

// The flight, in closing progress c = 1 - t (0 the open player, 1 the pill).

/// The player's deck and details are painted over between these.
const double kDockFadeFrom = 0.15, kDockFadeTo = 0.60;

/// The pill's controls come in between these.
const double kDockControlsFrom = 0.72, kDockControlsTo = 0.94;

/// From here the painted wash draws back into the cover, uncovering the pill's
/// own glass.
const double kDockUncoverFrom = 0.80;

/// From here the player takes no more touches, and the pill under it does.
const double kDockInertFrom = 0.50;

/// The two lines change from the player's type to the pill's here, mid-flight.
const double kDockPillTypeFrom = 0.50;

/// The pill's corner, and how soon the sheet has it.
const double kDockPillRadius = 26, kDockRadiusBy = 0.08;

/// One frame of the slide, worked out by [dockFrame]. All rects are global.
@immutable
class DockFrame {
  const DockFrame({
    required this.c,
    required this.surface,
    required this.radius,
    required this.cover,
    required this.coverCorner,
    required this.edgeFade,
    required this.wash,
    required this.washRadius,
    required this.washAlpha,
    required this.shadow,
    required this.controls,
  });

  /// Closing progress: 0 the open player, 1 the pill.
  final double c;

  /// The sheet.
  final Rect surface;
  final double radius;

  /// The travelling artwork.
  final Rect cover;
  final double coverCorner;

  /// How much of the hero's soft bottom edge is still shown (1 = as in the
  /// open player, 0 = the cover's hard edge).
  final double edgeFade;

  /// The painted fill over the player: the sheet itself, until it draws back
  /// into the cover.
  final Rect wash;
  final double washRadius;
  final double washAlpha;

  /// Strength of the sheet's own shadow, 0 at both ends (the pill has its own).
  final double shadow;

  /// How far in the pill's controls are.
  final double controls;

  /// Under the wash nothing of the player can show, so it is not painted.
  bool get playerHidden => c >= kDockFadeTo;

  /// The player is fading away: it takes no touches any more.
  bool get inert => c >= kDockInertFrom;
}

/// [x] from [from] to [to] as 0..1, eased at both ends.
double dockRamp(double x, double from, double to) {
  final v = ((x - from) / (to - from)).clamp(0.0, 1.0);
  return v * v * (3 - 2 * v);
}

/// The slide at panel progress [t] (1 open, 0 on the pill).
///
/// The sheet's top edge is linear in progress, from the top of the screen to the
/// top of the pill, so with a travel of `pill.top` it stays under the finger.
/// Its sides and foot close in later (quadratically). The artwork's centre is
/// linear between its two places; its size closes in sooner than linear, which
/// keeps it clear of the words and lets its top ride the sheet's.
DockFrame dockFrame({
  required double t,
  required Size screen,
  required Rect pill,
  required Rect mini,
  required Rect open,
  required double miniCorner,
  required double openCorner,
  bool softEdge = true,
}) {
  final c = 1.0 - t.clamp(0.0, 1.0);
  final k = c * c;
  final surface = Rect.fromLTRB(
    lerpDouble(0, pill.left, k)!,
    lerpDouble(0, pill.top, c)!,
    lerpDouble(screen.width, pill.right, k)!,
    lerpDouble(screen.height, pill.bottom, k)!,
  );
  final radius = kDockPillRadius * math.min(1.0, c / kDockRadiusBy);

  final e = c + c * c * (1 - c);
  final cover = Rect.fromCenter(
    center: Offset.lerp(open.center, mini.center, c)!,
    width: lerpDouble(open.width, mini.width, e)!,
    height: lerpDouble(open.height, mini.height, e)!,
  );
  final coverCorner = lerpDouble(openCorner, miniCorner, c)!;

  final u = ((c - kDockUncoverFrom) / (1 - kDockUncoverFrom)).clamp(0.0, 1.0);
  return DockFrame(
    c: c,
    surface: surface,
    radius: radius,
    cover: cover,
    coverCorner: coverCorner,
    edgeFade: softEdge ? (1 - 2 * c).clamp(0.0, 1.0) : 0.0,
    wash: Rect.lerp(surface, cover, u)!,
    washRadius: lerpDouble(radius, coverCorner, u)!,
    washAlpha: dockRamp(c, kDockFadeFrom, kDockFadeTo) * (1 - u * u),
    shadow: math.min(1.0, c / 0.1) * (1 - dockRamp(c, kDockFadeTo, 1.0)),
    controls: dockRamp(c, kDockControlsFrom, kDockControlsTo),
  );
}

/// A paragraph at one end of the slide: where it stands and everything it takes
/// to set the same lines again.
@immutable
class DockText {
  const DockText({
    required this.rect,
    required this.laidOut,
    required this.text,
    required this.textAlign,
    required this.textDirection,
    required this.textScaler,
    required this.maxLines,
    required this.ellipsis,
    required this.locale,
    required this.strutStyle,
    required this.textWidthBasis,
    required this.textHeightBehavior,
    required this.minWidth,
    required this.maxWidth,
  });

  factory DockText.of(RenderParagraph p) {
    final ellipsis = p.overflow == TextOverflow.ellipsis;
    return DockText(
      rect: MatrixUtils.transformRect(p.getTransformTo(null), Offset.zero & p.size),
      laidOut: p.size,
      text: p.text,
      textAlign: p.textAlign,
      textDirection: p.textDirection,
      textScaler: p.textScaler,
      maxLines: p.maxLines,
      ellipsis: ellipsis,
      locale: p.locale,
      strutStyle: p.strutStyle,
      textWidthBasis: p.textWidthBasis,
      textHeightBehavior: p.textHeightBehavior,
      minWidth: p.constraints.minWidth,
      maxWidth: p.softWrap || ellipsis ? p.constraints.maxWidth : double.infinity,
    );
  }

  /// On screen, through every transform above it.
  final Rect rect;

  /// Its own size, before those transforms.
  final Size laidOut;
  final InlineSpan text;
  final TextAlign textAlign;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final int? maxLines;
  final bool ellipsis;
  final Locale? locale;
  final StrutStyle? strutStyle;
  final TextWidthBasis textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final double minWidth;
  final double maxWidth;

  /// How much the transforms above scale it.
  double get scale => laidOut.height <= 0 ? 1.0 : rect.height / laidOut.height;

  /// The size of its type on screen.
  double get fontSize {
    final size = text.style?.fontSize;
    return size == null ? rect.height : textScaler.scale(size) * scale;
  }

  DockText shift(Offset by) => DockText(
        rect: rect.shift(by),
        laidOut: laidOut,
        text: text,
        textAlign: textAlign,
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: maxLines,
        ellipsis: ellipsis,
        locale: locale,
        strutStyle: strutStyle,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        minWidth: minWidth,
        maxWidth: maxWidth,
      );

  /// The same paragraph, wherever it stands.
  bool sameSetting(DockText o) =>
      text == o.text &&
      textAlign == o.textAlign &&
      textDirection == o.textDirection &&
      textScaler == o.textScaler &&
      maxLines == o.maxLines &&
      ellipsis == o.ellipsis &&
      locale == o.locale &&
      strutStyle == o.strutStyle &&
      textWidthBasis == o.textWidthBasis &&
      textHeightBehavior == o.textHeightBehavior &&
      minWidth == o.minWidth &&
      maxWidth == o.maxWidth;

  TextPainter painter() => TextPainter(
        text: text,
        textAlign: textAlign,
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: maxLines,
        ellipsis: ellipsis ? '\u2026' : null,
        locale: locale,
        strutStyle: strutStyle,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
      )..layout(minWidth: minWidth, maxWidth: maxWidth);
}

/// Where a line in flight is drawn.
@immutable
class DockLine {
  const DockLine({required this.form, required this.anchor, required this.scale, this.alpha = 1});

  /// Which end's setting of the words is drawn.
  final DockText form;

  /// The middle of its left edge.
  final Offset anchor;

  /// Applied to [form] as it was laid out.
  final double scale;
  final double alpha;
}

/// A line that stands at [open] in the player and at [pill] in the mini player,
/// at closing progress [c]: it moves and shrinks in a straight line, in the
/// player's type for the first half and in the pill's for the second, so both
/// ends are the real thing.
DockLine dockLine(double c, {required DockText open, required DockText pill}) {
  final ratio = open.fontSize <= 0 ? 1.0 : pill.fontSize / open.fontSize;
  final size = lerpDouble(1, ratio, c)!;
  final form = c < kDockPillTypeFrom ? open : pill;
  return DockLine(
    form: form,
    anchor: Offset.lerp(open.rect.centerLeft, pill.rect.centerLeft, c)!,
    scale: c < kDockPillTypeFrom ? size * open.scale : size / ratio * pill.scale,
  );
}

/// The parts of the two ends, besides the two artworks.
enum DockSlot {
  /// The pill itself: what the sheet becomes.
  pill,

  /// The pill's title and artist, and its transport glyphs.
  miniWords,
  miniControls,

  /// The player's title and artist.
  playerWords,
}

class PlayerDock extends ChangeNotifier {
  PlayerDock._();

  static final PlayerDock instance = PlayerDock._();

  BuildContext? _mini;
  double _miniCorner = 8;
  BuildContext? _art;
  double _artCorner = 0;
  bool _artSoftEdge = true;
  WidgetBuilder? _sleeve;
  bool _docking = false;
  final Map<DockSlot, BuildContext> _slots = {};

  /// The flight is drawing its own copies: the real ones stand aside.
  bool get docking => _docking;

  void setDocking(bool value) {
    if (_docking == value) return;
    _docking = value;
    notifyListeners();
  }

  void attachMini(BuildContext context, double corner) {
    _mini = context;
    _miniCorner = corner;
  }

  void detachMini(BuildContext context) {
    if (identical(_mini, context)) _mini = null;
  }

  /// [softEdge]: the artwork fades out at the bottom (the full-size hero), so
  /// the flying copy starts with that fade. The small lyric and queue header
  /// covers have hard edges.
  void attachArt(
    BuildContext context, {
    required double corner,
    required WidgetBuilder sleeve,
    bool softEdge = true,
  }) {
    _art = context;
    _artCorner = corner;
    _artSoftEdge = softEdge;
    _sleeve = sleeve;
  }

  void detachArt(BuildContext context) {
    if (!identical(_art, context)) return;
    _art = null;
    _sleeve = null;
  }

  void attach(DockSlot slot, BuildContext context) => _slots[slot] = context;

  void detach(DockSlot slot, BuildContext context) {
    if (identical(_slots[slot], context)) _slots.remove(slot);
  }

  double get miniCorner => _miniCorner;
  double get artCorner => _artCorner;
  bool get artSoftEdge => _artSoftEdge;
  WidgetBuilder? get sleeve => _sleeve;

  /// The mini player's cover on screen (through every transform above it),
  /// as last laid out.
  Rect? miniRect() => _rectOf(_mini);

  /// The player's artwork on screen, as last laid out.
  Rect? artRect() => _rectOf(_art);

  /// The pill on screen, as last laid out.
  Rect? pillRect() => _rectOf(_slots[DockSlot.pill]);

  /// The paragraphs under [slot], in order.
  List<DockText> texts(DockSlot slot) {
    final box = _boxOf(_slots[slot]);
    if (box == null) return const [];
    final out = <DockText>[];
    void walk(RenderObject object) {
      if (object is RenderParagraph) {
        if (object.hasSize && !object.size.isEmpty) out.add(DockText.of(object));
        return;
      }
      object.visitChildren(walk);
    }

    walk(box);
    return out;
  }

  /// Upward pulls on a mini player hosted where the overlay's own drag
  /// handlers do not reach (the nav bar). Set by the overlay.
  void Function(double dy)? onPull;
  void Function(double velocity)? onPullEnd;

  /// The system took the finger away: no release, nothing was decided.
  VoidCallback? onPullCancel;

  @visibleForTesting
  void debugReset() {
    _mini = null;
    _art = null;
    _sleeve = null;
    _slots.clear();
    _docking = false;
    onPull = null;
    onPullEnd = null;
    onPullCancel = null;
  }

  static RenderBox? _boxOf(BuildContext? context) {
    if (context == null) return null;
    final Element element;
    try {
      element = context as Element;
      if (!element.mounted) return null;
    } catch (_) {
      return null;
    }
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
    return box;
  }

  static Rect? _rectOf(BuildContext? context) {
    final box = _boxOf(context);
    if (box == null) return null;
    return Rect.fromPoints(
        box.localToGlobal(Offset.zero), box.localToGlobal(box.size.bottomRight(Offset.zero)));
  }
}

/// Reports [child] as the mini player's cover, and hides it while the
/// player's artwork is flying to or from it.
class DockMiniArt extends StatefulWidget {
  const DockMiniArt({super.key, required this.corner, required this.child});

  final double corner;
  final Widget child;

  @override
  State<DockMiniArt> createState() => _DockMiniArtState();
}

class _DockMiniArtState extends State<DockMiniArt> {
  @override
  void initState() {
    super.initState();
    PlayerDock.instance.attachMini(context, widget.corner);
  }

  @override
  void didUpdateWidget(DockMiniArt old) {
    super.didUpdateWidget(old);
    PlayerDock.instance.attachMini(context, widget.corner);
  }

  @override
  void dispose() {
    PlayerDock.instance.detachMini(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _DockGate(child: widget.child);
}

/// Reports [child] as the open player's artwork (while [enabled]) and hides it
/// while its copy flies. [sleeve] builds that copy: the same image, from the
/// same cache entry.
class DockPlayerArt extends StatefulWidget {
  const DockPlayerArt({
    super.key,
    required this.enabled,
    required this.corner,
    required this.sleeve,
    required this.child,
    this.softEdge = true,
  });

  final bool enabled;
  final double corner;
  final bool softEdge;
  final WidgetBuilder sleeve;
  final Widget child;

  @override
  State<DockPlayerArt> createState() => _DockPlayerArtState();
}

class _DockPlayerArtState extends State<DockPlayerArt> {
  void _sync() {
    if (widget.enabled) {
      PlayerDock.instance.attachArt(
        context,
        corner: widget.corner,
        sleeve: widget.sleeve,
        softEdge: widget.softEdge,
      );
    } else {
      PlayerDock.instance.detachArt(context);
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(DockPlayerArt old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    PlayerDock.instance.detachArt(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _DockGate(off: !widget.enabled, child: widget.child);
}

/// Reports [child] as one part of an end of the slide (while [enabled]). With
/// [hides], it is not painted while the copies fly; the pill itself is never
/// hidden, its glass is what the sheet uncovers.
class DockAnchor extends StatefulWidget {
  const DockAnchor({
    super.key,
    required this.slot,
    required this.child,
    this.enabled = true,
    this.hides = true,
  });

  final DockSlot slot;
  final bool enabled;
  final bool hides;
  final Widget child;

  @override
  State<DockAnchor> createState() => _DockAnchorState();
}

class _DockAnchorState extends State<DockAnchor> {
  void _sync() {
    if (widget.enabled) {
      PlayerDock.instance.attach(widget.slot, context);
    } else {
      PlayerDock.instance.detach(widget.slot, context);
    }
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(DockAnchor old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    PlayerDock.instance.detach(widget.slot, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _DockGate(off: !widget.enabled || !widget.hides, child: widget.child);
}

class _DockGate extends SingleChildRenderObjectWidget {
  const _DockGate({super.child, this.off = false});

  /// Never hide (this one is not taking part).
  final bool off;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderDockGate(PlayerDock.instance, off);

  @override
  void updateRenderObject(BuildContext context, RenderDockGate renderObject) => renderObject.off = off;
}

/// Skips its child's paint while the copies fly. Layout and hits are untouched.
@visibleForTesting
class RenderDockGate extends RenderProxyBox {
  RenderDockGate(this._dock, this._off);

  final PlayerDock _dock;
  bool _off;
  set off(bool v) {
    if (v == _off) return;
    _off = v;
    markNeedsPaint();
  }

  bool get hidden => !_off && _dock.docking;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _dock.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _dock.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (hidden) return;
    super.paint(context, offset);
  }
}
