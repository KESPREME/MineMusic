import 'package:flutter/material.dart';

import '../../services/lyrics/lyric_clock.dart';

/// The words of the playing song, followed in time. Draws no background, header
/// or playback controls: the player has those.
class M3LyricsView extends StatefulWidget {
  const M3LyricsView({
    super.key,
    required this.clock,
    this.padding = EdgeInsets.zero,
    this.onUserScroll,
  });

  /// The player's one clock; not owned here.
  final LyricClock clock;

  /// Kept clear at the ends of the list, such as for the header.
  final EdgeInsets padding;

  /// A finger moved the words: true away from the start, false towards it.
  final ValueChanged<bool>? onUserScroll;

  @override
  State<M3LyricsView> createState() => _M3LyricsViewState();
}

class _M3LyricsViewState extends State<M3LyricsView> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
