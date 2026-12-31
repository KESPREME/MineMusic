// MixRenderer: the sample-exact AutoMix v2 mixer (docs/PLAN-automix-v2.md sections 2-4).
//
// Given a MixPlan, the outgoing song A (live frames, from the takeover) and the incoming
// region B (from cueMs), it produces the mix, block by block, with no allocation after
// prepare():
//
//   A -> stretch(outRate) -> outGain -> width -> [HP] -> [LP] -> EQ --\
//                                                                     +--> (loudness) --> true-peak
//   B -> stretch(inRate) -> inGain*level -> [HP] -> EQ ---------------/      lookahead limiter -> (dither) -> out
//
// EQ is three bands (low shelf 200 Hz, peak 1 kHz Q 0.5, high shelf 3.5 kHz); a band whose envelope
// is empty is not run. With an outEcho envelope outGain moves AFTER the EQ: the post-EQ song is split
// into the dry path (times outGain) and a send (times outEcho) into a feedback delay of echoMs, whose
// repeats are high-passed (500 Hz) and low-passed (5 kHz) each time round, join the mix bus after the
// loudness stage, and are faded out over the last 50 ms of the mix.
//
// Every gain, shelf gain, filter cutoff and the stretch rate follow the plan's envelopes per sample
// (the shelf and filter coefficients are interpolated every 16 samples), so automation never
// zippers and a pause freezes the mix at the exact frame. [HP] and [LP] are 4th-order Butterworth
// (24 dB/octave) and run only when the plan has outHpHz / outLpHz / inHpHz envelopes (the F blend);
// each starts in the steady state of its first sample, because the song is already playing when
// the mix takes over. A plan with any of them also gets a loudness makeup: the renderer estimates,
// for a programme-like spectrum, how much power the filters and the bass swap take out and lifts
// the mix by the difference (never under 1, never over +4 dB), so a filter sweep does not dip the
// level. A plan with a mid or high band or outWidth (AutoMix v4) instead holds the sum at ONE song's
// power: the factor (-4..+4 dB) is 1 while A plays alone at gain 1, and 1 once A is silent. Plans with
// none of these are rendered exactly as before. The output is deterministic: the same plan and
// inputs give the same bits (the stretchers are seeded, the dither is a fixed-seed xorshift).
//
// A VARIABLE outRate. A then advances outRate frames per output frame, so frames in and frames out
// differ: feed it with push() and collect with pull(). Output frame 0 is still A at takeoverMs. The
// stretcher needs inputLatency + outputLatency frames of A (7200 = 150 ms at 48 kHz, rate 1) before it
// can be primed, so pull() returns nothing until neededInput() frames are in; that is buffering, not a
// delay of the audio. The first 20 ms cross from the untouched input to the stretched one.
//
// LATENCY. The limiter looks ahead, so the output lags the input by latencyFrames()
// (about 1.8 ms). Output frame k of the call sequence is mix frame k - latencyFrames().
// A host that wants exactly mixFrames() frames of mix feeds latencyFrames() extra frames
// (A = nothing) and drops the first latencyFrames() outputs; renderMix() does that.
//
// THREADING. prepare() allocates and may take tens of ms; process(), push() and pull() are real-time
// safe (no allocation, no locks, no I/O). The first pull() of a variable-rate mix also primes the
// stretcher, about one outputLatency of extra work. One renderer is not thread-safe against itself.
#pragma once

#include <cstdint>
#include <memory>
#include <string>

#include "mix_plan.h"

namespace minemix {

struct RenderOptions {
  int sampleRate = 48000;
  // Add TPDF dither (+-1 LSB of a 16-bit file) to the output. Only for a PCM16 sink.
  bool pcm16Dither = false;
  // Signalsmith block and interval, ms. Smaller = better transients, worse bass.
  double stretchBlockMs = 120.0;
  double stretchIntervalMs = 30.0;
  bool stretchSplitComputation = true;
  // Safety margin under the plan's limiter ceiling, dB. The limiter estimates the true peak\n  // with 4x oversampling, which can read up to ~0.17 dB low at fs/4; 0.2 dB keeps a 16x\n  // oracle under the ceiling even there.
  double limiterMarginDb = 0.2;
};

class MixRenderer {
 public:
  MixRenderer();
  ~MixRenderer();
  MixRenderer(const MixRenderer&) = delete;
  MixRenderer& operator=(const MixRenderer&) = delete;

  // Not real-time. `b` is interleaved stereo float starting at plan.cueMs (frame 0 is B at
  // cueMs); it is copied. Returns false and sets `error` for an invalid plan or a rate
  // outside 8000..192000 Hz.
  bool prepare(const MixPlanData& plan, const float* b, int64_t bFrames,
               const RenderOptions& options, std::string* error);

  // Length of the mix in frames: the last envelope point, rounded.
  int64_t mixFrames() const;
  // Output delay of the limiter in frames.
  int latencyFrames() const;
  // Where B continues after the mix: cueMs + the integral of inRate over the mix, ms.
  // ExoPlayer's clipped B item starts here (the plan's `resumeMs`).
  double resumeMs() const;
  // True once the stretcher or the direct path needed B frames beyond the region.
  bool bExhausted() const;
  // The deepest gain reduction the limiter has applied so far, as a linear gain (1.0 = none).
  double lowestLimiterGain() const;
  // Number of output frames rendered so far (limiter delay included).
  int64_t framesProcessed() const;

  // Real-time. `a`: `frames` interleaved stereo frames of A (nullptr = silence); `out`:
  // `frames` interleaved stereo frames. May be called with any `frames` >= 0. Not for a
  // variableRate() plan (it writes silence there).
  void process(const float* a, float* out, int frames);

  // True when the plan has an outRate other than 1: A goes through push() and pull().
  bool variableRate() const;
  // How many frames of A, counted from the takeover, must have been pushed to render the next
  // `outFrames` output frames.
  int64_t neededInput(int64_t outFrames) const;
  // The next `frames` frames of A (nullptr = silence). At most kMaxPushFrames between pulls that
  // have taken everything ready; more than that is dropped.
  void push(const float* a, int frames);
  // Renders what the pushed frames allow, up to `maxFrames`, in blocks of 256 from the current
  // position: the output does not depend on the push sizes. Returns the frames written.
  int pull(float* out, int maxFrames);
  static constexpr int kMaxPushFrames = 8192;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

struct RenderStats {
  int64_t mixFrames = 0;
  double resumeMs = 0;
  int latencyFrames = 0;
  double lowestLimiterGain = 1.0;
  bool bExhausted = false;
};

// Whole-mix convenience (host CLI, tests, the JNI one-shot). Renders exactly
// mixFrames() frames into `out` (capacity `outCapacityFrames`), latency compensated.
// Returns the frames written, or -1 with `error` set. `stats` may be null.
int64_t renderMix(const MixPlanData& plan, const float* a, int64_t aFrames, const float* b,
                  int64_t bFrames, const RenderOptions& options, float* out,
                  int64_t outCapacityFrames, RenderStats* stats, std::string* error);

}  // namespace minemix
