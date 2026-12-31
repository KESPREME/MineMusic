import 'package:flutter/material.dart';

import '../design/tokens/motion.dart';

/// The one cover for a song, album or playlist that has none: a soft gradient of
/// the accent with a glyph, the same everywhere. Fills its parent.
class ArtPlaceholder extends StatelessWidget {
  const ArtPlaceholder({super.key, this.icon = Icons.music_note_rounded});

  /// What the missing cover stood for (a note, a playlist, a person).
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(accent, Colors.black, 0.55)!,
            Color.lerp(accent, Colors.black, 0.82)!,
          ],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final side = box.biggest.shortestSide;
          return Center(
            child: Icon(
              icon,
              size: side.isFinite ? (side * 0.42).clamp(14.0, 72.0) : 24,
              color: Colors.white.withValues(alpha: 0.6),
            ),
          );
        },
      ),
    );
  }
}

/// `Image.frameBuilder` for a cover or avatar off the network: it fades in once
/// when it arrives. One already in memory is simply there.
Widget fadeInFrame(BuildContext context, Widget child, int? frame,
    bool wasSynchronouslyLoaded) {
  if (wasSynchronouslyLoaded) return child;
  return AnimatedOpacity(
    opacity: frame == null ? 0 : 1,
    duration: Motion.resolve(context, Motion.normal),
    curve: Motion.enter,
    child: child,
  );
}
