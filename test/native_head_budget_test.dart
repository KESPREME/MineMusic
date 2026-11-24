// The head fetch must cover the longest mix the planner makes, or a Long mix is refused as
// `b_short` and falls back to the legacy engine (AM5-B made Long up to 40 s; kHeadMs was 45 s).

import 'package:flutter_test/flutter_test.dart';
import 'package:music_streaming_app/services/transition/native_mix_port.dart';
import 'package:music_streaming_app/services/transition/native_mixer.dart';
import 'package:music_streaming_app/services/transition/transition_engine.dart';
import 'package:music_streaming_app/services/transition/transition_planner.dart';
import 'package:music_streaming_app/services/transition/transition_settings.dart';

void main() {
  test('the head covers the longest plan: cue + (Long overlap + glide) x max rate + slack + margin', () {
    final worst = TransitionPlanner.maxSkippedLeadInMs +
        (MixLength.long.maxMs + MixPlanner.maxGlideOverrunMs) * MixPlanner.maxRate +
        NativeMixer.regionSlackMs +
        TransitionEngine.headMarginMs;
    expect(kHeadMs, greaterThanOrEqualTo(worst.ceil()));
  });
}
