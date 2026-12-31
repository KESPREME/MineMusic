import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../components/m3_mini_player.dart';
import '../pages/m3_foot_fade.dart';
import '../shapes/m3_shapes.dart';
import '../tokens/m3_corners.dart';
import 'm3_flight.dart';

/// Where everything is at one moment between the mini player and the open
/// player. A function of the progress alone, so the trip can be stopped,
/// reversed and dragged at any point.
@immutable
class M3FlightFrame {
  const M3FlightFrame({
    required this.container,
    required this.corner,
    required this.veil,
    required this.strip,
    required this.aside,
    required this.cover,
    required this.toCover,
  });

  factory M3FlightFrame.at(
    double t, {
    required Rect from,
    required Size page,
    Rect? miniCover,
    Rect? openCover,
    double fromCorner = M3Corners.largeIncreased,
    bool badge = false,
  }) {
    double span(double begin, double end) =>
        ((t - begin) / (end - begin)).clamp(0.0, 1.0);

    // Flat at the open end: there the cover moves with the page, under the
    // finger, and only later turns off to its place in the strip. Quick at the
    // other, so that it leads and the container never grows round nothing.
    final toCover = 1 - (1 - t) * (1 - t) * (1 - t);

    // From the badge it is wide first and then tall, and the page shows once
    // it is wide enough for its words.
    final wide = badge ? 1 - (1 - toCover) * (1 - t) : t;
    final upright = Rect.lerp(from, Offset.zero & page, t)!;
    var container = Rect.fromLTRB(
      lerpDouble(from.left, 0, wide)!,
      upright.top,
      lerpDouble(from.right, page.width, wide)!,
      upright.bottom,
    );
    var cover = miniCover == null || openCover == null
        ? null
        : Rect.lerp(miniCover, openCover.translate(0, container.top), toCover);
    if (cover != null) {
      final rim = 4 * (1 - t);
      // Held in while the container is still too low for it.
      final over = cover.bottom - (container.bottom - (badge ? rim : 2 * rim));
      if (over > 0) cover = cover.translate(0, -over);
      // From the badge the container starts no wider than the cover, which
      // leads: it keeps round it. The strip is wide enough all the way.
      container = Rect.fromLTRB(
        math.min(container.left, cover.left - rim),
        math.min(container.top, cover.top - rim),
        math.max(container.right, cover.right + rim),
        container.bottom,
      );
    }
    // The names make way for the edge of the cover that grows towards them.
    var aside = 0.0;
    if (cover != null && miniCover != null) {
      aside = miniCover.center.dx <= from.center.dx
          ? math.max(0, cover.right - miniCover.right)
          : math.min(0, cover.left - miniCover.left);
    }
    return M3FlightFrame(
      container: container,
      corner: lerpDouble(fromCorner, M3Corners.extraLarge, t)! *
          (1 - span(0.92, 1)),
      // The strip's words are gone before the page's come, and those wait for
      // the cover to be below their line.
      veil: badge ? 1 - span(0.5, 0.72) : 1 - span(0.24, 0.46),
      strip: 1 - span(0, 0.13),
      aside: aside,
      cover: cover,
      toCover: toCover,
    );
  }

  /// The strip growing into the page.
  final Rect container;
  final double corner;

  /// How much of the page is still hidden behind the colour of the container.
  final double veil;

  /// How much of the strip's own content still shows.
  final double strip;

  /// How far that content is pushed sideways by the growing cover.
  final double aside;

  final Rect? cover;

  /// 0 the cover is the strip's, 1 it is the page's.
  final double toCover;
}

/// The open player on its way: the mini player's container grows into the page,
/// and the cover travels from one to the other.
///
/// Drawn by moving and clipping only. [page] is built once and handed through.
class M3PlayerFlight extends StatefulWidget {
  const M3PlayerFlight({super.key, required this.t, required this.page});

  /// 0 closed, 1 open.
  final double t;
  final Widget page;

  @override
  State<M3PlayerFlight> createState() => _M3PlayerFlightState();
}

class _M3PlayerFlightState extends State<M3PlayerFlight> {
  /// How far down the page was in the last frame: its cover is measured there.
  double _drop = 0;

  /// Frames spent waiting for the page's first layout.
  int _waited = 0;

