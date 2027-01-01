import 'package:flutter/material.dart';

import '../../services/moments/moment.dart';
import 'moment_art.dart';

/// The card's line: on one line where shrinking it a little is enough for
/// that, else wrapped at its own size.
class MomentTitle extends StatelessWidget {
  const MomentTitle(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  /// No smaller than this, as a part of the style's size.
  static const double _least = .88;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final line = TextPainter(
            text: TextSpan(
                text: text,
                style: DefaultTextStyle.of(context).style.merge(style)),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout();
          final over = line.width > box.maxWidth;
          final fits = line.width * _least <= box.maxWidth;
          line.dispose();
          if (over && fits) {
            return FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(text, maxLines: 1, softWrap: false, style: style),
            );
          }
          return Text(text,
              maxLines: 3, overflow: TextOverflow.ellipsis, style: style);
        },
      );
}

/// Where the drawing, the line and the button sit, in both looks.
///
/// Side by side, the drawing first. Where large text on a narrow phone would
/// break words, the drawing shrinks and the button takes the whole width.
class MomentCardBody extends StatelessWidget {
  const MomentCardBody({
    super.key,
    required this.kind,
    required this.artRadius,
    required this.title,
    required this.button,
  });

  final MomentKind kind;
  final double artRadius;
  final Widget title;
  final Widget button;

  /// The words' width, at text scale 1, below which the parts stack.
  static const double _words = 180;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          // Clear of the close button, top right.
          final line = Padding(
            padding: const EdgeInsetsDirectional.only(end: 30),
            child: title,
          );
          final roomy = box.maxWidth - 84 >=
              MediaQuery.textScalerOf(context).scale(_words);
          if (roomy) {
            return Row(
              children: [
                MomentArt(kind: kind, radius: artRadius),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [line, const SizedBox(height: 4), button],
                  ),
                ),
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  MomentArt(kind: kind, size: 48, radius: artRadius),
                  const SizedBox(width: 12),
                  Expanded(child: line),
                ],
              ),
              const SizedBox(height: 8),
              button,
            ],
          );
        },
      );
}
