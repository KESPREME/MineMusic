// Draws a ShareCard to PNG bytes with a canvas of its own: no widget is built
// and nothing is on screen. Every ui.Image and Picture made here is disposed
// here.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/app_font.dart';
import 'share_card.dart';

/// How a picture is fetched; tests hand in their own.
typedef ShareImageLoader = Future<ui.Image?> Function(ImageProvider provider);

const String kShareMarkAsset = 'assets/images/mine_music_mark.png';

const double _side = 84;
const double _top = 104;
const double _foot = 190;

Future<Uint8List> renderShareCard(ShareCard card,
    {ShareImageLoader load = loadShareImage}) async {
  final images = <ShareArt, (ui.Image, double)>{};
  ui.Image? mark;
  ui.Picture? picture;
  ui.Image? out;
  try {
    // Every picture at once; each takes the first of its links that answers.
    Future<void> fetch(ShareArt art) async {
      for (final source in art.tries) {
        final image = await load(source.image);
        if (image != null) {
          images[art] = (image, source.zoom);
          return;
        }
      }
    }

    final wanted = <ShareArt>{
      if (card.cover != null) card.cover!,
      for (final block in card.blocks)
        ...switch (block) {
          ShareCover(:final art) => [if (art != null) art],
          ShareRanked(:final items) || ShareCircles(:final items) => [
              for (final i in items)
                if (i.art != null) i.art!,
            ],
          _ => const <ShareArt>[],
        },
    };
    final gotMark = load(const AssetImage(kShareMarkAsset));
    await Future.wait(wanted.map(fetch));
    mark = await gotMark;

    // A first use of a face starts loading it: measure only once it is here.
    final styles = {for (final t in ShareType.values) t: _style(t)};
    final small = _rowStyles();
    await GoogleFonts.pendingFonts();

    final tint =
        await _tintOf(images[card.cover]?.$1) ?? card.fallbackTint;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final size = card.size;
    _backdrop(canvas, size, tint);

    final painter = _Painter(canvas, images, styles, small, tint,
        size.width - 2 * _side);
    final laid = [for (final b in card.blocks) painter.lay(b)];
    final height = laid.fold<double>(0, (sum, l) => sum + l.height);
    final room = size.height - _top - _foot;
    // Too much for the card shrinks as a whole; nothing is cut off.
    final scale = height > room ? room / height : 1.0;
    canvas.save();
    canvas.translate(size.width / 2, _top + math.max(0, (room - height * scale) / 2));
    canvas.scale(scale);
    canvas.translate(-painter.width / 2, 0);
    var y = 0.0;
    for (final l in laid) {
      l.paint(y);
      y += l.height;
    }
    canvas.restore();
    _signature(canvas, size, mark, mark == null ? null : await _inkOf(mark),
        styles[ShareType.heading]!);

    picture = recorder.endRecording();
    out = await picture.toImage(size.width.round(), size.height.round());
    final bytes = await out.toByteData(format: ui.ImageByteFormat.png);
    return bytes!.buffer.asUint8List();
  } finally {
    picture?.dispose();
    out?.dispose();
    mark?.dispose();
    for (final (image, _) in images.values) {
      image.dispose();
    }
  }
}

const Color _ink = Colors.white;
Color _faded(double alpha) => Colors.white.withValues(alpha: alpha);

TextStyle _font(double size, FontWeight weight,
        {double alpha = 1, double spacing = 0, double height = 1.2}) =>
    AppFont.style(
      color: _faded(alpha),
      fontSize: size,
      fontWeight: weight,
      letterSpacing: spacing,
      height: height,
    );

TextStyle _style(ShareType type) => switch (type) {
      ShareType.eyebrow => _font(34, FontWeight.w700, alpha: .72, spacing: 6),
      ShareType.heading => _font(40, FontWeight.w800, spacing: -.6),
      ShareType.display =>
        _font(176, FontWeight.w800, spacing: -6, height: 1.05),
      ShareType.quote => _font(76, FontWeight.w800, spacing: -1.6, height: 1.24),
      ShareType.body => _font(36, FontWeight.w600, alpha: .84, height: 1.35),
      ShareType.caption => _font(28, FontWeight.w500, alpha: .62, height: 1.35),
    };

typedef _RowStyles = ({
  TextStyle title,
  TextStyle subtitle,
  TextStyle rank,
  TextStyle value,
  TextStyle label,
  TextStyle circle,
});

_RowStyles _rowStyles() => (
      title: _font(40, FontWeight.w700, spacing: -.6),
      subtitle: _font(29, FontWeight.w500, alpha: .62),
      rank: _font(38, FontWeight.w800, alpha: .6),
      value: _font(68, FontWeight.w800, spacing: -1.6, height: 1.1),
      label: _font(28, FontWeight.w600, alpha: .62),
      circle: _font(26, FontWeight.w700, height: 1.25),
    );

