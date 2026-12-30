import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/tokens/motion.dart';

/// A play button's glyph. While the song is on its way a thin ring stands in
/// its place, after a moment, so that a quick start shows no spinner at all.
///
/// Only the glyph changes: the button around it keeps its size and its tap.
/// The ring is taken out of the tree when the load ends, so nothing keeps
/// ticking afterwards, and the player's own gates mute it while it is hidden.
class LoadingGlyph extends StatefulWidget {
  const LoadingGlyph({
    super.key,
    required this.loading,
    required this.size,
    required this.color,
    required this.child,
  });

  final bool loading;

  /// The room the glyph takes.
  final double size;
  final Color color;

  /// The glyph itself.
  final Widget child;

  @override
  State<LoadingGlyph> createState() => _LoadingGlyphState();
}

class _LoadingGlyphState extends State<LoadingGlyph> {
  Timer? _delay;
  bool _due = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(LoadingGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.loading != widget.loading) _sync();
  }

  void _sync() {
    _delay?.cancel();
    _due = false;
    if (widget.loading) {
      _delay = Timer(Motion.loadingDelay, () {
        if (mounted) setState(() => _due = true);
      });
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_due) return widget.child;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return SizedBox.square(
      dimension: widget.size,
      child: Center(
        child: SizedBox.square(
          dimension: widget.size * 0.66,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: widget.color,
            // With animations off, a ring that stands still.
            value: still ? 0.75 : null,
          ),
        ),
      ),
    );
  }
}
