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
const double kDockFadeFrom = 0.30, kDockFadeTo = 0.72;

/// With a full-size cover the words stand under it and leave between these, and
/// the pill's words come in beside it between the next two: never both, and no
/// pause between them, in which the sheet would be an empty box.
const double kDockWordsOutFrom = 0.60, kDockWordsOutTo = 0.745;
const double kDockWordsInFrom = kDockWordsOutTo, kDockWordsInTo = 0.87;

/// The pill's controls come in with its words.
const double kDockControlsFrom = kDockWordsInFrom, kDockControlsTo = kDockWordsInTo;

/// The sheet takes on the pill's tint and hairline between these, and only from
/// [kDockSettleFrom] gives way to the pill's own glass, whose outline it all but
/// has by then.
const double kDockTintFrom = 0.60, kDockSettleFrom = 0.97;

/// The player's small buttons beside its title have faded out by here, while
/// they are still on the title's row.
const double kDockDetailsTo = 0.25;

/// The controls in flight take no taps before this.
const double kDockTapFrom = 0.97;

/// The hero's soft lower edge has narrowed away by here.
const double kDockHardEdgeAt = 0.70;

/// The sheet and the cover keep pace with progress up to here, then ease into
/// the pill (see [dockShape]).
const double kDockEaseInFrom = 0.70;

/// How late the cover gives up its size: closing progress to this power.
const double kDockCoverEase = 1.8;

/// From here the player takes no more touches, and the pill under it does.
const double kDockInertFrom = 0.50;

/// A header's lines, which stay beside their cover all the way, change from the
/// player's type to the pill's here.
const double kDockPillTypeFrom = 0.50;

/// The pill's corner, and how soon the sheet has it.
const double kDockPillRadius = 26, kDockRadiusBy = 0.08;

/// One frame of the slide, worked out by [dockFrame]. All rects are global.
@immutable
class DockFrame {
  const DockFrame({
    required this.c,
    required this.shape,
    required this.surface,
    required this.radius,
    required this.cover,
    required this.coverCorner,
    required this.edgeFade,
    required this.washAlpha,
    required this.pillLook,
    required this.shadow,
    required this.controls,
  });

  /// Closing progress: 0 the open player, 1 the pill.
  final double c;

  /// How far the shapes have got ([dockShape] of [c]).
  final double shape;

  /// The sheet, and the painted fill over the player with it.
  final Rect surface;
  final double radius;

  /// The travelling artwork.
  final Rect cover;
  final double coverCorner;

  /// How much of the hero's soft bottom edge is still shown (1 = as in the
  /// open player, 0 = the cover's hard edge).
  final double edgeFade;

  /// How solid the fill over the sheet is.
  final double washAlpha;

  /// How far the fill has taken on the pill's tint and hairline.
  final double pillLook;

  /// Strength of the sheet's own shadow, 0 at both ends (the pill has its own).
  final double shadow;

  /// How far in the pill's controls are.
  final double controls;

  /// Under the wash nothing of the player can show, so it is not painted.
  bool get playerHidden => c >= kDockFadeTo;

  /// The player is fading away: it takes no touches any more.
  bool get inert => c >= kDockInertFrom;

  /// The controls in flight are all but on the pill's own ([mini] being the
  /// resting cover they ride level with), so a tap on one means that button.
  bool controlsInPlace(Rect mini) =>
      c >= kDockTapFrom && (cover.center.dy - mini.center.dy).abs() <= 8;
}

/// Whether two measured rects are one, rounding aside.
bool dockNear(Rect a, Rect b) =>
    (a.left - b.left).abs() < 0.05 &&
    (a.top - b.top).abs() < 0.05 &&
    (a.right - b.right).abs() < 0.05 &&
    (a.bottom - b.bottom).abs() < 0.05;

/// [x] from [from] to [to] as 0..1, eased at both ends.
double dockRamp(double x, double from, double to) {
  final v = ((x - from) / (to - from)).clamp(0.0, 1.0);
  return v * v * (3 - 2 * v);
}

/// How far the shapes are at closing progress [c]: [c] itself up to
/// [kDockEaseInFrom], then a little ahead of it, arriving at 1 with no speed of
/// its own. The last stretch of a flight, which a spring spends the longest over,
/// then has next to nothing left to change.
double dockShape(double c) {
  if (c <= kDockEaseInFrom) return c;
  const rest = 1.0 - kDockEaseInFrom;
  final u = (c - kDockEaseInFrom) / rest;
  return c + rest * u * u * (1.0 - u);
}