/// The cover's liveliest colour, deep enough to carry white words.
Future<Color?> _tintOf(ui.Image? image) async {
  if (image == null) return null;
  const n = 24;
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      const Rect.fromLTWH(0, 0, n * 1.0, n * 1.0),
      Paint()..filterQuality = FilterQuality.medium);
  final picture = recorder.endRecording();
  final small = await picture.toImage(n, n);
  picture.dispose();
  final data = await small.toByteData();
  small.dispose();
  if (data == null) return null;
  var r = 0.0, g = 0.0, b = 0.0, weight = 0.0;
  for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
    final pr = data.getUint8(i), pg = data.getUint8(i + 1), pb = data.getUint8(i + 2);
    final high = math.max(pr, math.max(pg, pb));
    final low = math.min(pr, math.min(pg, pb));
    // Colourful pixels count for far more than greys.
    final w = .05 + (high - low) / 255;
    r += pr * w;
    g += pg * w;
    b += pb * w;
    weight += w;
  }
  final hsl = HSLColor.fromColor(Color.fromARGB(
      255, (r / weight).round(), (g / weight).round(), (b / weight).round()));
  return hsl
      .withSaturation(hsl.saturation < .08 ? hsl.saturation : hsl.saturation.clamp(.35, .75))
      .withLightness(.26)
      .toColor();
}

void _backdrop(Canvas canvas, Size size, Color tint) {
  final whole = Offset.zero & size;
  canvas.drawRect(
    whole,
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, size.height),
        [tint, Color.lerp(tint, Colors.black, .55)!, const Color(0xFF0B0B0F)],
        [0, .5, 1],
      ),
  );
  void glow(Offset at, double radius, double alpha) => canvas.drawRect(
        whole,
        Paint()
          ..shader = ui.Gradient.radial(at, radius, [
            Color.lerp(tint, Colors.white, .35)!.withValues(alpha: alpha),
            tint.withValues(alpha: 0),
          ]),
      );
  glow(Offset(size.width * .9, size.height * .04), size.width * .95, .5);
  glow(Offset(0, size.height * .62), size.width * .8, .18);
}

/// The part of [image] with anything in it: the mark has uneven clear space
/// around it, which would put the foot off centre.
Future<Rect> _inkOf(ui.Image image) async {
  final whole =
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
  final data = await image.toByteData();
  if (data == null) return whole;
  var left = image.width, top = image.height, right = 0, bottom = 0;
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      if (data.getUint8((y * image.width + x) * 4 + 3) < 24) continue;
      if (x < left) left = x;
      if (x >= right) right = x + 1;
      if (y < top) top = y;
      if (y >= bottom) bottom = y + 1;
    }
  }
  if (right <= left || bottom <= top) return whole;
  return Rect.fromLTRB(
      left.toDouble(), top.toDouble(), right.toDouble(), bottom.toDouble());
}

