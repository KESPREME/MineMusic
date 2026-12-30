import 'package:flutter/material.dart';

/// The pill that says a slider's value above the finger, painted by the slider
/// itself so that it moves with the handle without a rebuild.
class M3ValueBubble {
  final TextPainter _text = TextPainter(textDirection: TextDirection.ltr);
  final Paint _fill = Paint();
  Object? _key;

  static const double _padX = 12;
  static const double _padY = 6;
  static const double _minWidth = 48;

  /// Draws [label] with the middle of its bottom edge at [anchor], grown by
  /// [scale] from there. It is kept between 0 and [width] where it fits.
  void paint(
    Canvas canvas, {
    required Offset anchor,
    required double scale,
    required String label,
    required double width,
    required ColorScheme colors,
    required TextStyle style,
    required TextScaler textScaler,
  }) {
    if (scale <= 0.01) return;
    // Laid out again only when the words or their look change.
    final key = (label, style, textScaler, colors.onInverseSurface);
    if (key != _key) {
      _key = key;
      _text
        ..text = TextSpan(
            text: label,
            style: style.copyWith(color: colors.onInverseSurface))
        ..textScaler = textScaler
        ..layout();
    }
    final w = (_text.width + _padX * 2).clamp(_minWidth, double.infinity);
    final h = _text.height + _padY * 2;
    var x = anchor.dx;
    if (w <= width) x = x.clamp(w / 2, width - w / 2);
    canvas
      ..save()
      ..translate(x, anchor.dy)
      ..scale(scale)
      ..drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(-w / 2, -h, w, h), Radius.circular(h / 2)),
          _fill..color = colors.inverseSurface);
    _text.paint(canvas, Offset(-_text.width / 2, -h + _padY));
    canvas.restore();
  }

  void dispose() => _text.dispose();
}
