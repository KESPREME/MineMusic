#include "minemix.h"

#include <cmath>
#include <cstdio>
#include <exception>
#include <vector>

#include "signalsmith-stretch/signalsmith-stretch.h"

namespace minemix {

const char* version() {
  return "minemix 0.2.0 api 2 (signalsmith-stretch 1.4.0, signalsmith-linear 0.6.4)";
}

SelfTestResult selfTest() {
  SelfTestResult r;
  try {
    constexpr int kRate = 48000;
    constexpr int kChannels = 2;
    constexpr int kInFrames = kRate;  // one second
    // Played 5 % faster: the input is consumed 1.05x as fast as it is output,
    // so the output is shorter. 0.92-1.12 is the P1 beat-match window.
    constexpr double kRatio = 1.05;
    const int outFrames = static_cast<int>(kInFrames / kRatio);

    // A fixed seed keeps the host render tests reproducible (the default
    // constructor seeds from std::random_device).
    signalsmith::stretch::SignalsmithStretch<float> stretch(1);
    stretch.presetDefault(kChannels, static_cast<float>(kRate));
    r.inputLatency = stretch.inputLatency();
    r.outputLatency = stretch.outputLatency();

    std::vector<std::vector<float>> in(kChannels, std::vector<float>(kInFrames));
    std::vector<std::vector<float>> out(kChannels, std::vector<float>(outFrames));
    const double kTwoPi = 6.283185307179586;
    for (int i = 0; i < kInFrames; ++i) {
      in[0][i] = static_cast<float>(0.5 * std::sin(kTwoPi * 440.0 * i / kRate));
      in[1][i] = static_cast<float>(0.5 * std::sin(kTwoPi * 660.0 * i / kRate));
    }
    float* inPtr[kChannels] = {in[0].data(), in[1].data()};
    float* outPtr[kChannels] = {out[0].data(), out[1].data()};

    if (!stretch.exact(inPtr, kInFrames, outPtr, outFrames)) {
      r.detail = "fail: input shorter than the stretcher's seek length";
      return r;
    }
    r.outputFrames = outFrames;

    double sumSquares = 0;
    for (int c = 0; c < kChannels; ++c) {
      for (int i = 0; i < outFrames; ++i) {
        const float v = out[c][i];
        if (!std::isfinite(v)) {
          r.detail = "fail: non-finite sample in the stretched output";
          return r;
        }
        const double a = std::fabs(static_cast<double>(v));
        if (a > r.peak) r.peak = a;
        if (c == 0) sumSquares += static_cast<double>(v) * v;
      }
    }
    r.rms = std::sqrt(sumSquares / outFrames);

    // A 0.5-amplitude sine has an RMS of 0.354; a healthy stretch stays near it.
    if (r.rms < 0.15 || r.rms > 0.6) {
      char buf[96];
      std::snprintf(buf, sizeof buf, "fail: output rms %.3f outside 0.15..0.60", r.rms);
      r.detail = buf;
      return r;
    }
    if (r.peak > 1.0) {
      char buf[96];
      std::snprintf(buf, sizeof buf, "fail: output peak %.3f above 1.0", r.peak);
      r.detail = buf;
      return r;
    }

    char buf[160];
    std::snprintf(buf, sizeof buf,
                  "ok stretch %d -> %d frames, latency in %d out %d, rms %.3f peak %.3f",
                  kInFrames, outFrames, r.inputLatency, r.outputLatency, r.rms, r.peak);
    r.detail = buf;
    r.ok = true;
  } catch (const std::exception& e) {
    r.detail = std::string("fail: exception: ") + e.what();
  } catch (...) {
    r.detail = "fail: unknown exception";
  }
  return r;
}

}  // namespace minemix
