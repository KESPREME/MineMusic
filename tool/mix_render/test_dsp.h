// Signal generators and measurement tools for the offline render tests (render_tests.cpp).
// Everything here is deliberately independent of the renderer's own DSP so a bug there
// cannot hide itself: the true-peak oracle uses a longer interpolator than the limiter, the
// loudness meter is the BS.1770-4 K-weighting written out from the standard, the band
// filters are plain Butterworth sections.
#pragma once

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstdint>
#include <cstring>
#include <vector>

namespace tdsp {

constexpr double kPi = 3.14159265358979323846;
constexpr int kRate = 48000;

using Buf = std::vector<float>;  // interleaved stereo

inline int64_t frames(const Buf& b) { return static_cast<int64_t>(b.size() / 2); }
inline double msToFrames(double ms, int sr = kRate) { return ms * sr / 1000.0; }
inline double dbToLin(double db) { return std::pow(10.0, db / 20.0); }
inline double linToDb(double lin) { return 20.0 * std::log10(std::max(lin, 1e-12)); }

inline Buf silence(int64_t n) { return Buf(static_cast<size_t>(n) * 2, 0.0f); }

// Deterministic white noise, [-1, 1).
class Rng {
 public:
  explicit Rng(uint32_t seed) : s_(seed ? seed : 1u) {}
  double white() {
    s_ ^= s_ << 13;
    s_ ^= s_ >> 17;
    s_ ^= s_ << 5;
    return static_cast<double>(s_) / 2147483648.0 - 1.0;
  }

 private:
  uint32_t s_;
};

inline void addSine(Buf& b, double freq, double amp, double phase = 0.0) {
  for (int64_t i = 0; i < frames(b); ++i) {
    const float v = static_cast<float>(amp * std::sin(2.0 * kPi * freq * static_cast<double>(i) / kRate + phase));
    b[static_cast<size_t>(2 * i)] += v;
    b[static_cast<size_t>(2 * i + 1)] += v;
  }
}

inline Buf sine(double freq, double amp, double ms) {
  Buf b = silence(static_cast<int64_t>(msToFrames(ms)));
  addSine(b, freq, amp);
  return b;
}

// Both channels get the same noise: Paul Kellet's economy pink filter on white.
inline Buf pinkNoise(uint32_t seed, double ms, double amp) {
  Buf b = silence(static_cast<int64_t>(msToFrames(ms)));
  Rng rng(seed);
  double b0 = 0, b1 = 0, b2 = 0;
  for (int64_t i = 0; i < frames(b); ++i) {
    const double w = rng.white();
    b0 = 0.99765 * b0 + w * 0.0990460;
    b1 = 0.96300 * b1 + w * 0.2965164;
    b2 = 0.57000 * b2 + w * 1.0526913;
    const float v = static_cast<float>(amp * (b0 + b1 + b2 + w * 0.1848) * 0.25);
    b[static_cast<size_t>(2 * i)] = v;
    b[static_cast<size_t>(2 * i + 1)] = v;
  }
  return b;
}

inline void scale(Buf& b, double g) {
  for (float& v : b) v = static_cast<float>(v * g);
}

inline double samplePeak(const Buf& b) {
  double p = 0;
  for (float v : b) p = std::max(p, static_cast<double>(std::fabs(v)));
  return p;
}

// A click track: at every beat a 60 Hz kick (50 ms, decaying) and a 1 ms 4 kHz click burst.
// `firstMs` is the time of the first click; clicks repeat every 60000/bpm ms.
inline Buf clickTrack(double bpm, double firstMs, double totalMs, double kickAmp = 0.5, double clickAmp = 0.6) {
  Buf b = silence(static_cast<int64_t>(msToFrames(totalMs)));
  const double beatMs = 60000.0 / bpm;
  for (double t = firstMs; t < totalMs; t += beatMs) {
    const int64_t start = static_cast<int64_t>(std::llround(msToFrames(t)));
    const int kickLen = static_cast<int>(msToFrames(50));
    for (int k = 0; k < kickLen; ++k) {
      const int64_t i = start + k;
      if (i >= frames(b)) break;
      const double s = static_cast<double>(k) / kRate;
      const float v = static_cast<float>(kickAmp * std::sin(2.0 * kPi * 60.0 * s) * std::exp(-s / 0.015));
      b[static_cast<size_t>(2 * i)] += v;
      b[static_cast<size_t>(2 * i + 1)] += v;
    }
    const int clickLen = static_cast<int>(msToFrames(1));
    for (int k = 0; k < clickLen; ++k) {
      const int64_t i = start + k;
      if (i >= frames(b)) break;
      const double u = static_cast<double>(k) / clickLen;
      const double hann = 0.5 - 0.5 * std::cos(2.0 * kPi * u);
      const float v = static_cast<float>(clickAmp * hann * std::sin(2.0 * kPi * 4000.0 * k / kRate));
      b[static_cast<size_t>(2 * i)] += v;
      b[static_cast<size_t>(2 * i + 1)] += v;
    }
  }
  return b;
}

// ---- click detection --------------------------------------------------------------------

// Time (ms) of the click nearest `expectedMs` in channel 0: the energy centroid of the
// first difference (which keeps the 4 kHz burst and drops the 60 Hz kick by 36 dB) around its
// smoothed peak. Returns -1 when nothing is there.
inline double detectClickMs(const Buf& b, double expectedMs, double searchMs, double* strength = nullptr) {
  const int64_t lo = std::max<int64_t>(2, static_cast<int64_t>(msToFrames(expectedMs - searchMs)));
  const int64_t hi = std::min<int64_t>(frames(b) - 2, static_cast<int64_t>(msToFrames(expectedMs + searchMs)));
  if (hi <= lo + 64) return -1;
  std::vector<double> e(static_cast<size_t>(hi - lo), 0.0);
  for (int64_t i = lo; i < hi; ++i) {
    const double d = static_cast<double>(b[static_cast<size_t>(2 * i)]) - b[static_cast<size_t>(2 * (i - 1))];
    e[static_cast<size_t>(i - lo)] = d * d;
  }
  const int box = 24;  // 0.5 ms
  double run = 0, best = 0;
  int64_t bestAt = -1;
  for (size_t i = 0; i < e.size(); ++i) {
    run += e[i];
    if (i >= static_cast<size_t>(box)) run -= e[i - static_cast<size_t>(box)];
    if (run > best) {
      best = run;
      bestAt = static_cast<int64_t>(i) - box / 2;
    }
  }
  if (bestAt < 0 || best < 1e-14) return -1;
  // Centroid within +-1.5 ms of the peak.
  const int64_t w = static_cast<int64_t>(msToFrames(1.5));
  double num = 0, den = 0;
  for (int64_t i = std::max<int64_t>(0, bestAt - w); i < std::min<int64_t>(static_cast<int64_t>(e.size()), bestAt + w); ++i) {
    num += static_cast<double>(i) * e[static_cast<size_t>(i)];
    den += e[static_cast<size_t>(i)];
  }
  if (strength != nullptr) *strength = best;
  return (static_cast<double>(lo) + num / den) * 1000.0 / kRate;
}

// ---- biquads for the measurements -------------------------------------------------------

struct Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
  double run(double x) {
    const double y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    return y;
  }
};

