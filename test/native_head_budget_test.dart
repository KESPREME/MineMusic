// The head fetch must cover the longest mix the planner makes, or a Long mix is refused as
// `b_short` and falls back to the legacy engine (AM5-B made Long up to 40 s; kHeadMs was 45 s).
// AutoMix v4: the planner holds every plan to its own budget (cue + what the mix consumes of the
// incoming song + what plays on after it); mix_v4_planner_test.dart checks real plans against
// kHeadMs.

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/native_mix_port.dart';
import 'package:music_streaming_app/services/transition/native_mixer.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';

void main() {
  test('the head covers the planner\'s budget plus the region slack and the head margin', () {
    const worst = MixPlanner.headBudgetMs + NativeMixer.regionSlackMs + TransitionEngine.headMarginMs;
    expect(kHeadMs, greaterThanOrEqualTo(worst));
  });
}
