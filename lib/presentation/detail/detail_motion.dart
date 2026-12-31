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

/// The hand-over from skeleton to content: the first screenful fades in and
/// rises a little, one item after the other, over one [Motion.entrance].
///
/// [animation] rests at 1, so whatever is built later (rows scrolled to, the
/// page come back to) is simply there.
class DetailReveal extends StatelessWidget {
  const DetailReveal({super.key, required this.animation, required this.index, required this.child});

  /// Items past the first screenful do not move.
  static const int count = 10;
  static const double _rise = 12;
  static const double _share = 0.55;

  final Animation<double> animation;

  /// Place of the item among those arriving, from the top.
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (index >= count) return child;
    final start = index * (1 - _share) / (count - 1);
    final mine = animation.drive(
      CurveTween(curve: Interval(start, start + _share, curve: Motion.enter)),
    );
    return FadeTransition(
      opacity: mine,
      child: AnimatedBuilder(
        animation: mine,
        builder: (context, child) => Transform.translate(
          offset: Offset(0, _rise * (1 - mine.value)),
          child: child,
        ),
        child: child,
      ),
    );
  }
}

/// The skeleton on its way out, over what is arriving under it.
///
/// A sliver one pixel tall that paints past itself: a viewport paints earlier
/// slivers over later ones, so the skeleton lies on top of the rows until they
/// can be seen, and there is no frame with neither.
class DetailSkeletonExit extends StatelessWidget {
  const DetailSkeletonExit({super.key, required this.reveal, required this.child});

  /// The same clock the rows arrive by.
  final Animation<double> reveal;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: SizedBox(
        height: 1,
        child: AnimatedBuilder(
          animation: reveal,
          child: child,
          builder: (context, child) {
            // It holds while the first rows come up, and is gone before the last.
            final gone = const Interval(0.2, 0.7, curve: Motion.standard).transform(reveal.value);
            if (gone >= 1) return const SizedBox.shrink();
            return OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: 0,
              maxHeight: double.infinity,
              child: IgnorePointer(
                child: ExcludeSemantics(child: Opacity(opacity: 1 - gone, child: child)),
              ),
            );
          },
        ),
      ),
    );
  }
}