inline Biquad rbjLowpass(double f0, double q) {
  const double w = 2 * kPi * f0 / kRate, c = std::cos(w), al = std::sin(w) / (2 * q), a0 = 1 + al;
  Biquad b;
  b.b0 = (1 - c) / 2 / a0;
  b.b1 = (1 - c) / a0;
  b.b2 = (1 - c) / 2 / a0;
  b.a1 = -2 * c / a0;
  b.a2 = (1 - al) / a0;
  return b;
}
inline Biquad rbjHighpass(double f0, double q) {
  const double w = 2 * kPi * f0 / kRate, c = std::cos(w), al = std::sin(w) / (2 * q), a0 = 1 + al;
  Biquad b;
  b.b0 = (1 + c) / 2 / a0;
  b.b1 = -(1 + c) / a0;
  b.b2 = (1 + c) / 2 / a0;
  b.a1 = -2 * c / a0;
  b.a2 = (1 - al) / a0;
  return b;
}

// 4th-order Butterworth band, channel 0, as a mono signal.
inline std::vector<double> bandpass(const Buf& b, double lo, double hi) {
  Biquad h1 = rbjHighpass(lo, 0.5412), h2 = rbjHighpass(lo, 1.3066);
  Biquad l1 = rbjLowpass(hi, 0.5412), l2 = rbjLowpass(hi, 1.3066);
  std::vector<double> y(static_cast<size_t>(frames(b)));
  for (int64_t i = 0; i < frames(b); ++i) {
    y[static_cast<size_t>(i)] = l2.run(l1.run(h2.run(h1.run(b[static_cast<size_t>(2 * i)]))));
  }
  return y;
}

inline double rmsOf(const std::vector<double>& x, int64_t from, int64_t to) {
  from = std::max<int64_t>(0, from);
  to = std::min<int64_t>(static_cast<int64_t>(x.size()), to);
  if (to <= from) return 0;
  double s = 0;
  for (int64_t i = from; i < to; ++i) s += x[static_cast<size_t>(i)] * x[static_cast<size_t>(i)];
  return std::sqrt(s / static_cast<double>(to - from));
}