/// The slide at panel progress [t] (1 open, 0 on the pill).
///
/// The sheet's top edge is linear in progress, from the top of the screen to the
/// top of the pill, so with a travel of `pill.top` it stays under the finger,
/// until it eases into place at the end ([dockShape]). Its sides and foot close
/// in later (quadratically).
///
/// The artwork is held to the sheet: its distance under the top edge grows from
/// the open player's to the pill's, which makes its top linear too, and it keeps
/// its size until late ([kDockCoverEase]) so that it goes on filling the sheet.
/// Its left edge closes in with its size, so it never leaves the sheet's sides.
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
  final g = dockShape(c);
  final k = g * g;
  final surface = Rect.fromLTRB(
    lerpDouble(0, pill.left, k)!,
    lerpDouble(0, pill.top, g)!,
    lerpDouble(screen.width, pill.right, k)!,
    lerpDouble(screen.height, pill.bottom, k)!,
  );
  final radius = kDockPillRadius * math.min(1.0, c / kDockRadiusBy);

  final e = math.pow(g, kDockCoverEase).toDouble();
  final top = lerpDouble(open.top, mini.top, g)!;
  final cover = Rect.fromLTWH(
    lerpDouble(open.left, mini.left, e)!,
    top,
    lerpDouble(open.width, mini.width, e)!,
    // A short screen's sheet can close faster than the cover shrinks.
    math.max(0.0, math.min(lerpDouble(open.height, mini.height, e)!, surface.bottom - top)),
  );

  final settled = dockRamp(c, kDockSettleFrom, 1.0);
  return DockFrame(
    c: c,
    shape: g,
    surface: surface,
    radius: radius,
    cover: cover,
    coverCorner: lerpDouble(openCorner, miniCorner, g)!,
    edgeFade: softEdge ? 1 - dockRamp(c, 0, kDockHardEdgeAt) : 0.0,
    washAlpha: dockRamp(c, kDockFadeFrom, kDockFadeTo) * (1 - settled),
    pillLook: dockRamp(c, kDockTintFrom, kDockSettleFrom),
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

  /// The same paragraph in the same place.
  bool sameAs(DockText o) => dockNear(rect, o.rect) && sameSetting(o);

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

  /// Set as at its own end, or [within] less room than that.
  TextPainter painter({double? within}) => TextPainter(
        text: text,
        textAlign: textAlign,
        textDirection: textDirection,
        textScaler: textScaler,
        maxLines: maxLines,
        ellipsis: ellipsis || within != null ? '\u2026' : null,
        locale: locale,
        strutStyle: strutStyle,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
      )..layout(
          minWidth: within == null ? minWidth : 0,
          maxWidth: within == null ? maxWidth : math.min(maxWidth, within));
}

/// Where a line in flight is drawn.
@immutable
class DockLine {
  const DockLine({
    required this.form,
    required this.anchor,
    required this.scale,
    this.alpha = 1,
    this.maxWidth = double.infinity,
  });

  /// Which end's setting of the words is drawn.
  final DockText form;

  /// The middle of its left edge.
  final Offset anchor;

  /// Applied to [form] as it was laid out.
  final double scale;
  final double alpha;

  /// The most room it has on screen: a longer line ends in an ellipsis.
  final double maxWidth;
}

