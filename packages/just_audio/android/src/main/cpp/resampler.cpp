#include "resampler.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <numeric>

namespace minemix {

namespace {

constexpr double kPi = 3.14159265358979323846;

// Design targets. Passband edge and stopband edge as fractions of the lower Nyquist frequency.
constexpr double kPassEdge = 0.90;
constexpr double kStopEdge = 1.00;
constexpr double kStopbandDb = 95.0;

double besselI0(double x) {
  double sum = 1.0, term = 1.0;
  const double q = x * x / 4.0;
  for (int k = 1; k < 60; ++k) {
    term *= q / (static_cast<double>(k) * k);
    sum += term;
    if (term < sum * 1e-17) break;
  }
  return sum;
}

double sinc(double x) {
  if (std::fabs(x) < 1e-12) return 1.0;
  const double px = kPi * x;
  return std::sin(px) / px;
}

}  // namespace

bool StereoResampler::configure(int srcRate, int dstRate, std::string* error) {
  std::string scratch;
  std::string& err = error != nullptr ? *error : scratch;
  if (srcRate < 8000 || srcRate > 384000 || dstRate < 8000 || dstRate > 384000) {
    err = "resampler: rate outside 8000..384000 Hz";
    return false;
  }
  srcRate_ = srcRate;
  dstRate_ = dstRate;
  taps_.clear();
  if (srcRate == dstRate) {
    phases_ = 1;
    step_ = 1;
    halfWidth_ = 0;
    reset();
    return true;
  }

  const int g = std::gcd(srcRate, dstRate);
  phases_ = dstRate / g;
  step_ = srcRate / g;
  if (phases_ > kMaxPhases) {
    err = "resampler: ratio needs too many phases";
    srcRate_ = dstRate_ = 0;
    return false;
  }

  // Cutoff and transition in cycles per INPUT sample. The lower Nyquist frequency of the pair
  // decides, because that is where either aliasing (down) or imaging (up) begins.
  const double nyqIn = 0.5 * std::min(1.0, static_cast<double>(dstRate) / srcRate);  // cycles/input sample
  const double fc = 0.5 * (kPassEdge + kStopEdge) * nyqIn;
  const double delta = (kStopEdge - kPassEdge) * nyqIn;
  const double beta = 0.1102 * (kStopbandDb - 8.7);
  const double length = (kStopbandDb - 7.95) / (14.36 * delta);
  halfWidth_ = std::max(8, static_cast<int>(std::ceil(length / 2.0)) + 1);

  const int taps = 2 * halfWidth_;
  taps_.assign(static_cast<size_t>(phases_) * static_cast<size_t>(taps), 0.0f);
  const double i0beta = besselI0(beta);
  std::vector<double> row(static_cast<size_t>(taps));
  for (int ph = 0; ph < phases_; ++ph) {
    double sum = 0.0;
    for (int k = 0; k < taps; ++k) {
      // Distance, in input samples, from the kernel centre to the sample this tap reads.
      const double u = static_cast<double>(ph) / phases_ + static_cast<double>(halfWidth_ - 1 - k);
      const double x = u / halfWidth_;
      double w = 0.0;
      if (std::fabs(x) <= 1.0) w = besselI0(beta * std::sqrt(std::max(0.0, 1.0 - x * x))) / i0beta;
      const double v = 2.0 * fc * sinc(2.0 * fc * u) * w;
      row[static_cast<size_t>(k)] = v;
      sum += v;
    }
    // DC gain exactly 1 in every phase: no level steps between phases.
    const double norm = sum != 0.0 ? 1.0 / sum : 1.0;
    for (int k = 0; k < taps; ++k) {
      taps_[static_cast<size_t>(ph) * static_cast<size_t>(taps) + static_cast<size_t>(k)] =
          static_cast<float>(row[static_cast<size_t>(k)] * norm);
    }
  }
  reset();
  return true;
}

void StereoResampler::reset() {
  buf_.assign(2 * static_cast<size_t>(halfWidth_), 0.0f);
  bufStart_ = -static_cast<int64_t>(halfWidth_);
  inEnd_ = 0;
  outCount_ = 0;
  nextPos_ = 0;
}

int64_t StereoResampler::maxOutputFrames(int64_t nIn) const {
  if (nIn < 0) return 0;
  if (unity()) return nIn;
  if (phases_ <= 0) return 0;
  return (nIn * phases_ + step_ - 1) / step_ + 1;
}

int64_t StereoResampler::process(const float* in, int64_t nIn, float* out, int64_t outCapacity) {
  if (srcRate_ <= 0 || nIn < 0 || (nIn > 0 && in == nullptr)) return -1;
  if (outCapacity < maxOutputFrames(nIn)) return -1;
  if (unity()) {
    if (nIn > 0) std::memcpy(out, in, sizeof(float) * 2 * static_cast<size_t>(nIn));
    inEnd_ += nIn;
    outCount_ += nIn;
    return nIn;
  }

  if (nIn > 0) {
    buf_.insert(buf_.end(), in, in + 2 * static_cast<size_t>(nIn));
    inEnd_ += nIn;
  }

  const int taps = 2 * halfWidth_;
  int64_t n = 0;
  for (;;) {
    const int64_t i = nextPos_ / phases_;
    const int ph = static_cast<int>(nextPos_ % phases_);
    if (i + halfWidth_ >= inEnd_) break;  // needs a frame that has not arrived
    const int64_t m0 = i - halfWidth_ + 1;
    const float* x = buf_.data() + 2 * static_cast<size_t>(m0 - bufStart_);
    const float* h = taps_.data() + static_cast<size_t>(ph) * static_cast<size_t>(taps);
    float l0 = 0.f, l1 = 0.f, r0 = 0.f, r1 = 0.f;
    for (int k = 0; k < taps; k += 2) {
      const float h0 = h[k], h1 = h[k + 1];
      l0 += h0 * x[2 * k];
      r0 += h0 * x[2 * k + 1];
      l1 += h1 * x[2 * k + 2];
      r1 += h1 * x[2 * k + 3];
    }
    out[2 * n] = l0 + l1;
    out[2 * n + 1] = r0 + r1;
    ++n;
    nextPos_ += step_;
  }
  outCount_ += n;

  // Drop the history no later output needs.
  const int64_t keepFrom = nextPos_ / phases_ - halfWidth_ + 1;
  if (keepFrom > bufStart_) {
    const int64_t drop = std::min<int64_t>(keepFrom - bufStart_, static_cast<int64_t>(buf_.size() / 2));
    buf_.erase(buf_.begin(), buf_.begin() + 2 * static_cast<std::ptrdiff_t>(drop));
    bufStart_ += drop;
  }
  return n;
}

int64_t StereoResampler::flush(float* out, int64_t outCapacity) {
  if (unity()) return 0;
  std::vector<float> zeros(2 * static_cast<size_t>(halfWidth_), 0.0f);
  return process(zeros.data(), halfWidth_, out, outCapacity);
}

}  // namespace minemix
