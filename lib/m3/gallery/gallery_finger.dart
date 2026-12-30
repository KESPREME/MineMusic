import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'gallery_tape.dart';

/// A finger for the tape: on the beat it presses [child] at [at] and lets go,
/// through the real touch path, so that what is filmed is what a touch does.
/// Outside a tape, and while [child] is covered or scrolled away, it does
/// nothing.
class GalleryFinger extends StatefulWidget {
  const GalleryFinger({
    super.key,
    this.at = Alignment.center,
    this.period = 1,
    this.phase = 0,
    required this.child,
  });

  /// How long the finger stays down.
  static const Duration hold = Duration(milliseconds: 300);

  final Alignment at;

  /// Presses on the beats that leave [phase] when divided by this.
  final int period;
  final int phase;
  final Widget child;

  @override
  State<GalleryFinger> createState() => _GalleryFingerState();
}

class _GalleryFingerState extends State<GalleryFinger> {
  static int _pointer = 900000;

  ValueNotifier<int>? _beat;
  Timer? _lift;
  PointerDownEvent? _down;

  void _onBeat() {
    if (_beat!.value % widget.period != widget.phase || _down != null) return;
    final box = context.findRenderObject()! as RenderBox;
    final position = box.localToGlobal(widget.at.alongSize(box.size));
    final view = View.of(context).viewId;
    final seen = HitTestResult();
    WidgetsBinding.instance.hitTestInView(seen, position, view);
    if (!seen.path.any((entry) => entry.target == box)) return;
    final down = _down =
        PointerDownEvent(pointer: _pointer++, position: position, viewId: view);
    GestureBinding.instance.handlePointerEvent(down);
    _lift = Timer(GalleryFinger.hold, _up);
  }

  void _up() {
    final down = _down;
    if (down == null) return;
    _down = null;
    GestureBinding.instance.handlePointerEvent(PointerUpEvent(
        pointer: down.pointer, position: down.position, viewId: down.viewId));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final beat = GalleryTape.of(context);
    if (beat == _beat) return;
    _beat?.removeListener(_onBeat);
    _beat = beat..addListener(_onBeat);
  }

  // A finger still down is simply forgotten: the child is already gone, so
  // there is nobody to tell.
  @override
  void dispose() {
    _beat?.removeListener(_onBeat);
    _lift?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      MetaData(behavior: HitTestBehavior.translucent, child: widget.child);
}
