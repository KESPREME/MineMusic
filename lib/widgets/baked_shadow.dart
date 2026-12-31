// lib/widgets/baked_shadow.dart
//
// BLURRED TEXT SHADOWS, DRAWN ONCE.
//
// A shadow with a blur radius on a glyph is a blur pass on every frame the text
// is drawn, moved or not: Impeller has no raster cache to keep it in. Measured
// on a OnePlus 13R, the two on the Library tab cost about 2 ms of every
// scrolling frame. The picture of a shadow never changes, so it is rendered
// into an image once and drawn behind the real text, which stays a real [Text]
// (selection, semantics and finders see no difference).

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A [Text] whose blurred shadows come from a cached image.
class BakedShadowText extends StatelessWidget {
  const BakedShadowText(
    this.data, {
    super.key,
    required this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  final String data;

  /// The style with its `shadows`, as it would be given to [Text].
  final TextStyle style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final defaults = DefaultTextStyle.of(context);
    var effective = style.inherit ? defaults.style.merge(style) : style;
    if (MediaQuery.boldTextOf(context)) {
      effective = effective.merge(const TextStyle(fontWeight: FontWeight.bold));
    }
    final ellipsis = (overflow ?? defaults.overflow) == TextOverflow.ellipsis;
    return _BakedShadow(
      shadows: style.shadows ?? const [],
      span: TextSpan(text: data, style: effective),
      textAlign: textAlign ?? defaults.textAlign ?? TextAlign.start,
      maxLines: maxLines ?? defaults.maxLines,
      ellipsis: ellipsis ? '\u2026' : null,
      child: Text(
        data,
        style: style.copyWith(shadows: const []),
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      ),
    );
  }
}

/// An [Icon] whose blurred shadows come from a cached image.
class BakedShadowIcon extends StatelessWidget {
  const BakedShadowIcon(
    this.icon, {
    super.key,
    required this.size,
    required this.shadows,
    this.color,
  });

  final IconData icon;
  final double size;
  final List<Shadow> shadows;
  final Color? color;

  @override
  Widget build(BuildContext context) => _BakedShadow(
        shadows: shadows,
        span: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
            inherit: false,
            fontFamily: icon.fontFamily,
            package: icon.fontPackage,
            fontSize: size,
            height: 1,
          ),
        ),
        textAlign: TextAlign.center,
        child: Icon(icon, size: size, color: color),
      );
}

class _BakedShadow extends StatefulWidget {
  const _BakedShadow({
    required this.shadows,
    required this.span,
    required this.textAlign,
    required this.child,
    this.maxLines,
    this.ellipsis,
  });

  final List<Shadow> shadows;
  final TextSpan span;
  final TextAlign textAlign;
  final int? maxLines;
  final String? ellipsis;
  final Widget child;

  @override
  State<_BakedShadow> createState() => _BakedShadowState();
}

class _BakedShadowState extends State<_BakedShadow> {
  final ShadowImage _cache = ShadowImage();

  @override
  void dispose() {
    _cache.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.shadows.isEmpty) return widget.child;
    return CustomPaint(
      painter: ShadowPainter(
        cache: _cache,
        // The glyphs themselves are clear: only their shadows go in the image.
        span: TextSpan(
          text: widget.span.text,
          style: widget.span.style!.copyWith(color: const Color(0x00000000), shadows: widget.shadows),
        ),
        textAlign: widget.textAlign,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: widget.maxLines,
        ellipsis: widget.ellipsis,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      ),
      child: widget.child,
    );
  }
}

/// The one image a [ShadowPainter] keeps, and what it was made from.
@visibleForTesting
class ShadowImage {
  ui.Image? image;
  Object? key;

  /// How many times an image has been made.
  int bakes = 0;

  void dispose() {
    image?.dispose();
    image = null;
    key = null;
  }
}

@visibleForTesting
class ShadowPainter extends CustomPainter {
  ShadowPainter({
    required this.cache,
    required this.span,
    required this.textAlign,
    required this.textDirection,
    required this.textScaler,
    required this.devicePixelRatio,
    this.maxLines,
    this.ellipsis,
  });

  final ShadowImage cache;
  final TextSpan span;
  final TextAlign textAlign;
  final TextDirection textDirection;
  final TextScaler textScaler;
  final double devicePixelRatio;
  final int? maxLines;
  final String? ellipsis;

  /// How far the widest shadow reaches past the text's box.
  double get _reach {
    var reach = 0.0;
    for (final s in span.style!.shadows!) {
      reach = math.max(reach, s.blurRadius * 2 + math.max(s.offset.dx.abs(), s.offset.dy.abs()));
    }
    return reach.ceilToDouble() + 2;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final reach = _reach;
    final key = (span, size, textAlign, textDirection, textScaler, devicePixelRatio, maxLines, ellipsis);
    if (cache.key != key) {
      cache.dispose();
      cache.image = _bake(size, reach);
      cache.key = key;
      cache.bakes++;
    }
    final image = cache.image!;
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      Offset(-reach, -reach) & Size(image.width / devicePixelRatio, image.height / devicePixelRatio),
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  /// The shadow's own lines for a text of [size], and how far left of it they
  /// start. A text is as wide as its longest line, and in some scripts that line
  /// does not quite fit in its own width a second time: it is given a little more
  /// room until it breaks where the text does.
  @visibleForTesting
  (TextPainter, double) lines(Size size) {
    final text = TextPainter(
      text: span,
      textAlign: textAlign,
      textDirection: textDirection,
      textScaler: textScaler,
      maxLines: maxLines,
      ellipsis: ellipsis,
    );
    for (final room in [0.0, 1.0, 4.0, size.width * 0.05, 0.0]) {
      final width = size.width + room;
      text.layout(minWidth: width, maxWidth: width);
      if (text.height > size.height + 0.5) continue;
      final rtl = textDirection == TextDirection.rtl;
      final share = switch (textAlign) {
        TextAlign.center => 0.5,
        TextAlign.right => 1.0,
        TextAlign.left => 0.0,
        TextAlign.end => rtl ? 0.0 : 1.0,
        TextAlign.start || TextAlign.justify => rtl ? 1.0 : 0.0,
      };
      return (text, room * share);
    }
    return (text, 0.0);
  }

  ui.Image _bake(Size size, double reach) {
    final (text, left) = lines(size);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(devicePixelRatio)
      ..translate(reach, reach);
    text.paint(canvas, Offset(-left, (size.height - text.height) / 2));
    final picture = recorder.endRecording();
    final image = picture.toImageSync(
      ((size.width + reach * 2) * devicePixelRatio).ceil(),
      ((size.height + reach * 2) * devicePixelRatio).ceil(),
    );
    picture.dispose();
    text.dispose();
    return image;
  }

  @override
  bool shouldRepaint(ShadowPainter old) =>
      old.span != span ||
      old.textAlign != textAlign ||
      old.textScaler != textScaler ||
      old.devicePixelRatio != devicePixelRatio ||
      old.maxLines != maxLines;
}
