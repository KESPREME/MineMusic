import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../motion/m3_spring.dart';
import '../../tokens/m3_motion.dart';

/// Carries each card from where it was to where it is when the layout changes,
/// such as between a grid and a list. It only paints: the new layout is there
/// at once. Call [shift] just before the rebuild that changes it.
class M3Shifter {
  M3Shifter(TickerProvider vsync) : progress = M3Spring(vsync: vsync);

  /// 1 at the old place, 0 at the new one.
  final M3Spring progress;

  final Map<Object, RenderShift> _cards = {};
  final Map<Object, Offset> _from = {};

  /// Turns back the way it came if [reverse] and the move is still running.
  void shift(M3Motion motion, {required bool reverse}) {
    if (motion.reduced) {
      _from.clear();
      progress.jumpTo(0);
      return;
    }
    final turning = reverse && progress.isAnimating;
    final at = progress.value;
    final velocity = progress.velocity;
    _from.clear();
    for (final MapEntry(:key, value: card) in _cards.entries) {
      if (!card.attached || !card.hasSize) continue;
      final rest = card.localToGlobal(Offset.zero);
      _from[key] = rest + card.delta * (turning ? 1 : at);
    }
    for (final card in _cards.values) {
      card.forget();
    }
    progress.jumpTo(turning ? 1 - at : 1);
    progress.animateTo(0, motion.spatialDefault,
        velocity: turning ? -velocity : 0);
  }

  void dispose() => progress.dispose();
}

class M3Shift extends SingleChildRenderObjectWidget {
  const M3Shift(
      {super.key, required this.shifter, required this.id, super.child});

  final M3Shifter shifter;
  final Object id;

  @override
  RenderShift createRenderObject(BuildContext context) =>
      RenderShift(shifter, id);

  @override
  void updateRenderObject(BuildContext context, RenderShift renderObject) =>
      renderObject.id = id;
}

class RenderShift extends RenderProxyBox {
  RenderShift(this._shifter, this._id);

  final M3Shifter _shifter;
  Object _id;

  /// From where it rests to where it was.
  Offset delta = Offset.zero;
  bool _placed = false;

  set id(Object value) {
    if (value == _id) return;
    if (identical(_shifter._cards[_id], this)) _shifter._cards.remove(_id);
    _id = value;
    _shifter._cards[value] = this;
  }

  void forget() {
    _placed = false;
    delta = Offset.zero;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _shifter._cards[_id] = this;
    _shifter.progress.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _shifter.progress.removeListener(markNeedsPaint);
    if (identical(_shifter._cards[_id], this)) _shifter._cards.remove(_id);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_placed) {
      _placed = true;
      final from = _shifter._from[_id];
      if (from != null) delta = from - localToGlobal(Offset.zero);
    }
    super.paint(context, offset + delta * _shifter.progress.value);
  }
}
