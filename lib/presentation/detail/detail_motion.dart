import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';

/// One line of a header's title block, in its place from the first frame.
///
/// The block is aligned to the bottom of the header, so a line that only appears
/// with the data pushes everything above it up. An absent line holds the same
/// height, and fades in when it arrives.
class DetailLateLine extends StatelessWidget {
  const DetailLateLine({
    super.key,
    required this.text,
    required this.style,
    this.textKey,
  });

  /// Null or empty: not known (yet).
  final String? text;
  final TextStyle style;

  /// Put on the line only while it has something to say.
  final Key? textKey;

  @override
  Widget build(BuildContext context) {
    final t = text ?? '';
    return AnimatedSwitcher(
      duration: Motion.resolve(context, Motion.normal),
      switchInCurve: Motion.enter,
      switchOutCurve: Motion.exit,
      child: KeyedSubtree(
        key: ValueKey(t),
        child: Text(
          t.isEmpty ? '\u00a0' : t,
          key: t.isEmpty ? null : textKey,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
    );
  }
}

/// A quiet spinner round a control that is waiting for the songs. Takes no room
/// and no touches.
class DetailBusyRing extends StatelessWidget {
  const DetailBusyRing({super.key, required this.busy, required this.color, required this.child});

  final bool busy;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (busy)
          Positioned(
            left: -4,
            top: -4,
            right: -4,
            bottom: -4,
            child: IgnorePointer(
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            ),
          ),
      ],
    );
  }
}
