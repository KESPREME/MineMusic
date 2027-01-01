import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// [style] made smaller where the longest word of [text] is wider than [width],
/// so that no word is broken in two. Never under seven tenths.
TextStyle wholeWords(
    BuildContext context, String text, TextStyle style, double width) {
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  );
  var widest = 0.0;
  for (final word in text.split(RegExp(r'\s+'))) {
    painter
      ..text = TextSpan(text: word, style: style)
      ..layout();
    widest = math.max(widest, painter.width);
  }
  painter.dispose();
  if (widest <= width || width <= 0) return style;
  return style.copyWith(
      fontSize:
          (style.fontSize ?? 14) * math.max(.7, (width - 1) / widest));
}