void _signature(
    Canvas canvas, Size size, ui.Image? mark, Rect? ink, TextStyle style) {
  final name = TextPainter(
    text: TextSpan(text: 'Mine Music', style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  const h = 34.0;
  final w = ink == null ? 0.0 : h * ink.width / ink.height;
  final gap = ink == null ? 0.0 : 18.0;
  var x = (size.width - w - gap - name.width) / 2;
  final mid = size.height - _foot / 2;
  if (mark != null && ink != null) {
    canvas.drawImageRect(
      mark,
      ink,
      Rect.fromLTWH(x, mid - h / 2, w, h),
      Paint()
        ..filterQuality = FilterQuality.high
        // The mark is one shape; white like the words.
        ..colorFilter = const ColorFilter.mode(_ink, BlendMode.srcIn),
    );
    x += w + gap;
  }
  name.paint(canvas, Offset(x, mid - name.height / 2));
  name.dispose();
}

class _Laid {
  const _Laid(this.height, this.paint);

  final double height;
  final void Function(double y) paint;
}

class _Painter {
  _Painter(this.canvas, this.images, this.styles, this.small, this.tint,
      this.width);

  final Canvas canvas;
  /// Each picture with how far it is zoomed in.
  final Map<ShareArt, (ui.Image, double)> images;
  final Map<ShareType, TextStyle> styles;
  final _RowStyles small;
  final Color tint;
  final double width;

  TextPainter _text(String text, TextStyle style, double max,
          {int lines = 1, TextAlign align = TextAlign.start}) =>
      TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textAlign: align,
        maxLines: lines,
        ellipsis: '…',
      )..layout(minWidth: max, maxWidth: max);

  void _draw(TextPainter p, Offset at) {
    p.paint(canvas, at);
    p.dispose();
  }

  /// One centred line, stepped down from [style]'s size until it is whole.
  TextPainter _whole(String text, TextStyle style, double max,
      {required double floor, required double step}) {
    var s = style;
    var p = _text(text, s, max, align: TextAlign.center);
    while (p.didExceedMaxLines && s.fontSize! > floor) {
      p.dispose();
      s = s.copyWith(fontSize: s.fontSize! - step);
      p = _text(text, s, max, align: TextAlign.center);
    }
    return p;
  }

  _Laid lay(ShareBlock block) {
    switch (block) {
      case ShareGap(:final height):
        return _Laid(height, (_) {});
      case ShareText(:final text, :final type, :final maxLines):
        var style = styles[type]!;
        var p = _text(text, style, width,
            lines: maxLines, align: TextAlign.center);
        // One huge word steps down until it is whole.
        while (p.didExceedMaxLines &&
            type == ShareType.display &&
            style.fontSize! > 70) {
          p.dispose();
          style = style.copyWith(fontSize: style.fontSize! - 12);
          p = _text(text, style, width,
              lines: maxLines, align: TextAlign.center);
        }
        return _Laid(p.height, (y) => _draw(p, Offset(0, y)));
      case ShareCover(:final art, :final side):
        return _Laid(
            side,
            (y) => _cover(art, Rect.fromLTWH((width - side) / 2, y, side, side),
                side * .05));
      case ShareStats(:final stats):
        // Equal columns, each on a tile so that short and long numbers read
        // as the same width.
        const between = 16.0, pad = 18.0;
        final count = math.max(1, stats.length);
        final tile = (width - between * (count - 1)) / count;
        final inside = tile - 16;
        final cells = [
          for (final (value, label) in stats)
            (
              _whole(value, small.value, inside, floor: 40, step: 4),
              _text(label, small.label, inside, align: TextAlign.center),
            ),
        ];
        // A long number steps down in size; its column keeps the height.
        final tall = cells.fold<double>(0, (h, c) => math.max(h, c.$1.height));
        final height = cells.isEmpty
            ? 0.0
            : tall + cells.first.$2.height + 2 * pad;
        return _Laid(height, (y) {
          for (var i = 0; i < cells.length; i++) {
            final (value, label) = cells[i];
            final x = i * (tile + between);
            canvas.drawRRect(
              RRect.fromRectAndRadius(Rect.fromLTWH(x, y, tile, height),
                  const Radius.circular(28)),
              Paint()..color = _faded(.09),
            );
            _draw(value, Offset(x + 8, y + pad + (tall - value.height) / 2));
            _draw(label, Offset(x + 8, y + pad + tall));
          }
        });
      case ShareRanked(:final items):
        const art = 108.0, row = 128.0, rank = 62.0, gap = 28.0;
        return _Laid(row * items.length, (y) {
          for (var i = 0; i < items.length; i++) {
            final item = items[i];
            final top = y + i * row;
            final mid = top + row / 2;
            final number = _text('${i + 1}', small.rank, rank);
            _draw(number, Offset(0, mid - number.height / 2));
            _cover(item.art,
                Rect.fromLTWH(rank, mid - art / 2, art, art), 16);
            const left = rank + art + gap;
            final title = _text(item.title, small.title, width - left);
            final under = item.subtitle.isEmpty
                ? null
                : _text(item.subtitle, small.subtitle, width - left);
            var at = mid - (title.height + (under?.height ?? 0)) / 2;
            final next = at + title.height;
            _draw(title, Offset(left, at));
            if (under != null) _draw(under, Offset(left, next));
          }
        });
      case ShareCircles(:final items):
        final shown = items.take(5).toList();
        // As for five, so that two or three do not grow huge; centred.
        final slot = width / 5;
        // Smaller than the slot, so that neighbouring names keep apart.
        final dia = (slot - 24) * .9;
        final names = [
          for (final i in shown)
            _text(i.title, small.circle, slot - 20,
                lines: 2, align: TextAlign.center),
        ];
        final tallest =
            names.fold<double>(0, (h, p) => math.max(h, p.height));
        return _Laid(dia + 18 + tallest, (y) {
          final start = (width - slot * shown.length) / 2;
          for (var i = 0; i < shown.length; i++) {
            final x = start + i * slot;
            _cover(shown[i].art,
                Rect.fromLTWH(x + (slot - dia) / 2, y, dia, dia), dia / 2,
                person: true);
            _draw(names[i], Offset(x + 10, y + dia + 18));
          }
        });
    }
  }

  /// A picture cropped to fill [box], or the placeholder.
  void _cover(ShareArt? art, Rect box, double radius, {bool person = false}) {
    final shape = RRect.fromRectAndRadius(box, Radius.circular(radius));
    canvas.save();
    canvas.clipRRect(shape);
    final found = images[art];
    if (found != null) {
      final (image, zoom) = found;
      final w = image.width.toDouble(), h = image.height.toDouble();
      final from = math.min(w, h) / zoom;
      canvas.drawImageRect(
        image,
        Rect.fromCenter(center: Offset(w / 2, h / 2), width: from, height: from),
        box,
        Paint()..filterQuality = FilterQuality.high,
      );
    } else {
      canvas.drawRect(
        box,
        Paint()
          ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight, [
            Color.lerp(tint, Colors.white, .28)!,
            Color.lerp(tint, Colors.black, .2)!,
          ]),
      );
      final icon = person ? Icons.person_rounded : Icons.music_note_rounded;
      final glyph = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
              fontFamily: icon.fontFamily,
              fontSize: box.width * .46,
              color: _faded(.7)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      _draw(glyph, box.center - Offset(glyph.width / 2, glyph.height / 2));
    }
    canvas.restore();
  }
}
