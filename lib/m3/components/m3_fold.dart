import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../motion/m3_spring.dart';

/// How far the mini player is folded into its badge and the bar made compact:
/// one number on one spring, and what each part makes of it.
///
/// An `M3BottomStack` owns it; the bar and the mini player under it read it
/// while painting. Nothing here lays anything out.
class M3Fold {
  M3Fold(this.t);

  /// 0 the full strip and bar, 1 folded. Runs a little past both ends.
  final M3Spring t;

  /// How far a swipe has taken the mini player down.
  final ValueNotifier<double> sunk = ValueNotifier(0);

  /// Past the middle: the badge takes the touches and is what is said.
  final ValueNotifier<bool> folded = ValueNotifier(false);

  /// Nothing travels then: it is one place or the other, and fades between.
  bool reduced = false;

  /// From the end of the bar to the middle of the badge; the bar says.
  double badgeFromEnd = 92;

  /// The strip's height and how far the compact bar sits lower, as laid out.
  double miniHeight = 0;
  double miniWidth = 0;
  double drop = 0;

  /// What the geometry goes by.
  double get _at => reduced ? (t.value >= 0.5 ? 1 : 0) : t.value;

  static double _span(double at, double from, double to) =>
      ((at - from) / (to - from)).clamp(0.0, 1.0);

  static double _ease(double x) => x * x * (3 - 2 * x);

  /// How much of the strip's words, buttons and line still shows.
  double get words => 1 - _span(_at, 0, 0.3);

  /// The container closing round the cover, which goes along to stand over the
  /// badge's place: both of its ends only ever move towards there.
  double get narrow => _ease(_span(_at, 0, 0.55));

  /// The way down from there. Arrives with speed left, so that the spring's
  /// overshoot shows.
  double get down {
    final u = math.max(0.0, (_at - 0.35) / 0.65);
    return u * u * (2 - u);
  }

  /// The circle turning into the scallop.
  double get scallop => _ease(_span(_at, 0.5, 1));

  /// The tabs moving up together, and the bar down.
  double get room => _ease(_span(_at, 0.3, 1));

  double get labels => reduced
      ? 1 - _span(t.value, 0, 0.5)
      : 1 - _span(t.value, 0.3, 0.8);

  double get ring => _span(_at, 0.75, 1);

  /// Of the whole mini player: with reduced motion it fades out where it was
  /// and in where it goes.
  double get miniOpacity =>
      reduced ? (2 * t.value - 1).abs().clamp(0.0, 1.0) : 1;

  static M3Fold? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<M3FoldScope>()?.fold;

  void dispose() {
    folded.dispose();
    sunk.dispose();
  }
}

class M3FoldScope extends InheritedWidget {
  const M3FoldScope({
    super.key,
    required this.fold,
    required this.hasMini,
    required super.child,
  });

  final M3Fold fold;

  /// There is a mini player to fold, so the bar has to make room for it.
  final bool hasMini;

  @override
  bool updateShouldNotify(M3FoldScope old) =>
      fold != old.fold || hasMini != old.hasMini;
}