/// The words and glyphs in flight at [f], in the order title, artist, controls.
///
/// [open], [mini] and [pill] are the resting rects: the two artworks and the
/// pill. [playerWords] and [miniWords] are each end's title and artist.
///
/// Nothing is ever drawn over the cover. Under a full-size cover the player's
/// words stay under it until they have gone, and the pill's then come in to its
/// right and ride with it to their places. A header's words (lyrics, queue) are
/// beside their cover already, and stay there. The controls keep their place
/// from the sheet's right edge and ride level with the cover.
List<DockLine> dockLines(
  DockFrame f, {
  required Rect open,
  required Rect mini,
  required Rect pill,
  required List<DockText> playerWords,
  required List<DockText> miniWords,
  required List<DockText> miniControls,
}) {
  final c = f.c;
  final cover = f.cover;
  final shift = f.surface.right - pill.right;

  // Where words beside the cover have to end: short of the controls, or of the
  // sheet's own edge.
  var end = f.surface.right - 8;
  for (final glyph in miniControls) {
    end = math.min(end, glyph.rect.left + shift - 2);
  }

  final beside = playerWords.isNotEmpty && playerWords.first.rect.left >= open.right - 1;
  final lines = <DockLine>[];

  /// The pill's line [i], beside the cover as it stands beside the pill's.
  DockLine pillLine(int i, double alpha) {
    final to = miniWords[i].rect;
    final x = cover.right + (to.left - mini.right);
    return DockLine(
      form: miniWords[i],
      anchor: Offset(x, cover.center.dy + (to.center.dy - mini.center.dy)),
      scale: miniWords[i].scale,
      alpha: alpha,
      maxWidth: end - x,
    );
  }

  if (beside) {
    final limit = lerpDouble(
        f.surface.right - 8, end, dockRamp(c, kDockFadeTo, kDockControlsFrom))!;
    for (var i = 0; i < math.max(playerWords.length, miniWords.length); i++) {
      if (i >= playerWords.length) {
        lines.add(pillLine(i, dockRamp(c, kDockWordsInFrom, kDockWordsInTo)));
        continue;
      }
      final from = playerWords[i];
      // A line the pill does not have heads for the place under its last one.
      final to = i < miniWords.length
          ? miniWords[i].rect
          : (miniWords.isEmpty ? from.rect : miniWords.last.rect.translate(0, miniWords.last.rect.height));
      final gap = lerpDouble(from.rect.left - open.right,
          miniWords.isEmpty ? from.rect.left - open.right : to.left - mini.right, f.shape)!;
      final dy = lerpDouble(
          from.rect.center.dy - open.center.dy,
          miniWords.isEmpty ? from.rect.center.dy - open.center.dy : to.center.dy - mini.center.dy,
          f.shape)!;
      final x = cover.right + gap;
      var form = from;
      var scale = from.scale;
      var alpha = 1.0;
      if (i < miniWords.length) {
        final ratio = from.fontSize <= 0 ? 1.0 : miniWords[i].fontSize / from.fontSize;
        final size = lerpDouble(1, ratio, c)!;
        if (c < kDockPillTypeFrom) {
          scale = size * from.scale;
        } else {
          form = miniWords[i];
          scale = size / ratio * form.scale;
        }
      } else {
        alpha = 1 - dockRamp(c, 0.15, 0.60);
      }
      lines.add(DockLine(
        form: form,
        anchor: Offset(x, cover.center.dy + dy),
        scale: scale,
        alpha: alpha,
        maxWidth: limit - x,
      ));
    }
  } else {
    final out = 1 - dockRamp(c, kDockWordsOutFrom, kDockWordsOutTo);
    for (final from in playerWords) {
      lines.add(DockLine(
        form: from,
        // Under the cover by the gap it has open, in from its left edge as open.
        anchor: Offset(cover.left + (from.rect.left - open.left),
            cover.bottom + (from.rect.center.dy - open.bottom)),
        scale: from.scale,
        alpha: out,
      ));
    }
    final incoming = dockRamp(c, kDockWordsInFrom, kDockWordsInTo);
    for (var i = 0; i < miniWords.length; i++) {
      lines.add(pillLine(i, incoming));
    }
  }

  for (final glyph in miniControls) {
    lines.add(DockLine(
      form: glyph,
      anchor: Offset(glyph.rect.left + shift,
          cover.center.dy + (glyph.rect.center.dy - mini.center.dy)),
      scale: glyph.scale,
      alpha: f.controls,
    ));
  }
  return lines;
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

  /// While [docking], whether the pill's buttons may act: until then they are
  /// not to be seen, and a touch on one is a touch on the pill. Read by hit
  /// tests only.
  bool controlsInPlace = false;

  /// How much of the player's small buttons shows ([DockDetails]).
  Animation<double> get details => _details;
  final ProxyAnimation _details = ProxyAnimation(kAlwaysCompleteAnimation);

  void showDetails(double alpha) {
    if (alpha == _details.value) return;
    _details.parent =
        alpha >= 1 ? kAlwaysCompleteAnimation : AlwaysStoppedAnimation<double>(alpha);
  }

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
    controlsInPlace = false;
    showDetails(1);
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

/// Parts of the player that stay behind when its title leaves: they fade out
/// early in the slide, by paint (none of them is glass), and take no touch once
/// they are faint.
class DockDetails extends StatelessWidget {
  const DockDetails({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FadeTransition(
      opacity: PlayerDock.instance.details, child: _DetailHits(child: child));
}

class _DetailHits extends SingleChildRenderObjectWidget {
  const _DetailHits({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderDetailHits();
}

class _RenderDetailHits extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      PlayerDock.instance.details.value >= 0.5 && super.hitTest(result, position: position);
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
  Widget build(BuildContext context) => _DockGate(
      off: !widget.enabled || !widget.hides,
      buttons: widget.slot == DockSlot.miniControls,
      child: widget.child);
}

class _DockGate extends SingleChildRenderObjectWidget {
  const _DockGate({super.child, this.off = false, this.buttons = false});

  /// Never hide (this one is not taking part).
  final bool off;

  /// Holds buttons, which must not act while they cannot be seen.
  final bool buttons;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderDockGate(PlayerDock.instance, off, buttons);

  @override
  void updateRenderObject(BuildContext context, RenderDockGate renderObject) => renderObject.off = off;
}

/// Skips its child's paint while the copies fly. Layout is untouched, and so
/// are hits, but for buttons not yet in their place.
@visibleForTesting
class RenderDockGate extends RenderProxyBox {
  RenderDockGate(this._dock, this._off, this._buttons);

  final PlayerDock _dock;
  final bool _buttons;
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

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_buttons && hidden && !_dock.controlsInPlace) return false;
    return super.hitTest(result, position: position);
  }
}
