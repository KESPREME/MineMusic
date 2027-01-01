import 'package:flutter/material.dart';

import '../../services/moments/moment.dart';
import 'moment_art.dart';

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
