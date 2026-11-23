// StereoResampler: polyphase Kaiser-windowed-sinc sample-rate converter for interleaved stereo
// float audio (docs/PLAN-automix-v2.md section 3.2: "polyphase Kaiser sinc, ~100 dB").
//
// WHAT IT IS FOR. AutoMix mode keeps one output rate on the AudioTrack (the device's rate), so
// the sink converts every song to it and the incoming region of a mix is decoded at it. A song
// that already has the device rate is never resampled.
//
// QUALITY. Passband flat to 0.90 of the lower Nyquist frequency (ripple under 0.01 dB), stopband
// from 1.00 of it at least 95 dB down, DC gain exactly 1 in every phase. For src != dst the
// filter is a lowpass at the lower of the two Nyquist frequencies, so downsampling does not
// alias and upsampling leaves no images. The test is tool/mix_render/resampler_tests.cpp.
//
// TIME ALIGNMENT. Output frame j is the input signal evaluated at j * src / dst input frames;
// there is no group delay in the content. The converter only needs `latencyInputFrames()` input
// frames *after* a position before it can emit it, so a streaming caller sees the output lag
// the input by about that many frames (flush() pushes zeros through to empty it).
//
// THREADING. Not thread safe. process() allocates only while its internal buffer grows (the
// first calls); a steady stream of equal-sized chunks allocates nothing.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace minemix {

class StereoResampler {
 public:
  StereoResampler() = default;

  // Builds the filter bank for srcRate -> dstRate. false (and `error`) when a rate is outside
  // 8000..384000 Hz or the ratio needs more than kMaxPhases phases (an odd pair such as
  // 44100 -> 47999). Also resets the stream state.
  bool configure(int srcRate, int dstRate, std::string* error);

  // Forgets the stream: the next input is the start of a signal (zeros before it).
  void reset();

  int srcRate() const { return srcRate_; }
  int dstRate() const { return dstRate_; }
  bool unity() const { return srcRate_ == dstRate_; }

  // Input frames needed after a position before its output can be written.
  int latencyInputFrames() const { return halfWidth_; }

  // The most output frames process() can write for `nIn` input frames at any point of a stream.
  int64_t maxOutputFrames(int64_t nIn) const;

  // Appends `nIn` input frames (`in` may be null when nIn == 0) and writes every output frame
  // whose kernel lies within what has been seen. `outCapacity` must be >= maxOutputFrames(nIn);
  // returns the frames written, or -1 when it is not.
  int64_t process(const float* in, int64_t nIn, float* out, int64_t outCapacity);

  // Feeds latencyInputFrames() frames of silence so the output catches up with all input so far.
  // The converter then holds nothing that matters; call reset() before the next stream.
  int64_t flush(float* out, int64_t outCapacity);

  // Total frames pushed in and written out since configure()/reset().
  int64_t framesIn() const { return inEnd_; }
  int64_t framesOut() const { return outCount_; }

  static constexpr int kMaxPhases = 1024;

 private:
  int srcRate_ = 0;
  int dstRate_ = 0;
  int phases_ = 1;      // L
  int step_ = 1;        // M
  int halfWidth_ = 1;   // Hw: taps per phase = 2 * Hw
  std::vector<float> taps_;  // [phase][2 * Hw]

  // Input history: frames [bufStart_, inEnd_) in global frame numbers, interleaved. The first
  // real frame is number 0; the frames before it are the zeros the signal "was" before it began.
  std::vector<float> buf_;
  int64_t bufStart_ = 0;
  int64_t inEnd_ = 0;
  int64_t outCount_ = 0;
  int64_t nextPos_ = 0;  // next output's position in 1/phases_ input frames
};

}  // namespace minemix