  @override
  void dispose() {
    // The mini player's own cover is needed from the next paint on.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      M3Flight.instance
        ..flying = false
        ..sink.value = 0;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final flight = M3Flight.instance;
    final t = widget.t;
    final page = MediaQuery.sizeOf(context);
    final strip = flight.rect(M3FlightEnd.mini, M3FlightPart.strip);
    final miniCover = flight.rect(M3FlightEnd.mini, M3FlightPart.cover);
    var openCover = flight.rect(M3FlightEnd.player, M3FlightPart.cover);

    // The page has just been put in: nothing of it can be measured yet.
    final waiting = t < 1 && strip != null && openCover == null && _waited < 2;
    if (waiting) _waited++;
    openCover = openCover?.translate(0, -_drop);
    _openSide = openCover?.width ?? 0;

    // With no mini player to grow from, it comes up from below the screen.
    final from = strip != null
        ? M3MiniPlayer.margin.deflateRect(strip)
        : Rect.fromLTWH(M3MiniPlayer.margin.left, page.height,
            page.width - M3MiniPlayer.margin.horizontal, 72);
    // Folded into its badge, it grows from a circle.
    final badge =
        flight.anchor(M3FlightEnd.mini, M3FlightPart.strip)?.shape != null;
    final frame = M3FlightFrame.at(
      t,
      fromCorner: badge ? from.shortestSide / 2 : M3Corners.largeIncreased,
      from: from,
      badge: badge,
      page: page,
      miniCover: strip == null ? null : miniCover,
      openCover: openCover,
    );
    _drop = frame.container.top;
    flight.flying = t < 1 && !waiting && strip != null;
    // Across the gap between them first, then it pushes.
    flight.sink.value = waiting || strip == null
        ? 0
        : math.max(
            0,
            frame.container.bottom -
                from.bottom -
                M3MiniPlayer.margin.bottom);

    final colors = Theme.of(context).colorScheme;
    final ground = Color.lerp(colors.primaryContainer, colors.surface,
        ((t - 0.04) / 0.22).clamp(0.0, 1.0))!;
    final stripCopy = flight.anchor(M3FlightEnd.mini, M3FlightPart.strip)?.copy;
    final coverAt = frame.cover;

    return Opacity(
      opacity: waiting ? 0 : 1,
      child: Stack(
        children: [
          Positioned.fill(
            child: ClipRRect(
              clipper: _Container(RRect.fromRectAndRadius(
                  frame.container, Radius.circular(frame.corner))),
              clipBehavior: t < 1 ? Clip.antiAlias : Clip.none,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    // Not drawn at all behind a closed veil.
                    opacity: frame.veil < 1 ? 1 : 0,
                    child: Transform.translate(
                      offset: Offset(0, frame.container.top),
                      child: RepaintBoundary(child: widget.page),
                    ),
                  ),
                  if (frame.veil > 0)
                    IgnorePointer(
                      child: ColoredBox(
                          color: ground.withValues(alpha: frame.veil)),
                    ),
                  if (frame.strip > 0 && strip != null && stripCopy != null)
                    Positioned.fromRect(
                      rect: Rect.fromCenter(
                        center: frame.container.topCenter +
                            Offset(0, strip.height / 2),
                        width: strip.width,
                        height: strip.height,
                      ),
                      child: IgnorePointer(
                        child: ExcludeSemantics(
                          child: Opacity(
                            opacity: frame.strip,
                            child: M3FlightAside(
                              by: frame.aside,
                              child: Builder(builder: stripCopy),
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Its rows melt into its lower edge, and are gone where the
                  // system's buttons are.
                  if (t < 1)
                    M3FootShade(
                      color: ground,
                      foot: math.max(0, page.height - frame.container.bottom),
                      strength: ((1 - t) / .04).clamp(0.0, 1.0),
                    ),
                ],
              ),
            ),
          ),
          if (t < 1 && coverAt != null)
            Positioned.fromRect(
              rect: coverAt,
              child: IgnorePointer(
                child: ExcludeSemantics(child: _cover(context, frame)),
              ),
            ),
        ],
      ),
    );
  }

  /// The open cover's side at rest.
  double _openSide = 0;
  int? _openCut;
  M3ShapeBorder? _openAs;

  /// The open cover's outline in a form the mini player's can turn into: a plain
  /// rounded rectangle and a cookie do not blend, they swap halfway.
  ShapeBorder? _openShape(ShapeBorder? mini, ShapeBorder? open) {
    if (mini is RoundedRectangleBorder ||
        open is! RoundedRectangleBorder ||
        _openSide <= 0) {
      return open;
    }
    final corner = open.borderRadius.resolve(TextDirection.ltr).topLeft.x;
    // In steps too small to see, so that the pair is matched up once.
    final cut = (corner / _openSide * 256).round();
    if (cut != _openCut) {
      _openCut = cut;
      _openAs = M3ShapeBorder(M3Polygon.roundedSquare(cut / 256));
    }
    return _openAs;
  }

  Widget _cover(BuildContext context, M3FlightFrame frame) {
    final flight = M3Flight.instance;
    final mini = flight.anchor(M3FlightEnd.mini, M3FlightPart.cover);
    final open = flight.anchor(M3FlightEnd.player, M3FlightPart.cover);
    // The large picture: it is on the page already, and scales down cleanly.
    final copy = open?.copy ?? mini?.copy;
    if (copy == null) return const SizedBox.shrink();
    final shape = ShapeBorder.lerp(
        mini?.shape, _openShape(mini?.shape, open?.shape), frame.toCover);
    final picture = Builder(builder: copy);
    if (shape == null) return picture;
    return ClipPath(
      clipper: ShapeBorderClipper(
          shape: shape, textDirection: Directionality.of(context)),
      child: picture,
    );
  }
}

class _Container extends CustomClipper<RRect> {
  const _Container(this.at);

  final RRect at;

  @override
  RRect getClip(Size size) => at;

  @override
  bool shouldReclip(_Container old) => at != old.at;
}
