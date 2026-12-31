import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Where everything of the open player goes, for one page size. All rects are
/// counted from the start edge, so right to left mirrors them.
///
/// The cover, the names and the like button have two places each: in the song
/// view, and in the small header over the words and the queue. They travel
/// between the two by transform, so both are known here.
@immutable
class M3PlayerLayout {
  const M3PlayerLayout._({
    required this.size,
    required this.wide,
    required this.top,
    required this.cover,
    required this.names,
    required this.like,
    required this.strip,
    required this.seek,
    required this.transport,
    required this.toggles,
    required this.volume,
    required this.views,
    required this.header,
    required this.back,
    required this.miniCover,
    required this.miniNames,
    required this.miniLike,
    required this.miniNamesWidth,
    required this.deck,
    required this.titleHeight,
    required this.artistHeight,
    required this.titleLine,
    required this.artistLine,
    required this.timeLine,
    required this.titleLines,
    required this.compact,
  });

  /// How much the names shrink in the header.
  static const double namesScale = 0.8;

  static const double seekBar = 48;

  /// The times sit this far down the seek bar, which is empty below its line.
  static const double timesTop = 38;

  static const double deckTransport = 56;

  /// The row that switches between the views, and the small controls over it.
  static double viewsHeight(TextScaler scaler) =>
      math.max(_target, scaler.scale(14) * 20 / 14 + 16) + 4;
  static double deckHeight(TextScaler scaler) =>
      _seekHeight(scaler) + deckTransport + 4;
  static double _seekHeight(TextScaler scaler) =>
      math.max(seekBar, timesTop + scaler.scale(12) * 16 / 12);

  static const double _topBar = 48;
  static const double _coverMin = 160;
  static const double _coverFloor = 120;

  /// The smallest the cover gets before the type is made smaller: paused it is
  /// drawn at 0.92 of this, which is still 140.
  static const double _coverSmall = 152.2;
  static const double _target = 48;

  final Size size;
  final bool wide;
  final Rect top;
  final Rect cover;
  final Rect names;
  final Rect like;

  /// Rows that give way on a short screen are null.
  final Rect? strip;
  final Rect seek;
  final Rect transport;
  final Rect? toggles;
  final Rect? volume;
  final Rect views;

  final Rect header;
  final Rect back;
  final Rect miniCover;

  /// Where the names' box starts in the header, before it is scaled.
  final Offset miniNames;
  final Rect miniLike;
  final double miniNamesWidth;

  /// The small seek bar and transport.
  final Rect deck;

  /// The way from the seek bar and transport of the song to the small ones.
  Offset get seekShift =>
      Offset(deck.center.dx, deck.top + seek.height / 2) - seek.center;
  Offset get transportShift =>
      Offset(deck.center.dx, deck.top + seek.height + deckTransport / 2) -
      transport.center;

  /// Height of the title's and the artist's rows in the song view.
  final double titleHeight;
  final double artistHeight;

  /// Height of one line of each at the reader's text size.
  final double titleLine;
  final double artistLine;
  final double timeLine;

  /// How many lines the title's room holds: two, one where rows run short.
  final int titleLines;

  /// The title and the sung line are set smaller, to fit.
  final bool compact;

  /// This layout with the lyric row given up to what is over it: the names come
  /// down to the seek bar, and an upright cover grows into the room.
  M3PlayerLayout withoutStrip() {
    final row = strip;
    if (row == null) return this;
    final down = Offset(0, row.height);
    final lower = names.shift(down);
    var picture = cover;
    if (!wide) {
      final side = math.max(
          cover.width, math.min(size.width - 48, cover.width + row.height));
      picture = Rect.fromLTWH(
        (size.width - side) / 2,
        _topBar + math.max(0, lower.top - _topBar - side) / 2,
        side,
        side,
      );
    }
    return M3PlayerLayout._(
      size: size,
      wide: wide,
      top: top,
      cover: picture,
      names: lower,
      like: like.shift(down),
      strip: row,
      seek: seek,
      transport: transport,
      toggles: toggles,
      volume: volume,
      views: views,
      header: header,
      back: back,
      miniCover: miniCover,
      miniNames: miniNames,
      miniLike: miniLike,
      miniNamesWidth: miniNamesWidth,
      deck: deck,
      titleHeight: titleHeight,
      artistHeight: artistHeight,
      titleLine: titleLine,
      artistLine: artistLine,
      timeLine: timeLine,
      titleLines: titleLines,
      compact: compact,
    );
  }