// ---- amplitude of one tone near a time (quadrature demodulation) ------------------------

inline double toneAmplitude(const Buf& b, double freq, double centreMs, double windowMs) {
  const int64_t n = static_cast<int64_t>(msToFrames(windowMs));
  const int64_t start = static_cast<int64_t>(msToFrames(centreMs)) - n / 2;
  double re = 0, im = 0;
  for (int64_t k = 0; k < n; ++k) {
    const int64_t i = start + k;
    if (i < 0 || i >= frames(b)) continue;
    const double ph = 2.0 * kPi * freq * static_cast<double>(i) / kRate;
    const double x = b[static_cast<size_t>(2 * i)];
    re += x * std::cos(ph);
    im += x * std::sin(ph);
  }
  return 2.0 * std::sqrt(re * re + im * im) / static_cast<double>(n);
}

// ---- true peak (oracle): 16x oversampling, 64-tap Kaiser sinc per phase ------------------

inline double truePeakLinear(const Buf& b) {
  constexpr int M = 32, kOver = 16;
  static std::vector<double> table;  // [phase 1..15][2M]
  if (table.empty()) {
    table.assign(static_cast<size_t>((kOver - 1) * 2 * M), 0.0);
    const double beta = 10.0;
    auto i0 = [](double x) {
      double sum = 1, term = 1;
      for (int k = 1; k < 60; ++k) {
        term *= (x / (2.0 * k)) * (x / (2.0 * k));
        sum += term;
      }
      return sum;
    };
    const double norm = i0(beta);
    for (int p = 1; p < kOver; ++p) {
      for (int m = 0; m < 2 * M; ++m) {
        const double u = (m - M + 1) - static_cast<double>(p) / kOver;
        const double r = u / M;
        const double w = i0(beta * std::sqrt(std::max(0.0, 1 - r * r))) / norm;
        const double s = std::fabs(u) < 1e-12 ? 1.0 : std::sin(kPi * u) / (kPi * u);
        table[static_cast<size_t>((p - 1) * 2 * M + m)] = s * w;
      }
    }
  }
  double peak = 0;
  const int64_t n = frames(b);
  for (int ch = 0; ch < 2; ++ch) {
    for (int64_t j = 0; j < n; ++j) {
      const double xj = std::fabs(static_cast<double>(b[static_cast<size_t>(2 * j + ch)]));
      peak = std::max(peak, xj);
      if (j + 1 >= n || j - M + 1 < 0 || j + M >= n) continue;
      // Only worth interpolating next to a loud sample.
      double local = xj;
      for (int k = -2; k <= 3; ++k) {
        local = std::max(local, std::fabs(static_cast<double>(b[static_cast<size_t>(2 * (j + k) + ch)])));
      }
      if (local < 0.4) continue;
      for (int p = 1; p < kOver; ++p) {
        const double* h = &table[static_cast<size_t>((p - 1) * 2 * M)];
        double acc = 0;
        for (int m = 0; m < 2 * M; ++m) {
          acc += static_cast<double>(b[static_cast<size_t>(2 * (j - M + 1 + m) + ch)]) * h[m];
        }
        peak = std::max(peak, std::fabs(acc));
      }
    }
  }
  return peak;
}

// ---- loudness: BS.1770-4 K-weighting at 48 kHz, blocks of 400 ms -----------------------

struct KWeight {
  Biquad shelf, hp;
  KWeight() {
    shelf.b0 = 1.53512485958697;
    shelf.b1 = -2.69169618940638;
    shelf.b2 = 1.19839281085285;
    shelf.a1 = -1.69065929318241;
    shelf.a2 = 0.73248077421585;
    hp.b0 = 1.0;
    hp.b1 = -2.0;
    hp.b2 = 1.0;
    hp.a1 = -1.99004745483398;
    hp.a2 = 0.99007225036621;
  }
  double run(double x) { return hp.run(shelf.run(x)); }
};

// K-weighted, per-channel mean squares summed over channels (both channels weigh 1.0).
inline std::vector<double> kWeightedSquares(const Buf& b) {
  KWeight l, r;
  std::vector<double> sq(static_cast<size_t>(frames(b)));
  for (int64_t i = 0; i < frames(b); ++i) {
    const double yl = l.run(b[static_cast<size_t>(2 * i)]);
    const double yr = r.run(b[static_cast<size_t>(2 * i + 1)]);
    sq[static_cast<size_t>(i)] = yl * yl + yr * yr;
  }
  return sq;
}

