import 'dart:async';

import 'package:flutter/widgets.dart';

/// Plays the gallery without a finger: every beat, each section runs its main
/// motion once, so the motion can be filmed. Beats alternate, so an odd one can
/// undo what an even one did.
class GalleryTape extends StatefulWidget {
  const GalleryTape({
    super.key,
    this.playing = true,
    this.every = const Duration(milliseconds: 1600),
    required this.child,
  });

  final bool playing;
  final Duration every;
  final Widget child;

  /// The count of beats so far. Stays at 0 outside a tape.
  static ValueNotifier<int> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TapeScope>()?.beat ?? _still;

  static final ValueNotifier<int> _still = ValueNotifier<int>(0);

  @override
  State<GalleryTape> createState() => _GalleryTapeState();
}

class _GalleryTapeState extends State<GalleryTape> {
  final ValueNotifier<int> _beat = ValueNotifier<int>(0);
  Timer? _timer;

  void _sync() {
    _timer?.cancel();
    _timer = widget.playing
        ? Timer.periodic(widget.every, (_) => _beat.value++)
        : null;
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(GalleryTape oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing != oldWidget.playing || widget.every != oldWidget.every) {
      _sync();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _TapeScope(beat: _beat, child: widget.child);
}

class _TapeScope extends InheritedWidget {
  const _TapeScope({required this.beat, required super.child});

  final ValueNotifier<int> beat;

  @override
  bool updateShouldNotify(_TapeScope oldWidget) => beat != oldWidget.beat;
}