  factory M3PlayerLayout({
    required Size size,
    required TextScaler scaler,
    required bool hasVolume,
  }) {
    final width = size.width, height = size.height;
    // Sizes of the title, artist, sung line and time styles.
    var titleLine = scaler.scale(24) * 32 / 24;
    final artistLine = scaler.scale(16) * 24 / 16;
    var sungLine = scaler.scale(16) * 24 / 16;
    final timeLine = scaler.scale(12) * 16 / 12;
    final viewsH = viewsHeight(scaler);
    final seekH = _seekHeight(scaler);
    final wide = width > height && height < 560;

    // Two lines each for the title and the sung line, whatever the song, so
    // that nothing moves when a long one comes.
    var titleLines = 2;
    var compact = false;
    var titleH = math.max(_target, titleLines * titleLine);
    var artistH = math.max(_target, artistLine);
    var stripH = math.max(_target, 2 * sungLine);
    var transportH = 72.0;
    var togglesH = _target;
    var volumeH = hasVolume ? _target : 0.0;

    final available = math.max(0.0, height - _topBar - viewsH);
    var coverSide =
        wide ? math.max(0.0, math.min(available - 8, width * 0.42)) : _coverMin;

    double rows() =>
        titleH + artistH + stripH + seekH + transportH + togglesH + volumeH;
    double need() => rows() + (wide ? 0 : coverSide + 4);
    // Not by a rounding error.
    bool over() => need() > available + .01;
    void trim() {
      if (!wide) {
        coverSide = (available - rows() - 4).clamp(_coverSmall, _coverMin);
      }
    }

    // What costs least first: a little of the cover, smaller type, a smaller
    // play button, and only then a row.
    if (over()) trim();
    if (over()) {
      compact = true;
      titleLine = scaler.scale(22) * 28 / 22;
      sungLine = scaler.scale(14) * 20 / 14;
      titleH = math.max(_target, titleLines * titleLine);
      stripH = math.max(_target, 2 * sungLine);
      trim();
    }
    if (over()) {
      transportH = 56;
      trim();
    }
    if (over()) {
      stripH = 0;
      trim();
    }
    if (over()) {
      volumeH = 0;
      trim();
    }
    if (over()) {
      titleLines = 1;
      titleH = math.max(_target, titleLine);
      trim();
    }
    if (!wide && over()) {
      coverSide = math.max(_coverFloor, available - rows() - 4);
    }
    if (over()) {
      titleH = titleLines * titleLine;
      artistH = artistLine;
    }
    if (over()) togglesH = 0;
    if (!wide && over()) {
      coverSide = math.max(0, available - rows() - 4);
    }

    var spare = math.max(0.0, available - need());
    // Kept between the volume's tall handle and the switch under it.
    final low = wide ? 0.0 : math.min(spare, 12.0);
    spare -= low;
    // Half over the cover and half under it, or a title of two lines touches it.
    spare -= wide ? 0.0 : math.min(spare, 20.0);
    if (!wide) {
      final grow = math.max(0.0, math.min(spare, width - 48 - coverSide));
      coverSide += grow;
      spare -= grow;
    }
    final taller = math.min(spare, 96 - transportH);
    transportH += taller;
    spare -= taller;

    final viewsTop = height - viewsH;
    final Rect cover, names, like;
    final Rect seek, transport;
    final Rect? strip, toggles, volume;

    Rect? row(double x, double y, double w, double h) =>
        h == 0 ? null : Rect.fromLTWH(x, y, w, h);

    if (wide) {
      const start = 16.0;
      cover = Rect.fromLTWH(
          start, _topBar + (available - coverSide) / 2, coverSide, coverSide);
      final x = cover.right + 16;
      final w = math.max(0.0, width - x - 16);
      var y = _topBar + spare / 2;
      final block = Rect.fromLTWH(x, y, math.max(0, w - 52), titleH + artistH);
      names = block;
      like = _beside(block, x + w - _target, titleH, titleLine, artistLine);
      y = block.bottom;
      strip = row(x, y, w, stripH);
      y += stripH;
      seek = Rect.fromLTWH(x, y, w, seekH);
      y += seekH;
      transport = Rect.fromLTWH(x, y, w, transportH);
      y += transportH;
      toggles = row(x, y, w, togglesH);
      y += togglesH;
      volume = row(x, y, w, volumeH);
    } else {
      // What no row can use is shared out between them.
      final gap = spare / 5;
      var y = viewsTop - low - gap;
      y -= volumeH;
      volume = row(16, y, width - 32, volumeH);
      y -= togglesH;
      toggles = row(16, y, width - 32, togglesH);
      y -= transportH + (togglesH + volumeH > 0 ? gap : 0);
      transport = Rect.fromLTWH(16, y, width - 32, transportH);
      y -= seekH + gap;
      seek = Rect.fromLTWH(24, y, math.max(0, width - 48), seekH);
      y -= stripH;
      strip = row(24, y, math.max(0, width - 48), stripH);
      y -= titleH + artistH;
      names = Rect.fromLTWH(24, y, math.max(0, width - 92), titleH + artistH);
      like =
          _beside(names, width - 16 - _target, titleH, titleLine, artistLine);
      cover = Rect.fromLTWH(
        (width - coverSide) / 2,
        _topBar + math.max(0, y - _topBar - coverSide) / 2,
        coverSide,
        coverSide,
      );
    }

    final headerH = math.max(72.0, (titleLine + artistLine) * namesScale + 16);
    final middle = headerH / 2;
    final miniNamesWidth =
        math.max(0.0, math.min(names.width, (width - 124 - 56) / namesScale));
    // The names keep their two rows' boundary; what is seen is centred.
    final miniNames = Offset(
      124,
      middle -
          ((titleH - titleLine) + (titleLine + artistLine) / 2) * namesScale,
    );
    final deckH = deckHeight(scaler);

    return M3PlayerLayout._(
      size: size,
      wide: wide,
      top: Rect.fromLTWH(0, 0, width, _topBar),
      cover: cover,
      names: names,
      like: like,
      strip: strip,
      seek: seek,
      transport: transport,
      toggles: toggles,
      volume: volume,
      views: Rect.fromLTWH(12, viewsTop, math.max(0, width - 24), viewsH - 4),
      header: Rect.fromLTWH(0, 0, width, headerH),
      back: Rect.fromLTWH(4, middle - 24, _target, _target),
      miniCover: Rect.fromLTWH(56, middle - 28, 56, 56),
      miniNames: miniNames,
      miniLike: Rect.fromLTWH(width - 52, middle - 24, _target, _target),
      miniNamesWidth: miniNamesWidth,
      deck: Rect.fromLTWH(0, viewsTop - deckH, width, deckH),
      titleHeight: titleH,
      artistHeight: artistH,
      titleLine: titleLine,
      artistLine: artistLine,
      timeLine: timeLine,
      titleLines: titleLines,
      compact: compact,
    );
  }

  /// A button level with the two lines of text, not with their taller rows.
  static Rect _beside(Rect names, double x, double titleH, double titleLine,
          double artistLine) =>
      Rect.fromLTWH(
        x,
        names.top + titleH + (artistLine - titleLine) / 2 - _target / 2,
        _target,
        _target,
      );
}
