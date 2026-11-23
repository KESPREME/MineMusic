// libminemix: the native half of AutoMix v2 (docs/PLAN-automix-v2.md section 3).
//
// This header is the portable core: no JNI, no Android headers, so the same
// translation unit builds on the phone (CMakeLists.txt) and on the dev machine
// (tool/mix_render/CMakeLists.txt) where the offline render tests run.
//
// P1a ships only the toolchain proof: a version string and a self-test that
// constructs a Signalsmith stretcher and pushes a tone through it. The renderer
// itself (envelopes, shelves, limiter, splice) arrives in P1b.
#pragma once

#include <string>

namespace minemix {

// Bumped when the Java <-> native contract changes.
constexpr int kApiVersion = 1;

// "minemix 0.1.0 api 1 (signalsmith-stretch 1.4.0, signalsmith-linear 0.6.4)".
const char* version();

struct SelfTestResult {
  bool ok = false;
  int inputLatency = 0;   // frames, from Signalsmith's inputLatency()
  int outputLatency = 0;  // frames, from Signalsmith's outputLatency()
  int outputFrames = 0;   // frames the stretch produced
  double rms = 0;         // of the stretched left channel
  double peak = 0;        // of both channels
  std::string detail;     // "ok ..." on success, the failing check otherwise
};

// Time-stretches one second of a stereo tone by 5 % with a fixed-seed
// stretcher and checks the result is finite, non-silent and not clipped.
// Never throws.
SelfTestResult selfTest();

}  // namespace minemix
