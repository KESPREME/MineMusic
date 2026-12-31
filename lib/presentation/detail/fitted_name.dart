import 'package:flutter/material.dart';

/// The largest of [styles] (largest first) in which [name] takes at most
/// [lines] lines of [width] without a word being broken; null if none does.
TextStyle? fittedNameStyle(
  BuildContext context,
  String name,
  double width,
  List<TextStyle> styles, {
  int lines = 2,
}) {
  final scaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.of(context);
  final words = name.split(RegExp(r'\s+'));
  for (final style in styles) {
    TextPainter measure(String text, int? lines) => TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: direction,
          textScaler: scaler,
          maxLines: lines,
        )..layout(maxWidth: lines == null ? double.infinity : width);

    final whole = measure(name, lines);
    final fits = !whole.didExceedMaxLines &&
        words.every((word) {
          final painted = measure(word, null);
          final wide = painted.width;
          painted.dispose();
          return wide <= width;
        });
    whole.dispose();
    if (fits) return style;
  }
  return null;
}