// Momentary loudness of every 400 ms block (hop 100 ms), LUFS; blocks start at `from`.
struct Momentary {
  std::vector<double> lufs;
  std::vector<double> startMs;
};
inline Momentary momentary(const Buf& b) {
  const std::vector<double> sq = kWeightedSquares(b);
  const int64_t block = kRate * 4 / 10, hop = kRate / 10;
  Momentary m;
  for (int64_t s = 0; s + block <= static_cast<int64_t>(sq.size()); s += hop) {
    double sum = 0;
    for (int64_t i = s; i < s + block; ++i) sum += sq[static_cast<size_t>(i)];
    const double ms = sum / static_cast<double>(block);
    m.lufs.push_back(-0.691 + 10.0 * std::log10(std::max(ms, 1e-20)));
    m.startMs.push_back(static_cast<double>(s) * 1000.0 / kRate);
  }
  return m;
}

// Gated integrated loudness (absolute -70, relative -10 LU), LUFS.
inline double integratedLufs(const Buf& b) {
  const Momentary m = momentary(b);
  std::vector<double> ms;
  for (double l : m.lufs) {
    if (l > -70.0) ms.push_back(std::pow(10.0, (l + 0.691) / 10.0));
  }
  if (ms.empty()) return -70.0;
  double mean = 0;
  for (double v : ms) mean += v;
  mean /= static_cast<double>(ms.size());
  const double relGate = -0.691 + 10.0 * std::log10(mean) - 10.0;
  double sum = 0;
  int cnt = 0;
  for (double l : m.lufs) {
    if (l > -70.0 && l > relGate) {
      sum += std::pow(10.0, (l + 0.691) / 10.0);
      ++cnt;
    }
  }
  return cnt == 0 ? -70.0 : -0.691 + 10.0 * std::log10(sum / cnt);
}

// Scales `b` so its integrated loudness is `target` LUFS.
inline void normaliseLufs(Buf& b, double target) {
  scale(b, dbToLin(target - integratedLufs(b)));
}

// ---- 10-20 kHz bursts: short-time spectrum --------------------------------------------

inline void fft(std::vector<std::complex<double>>& a) {
  const size_t n = a.size();
  for (size_t i = 1, j = 0; i < n; ++i) {
    size_t bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j ^= bit;
    if (i < j) std::swap(a[i], a[j]);
  }
  for (size_t len = 2; len <= n; len <<= 1) {
    const double ang = -2 * kPi / static_cast<double>(len);
    const std::complex<double> wl(std::cos(ang), std::sin(ang));
    for (size_t i = 0; i < n; i += len) {
      std::complex<double> w(1);
      for (size_t k = 0; k < len / 2; ++k) {
        const std::complex<double> u = a[i + k], v = a[i + k + len / 2] * w;
        a[i + k] = u + v;
        a[i + k + len / 2] = u - v;
        w *= wl;
      }
    }
  }
}

// Highest 10-20 kHz level (dBFS, 256-point Hann, hop 5 ms) over [fromMs, toMs).
inline double maxHighBandDb(const Buf& b, double fromMs, double toMs) {
  const int N = 256, hop = 240;
  std::vector<double> win(N);
  double wsum = 0;
  for (int i = 0; i < N; ++i) {
    win[static_cast<size_t>(i)] = 0.5 - 0.5 * std::cos(2 * kPi * i / N);
    wsum += win[static_cast<size_t>(i)];
  }
  double worst = -200;
  const int64_t a = static_cast<int64_t>(msToFrames(fromMs)), z = std::min<int64_t>(frames(b), static_cast<int64_t>(msToFrames(toMs)));
  for (int64_t s = a; s + N <= z; s += hop) {
    std::vector<std::complex<double>> x(N);
    for (int i = 0; i < N; ++i) x[static_cast<size_t>(i)] = b[static_cast<size_t>(2 * (s + i))] * win[static_cast<size_t>(i)];
    fft(x);
    double e = 0;
    for (int k = static_cast<int>(10000.0 * N / kRate); k <= static_cast<int>(20000.0 * N / kRate); ++k) {
      const double amp = 2.0 * std::abs(x[static_cast<size_t>(k)]) / wsum;
      e += amp * amp;
    }
    worst = std::max(worst, 10.0 * std::log10(std::max(e, 1e-20)));
  }
  return worst;
}

// max |x[n] - 2 x[n-1] + x[n-2]| of channel 0 over [from, to) frames.
inline double maxSecondDifference(const Buf& b, int64_t from, int64_t to) {
  double m = 0;
  to = std::min(to, frames(b));
  for (int64_t i = std::max<int64_t>(2, from); i < to; ++i) {
    const double d = static_cast<double>(b[static_cast<size_t>(2 * i)]) - 2.0 * b[static_cast<size_t>(2 * (i - 1))] +
                     b[static_cast<size_t>(2 * (i - 2))];
    m = std::max(m, std::fabs(d));
  }
  return m;
}

}  // namespace tdsp
