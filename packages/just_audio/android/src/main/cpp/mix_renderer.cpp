#include "mix_renderer.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <vector>

#include "signalsmith-stretch/signalsmith-stretch.h"

namespace minemix {

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr int kBlock = 256;           // frames per internal block (5.3 ms at 48 kHz)
constexpr int kShelfSub = 16;         // shelf coefficients are re-derived this often
constexpr double kShelfHz = 200.0;    // low-shelf corner
constexpr int kTpHalfTaps = 16;       // true-peak interpolator: 2 * 16 taps per phase
constexpr int kTpPhases = 3;          // 4x oversampling: three interpolated points per sample
constexpr double kLimiterLookaheadMs = 1.5;
constexpr double kLimiterReleaseMs = 80.0;

inline int64_t msToFrames(double ms, double sr) {
  return static_cast<int64_t>(std::llround(ms * sr / 1000.0));
}

// ---- envelopes in the sample domain ----------------------------------------------------

struct CompiledEnv {
  std::vector<int64_t> fr;     // frame of each point, strictly increasing
  std::vector<double> val;
  std::vector<uint8_t> isExp;  // curve of the segment that ends at point i
  bool empty() const { return fr.empty(); }
};

// Points -> frames. A ramp between different values is never shorter than 5 ms: a point
// that would come sooner is pushed back (the planner never asks for it; this is the
// renderer's own guarantee that automation cannot click).
void compileEnv(const Envelope& e, double sr, CompiledEnv* out) {
  out->fr.clear();
  out->val.clear();
  out->isExp.clear();
  const int64_t minRamp = std::max<int64_t>(1, msToFrames(kMinRampMs, sr));
  for (size_t i = 0; i < e.pts.size(); ++i) {
    int64_t f = msToFrames(e.pts[i].tMs, sr);
    if (i > 0) {
      const bool changes = e.pts[i].value != e.pts[i - 1].value;
      f = std::max(f, out->fr.back() + (changes ? minRamp : 1));
    }
    out->fr.push_back(f);
    out->val.push_back(e.pts[i].value);
    out->isExp.push_back(e.pts[i].curve == Curve::kExp ? 1 : 0);
  }
}

// One value per sample, O(1): linear segments add a constant, exp segments multiply by one.
// Every segment is re-anchored at its exact start value, so error cannot build up.
class EnvCursor {
 public:
  void init(const CompiledEnv* env, double idle) {
    env_ = env;
    frame_ = 0;
    if (env_ == nullptr || env_->empty()) {
      hold(idle);
      return;
    }
    if (env_->fr[0] > 0) {
      v_ = env_->val[0];
      inc_ = 0;
      mul_ = 1;
      exp_ = false;
      segEnd_ = env_->fr[0];
      seg_ = -1;
    } else {
      enter(0);
    }
  }

  double next() {
    const double out = v_;
    ++frame_;
    if (frame_ >= segEnd_) {
      enter(seg_ + 1);
    } else if (exp_) {
      v_ *= mul_;
    } else {
      v_ += inc_;
    }
    return out;
  }

 private:
  void hold(double v) {
    v_ = v;
    inc_ = 0;
    mul_ = 1;
    exp_ = false;
    segEnd_ = std::numeric_limits<int64_t>::max();
    seg_ = std::numeric_limits<int64_t>::max() / 2;
  }

  void enter(int64_t s) {
    const int64_t n = static_cast<int64_t>(env_->fr.size());
    if (s >= n - 1) {
      hold(env_->val[static_cast<size_t>(n - 1)]);
      return;
    }
    seg_ = s;
    const size_t i = static_cast<size_t>(s);
    const int64_t len = env_->fr[i + 1] - env_->fr[i];
    v_ = env_->val[i];
    const double v1 = env_->val[i + 1];
    if (env_->isExp[i + 1] && v_ > 0 && v1 > 0) {
      exp_ = true;
      mul_ = std::pow(v1 / v_, 1.0 / static_cast<double>(len));
      inc_ = 0;
    } else {
      exp_ = false;
      inc_ = (v1 - v_) / static_cast<double>(len);
      mul_ = 1;
    }
    segEnd_ = env_->fr[i + 1];
  }

  const CompiledEnv* env_ = nullptr;
  int64_t frame_ = 0;
  int64_t seg_ = 0;
  int64_t segEnd_ = 0;
  double v_ = 0, inc_ = 0, mul_ = 1;
  bool exp_ = false;
};

// ---- the integral of the rate envelope: where in B each output frame comes from --------

class RateIntegral {
 public:
  void build(const Envelope& e, double sr) {
    f_.clear();
    v_.clear();
    cum_.clear();
    exp_.clear();
    unity_ = true;
    for (const EnvPoint& p : e.pts) {
      f_.push_back(p.tMs * sr / 1000.0);
      v_.push_back(p.value);
      exp_.push_back(p.curve == Curve::kExp ? 1 : 0);
      if (std::fabs(p.value - 1.0) > 1e-9) unity_ = false;
    }
    if (f_.empty()) return;
    cum_.assign(f_.size(), 0.0);
    cum_[0] = f_[0] * v_[0];
    for (size_t i = 1; i < f_.size(); ++i) cum_[i] = cum_[i - 1] + segmentIntegral(i, f_[i] - f_[i - 1]);
  }

  bool unity() const { return unity_; }

  // B source frames consumed after `outFrame` output frames (outFrame may be fractional).
  double sourceFrames(double x) const {
    if (x <= 0) return 0;
    if (f_.empty()) return x;
    if (x <= f_[0]) return x * v_[0];
    if (x >= f_.back()) return cum_.back() + v_.back() * (x - f_.back());
    const size_t i = static_cast<size_t>(std::upper_bound(f_.begin(), f_.end(), x) - f_.begin());
    return cum_[i - 1] + segmentIntegral(i, x - f_[i - 1]);
  }

 private:
  // Integral of the rate over the first `d` frames of the segment that ends at point i.
  double segmentIntegral(size_t i, double d) const {
    const double len = f_[i] - f_[i - 1];
    const double v0 = v_[i - 1];
    const double v1 = v_[i];
    if (exp_[i] && v0 > 0 && v1 > 0) {
      const double lnr = std::log(v1 / v0);
      if (std::fabs(lnr) < 1e-12) return v0 * d;
      return v0 * len / lnr * (std::exp(lnr * d / len) - 1.0);
    }
    return v0 * d + (v1 - v0) * d * d / (2.0 * len);
  }

  std::vector<double> f_, v_, cum_;
  std::vector<uint8_t> exp_;
  bool unity_ = true;
};

// ---- RBJ low shelf, stereo, coefficients interpolated between sub-blocks ----------------

struct Coef {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
};

Coef lowShelfCoef(double sr, double f0, double db) {
  const double A = std::pow(10.0, db / 40.0);
  const double w0 = 2.0 * kPi * f0 / sr;
  const double cw = std::cos(w0);
  const double sw = std::sin(w0);
  const double alpha = sw / 2.0 * std::sqrt(2.0);  // shelf slope S = 1 (monotonic)
  const double sq = 2.0 * std::sqrt(A) * alpha;
  const double b0 = A * ((A + 1) - (A - 1) * cw + sq);
  const double b1 = 2 * A * ((A - 1) - (A + 1) * cw);
  const double b2 = A * ((A + 1) - (A - 1) * cw - sq);
  const double a0 = (A + 1) + (A - 1) * cw + sq;
  const double a1 = -2 * ((A - 1) + (A + 1) * cw);
  const double a2 = (A + 1) + (A - 1) * cw - sq;
  Coef c;
  c.b0 = b0 / a0;
  c.b1 = b1 / a0;
  c.b2 = b2 / a0;
  c.a1 = a1 / a0;
  c.a2 = a2 / a0;
  return c;
}

class LowShelf {
 public:
  void prepare(double sr) {
    sr_ = sr;
    cur_ = Coef();
    lastDb_ = 0;
    started_ = false;
    for (double& z : z_) z = 0;
  }

  // `db[i]` is the shelf gain at sample i. Transposed direct form II in double.
  void process(float* l, float* r, const float* db, int n) {
    if (!started_) {
      cur_ = lowShelfCoef(sr_, kShelfHz, db[0]);
      lastDb_ = db[0];
      started_ = true;
    }
    int i = 0;
    while (i < n) {
      const int len = std::min(kShelfSub, n - i);
      const double target = db[i + len - 1];
      Coef t = cur_;
      if (target != lastDb_) {
        t = lowShelfCoef(sr_, kShelfHz, target);
        lastDb_ = target;
      }
      const double inv = 1.0 / len;
      const double d0 = (t.b0 - cur_.b0) * inv, d1 = (t.b1 - cur_.b1) * inv, d2 = (t.b2 - cur_.b2) * inv;
      const double e1 = (t.a1 - cur_.a1) * inv, e2 = (t.a2 - cur_.a2) * inv;
      Coef c = cur_;
      for (int k = 0; k < len; ++k) {
        c.b0 += d0; c.b1 += d1; c.b2 += d2; c.a1 += e1; c.a2 += e2;
        const double xl = l[i + k];
        const double yl = c.b0 * xl + z_[0];
        z_[0] = c.b1 * xl - c.a1 * yl + z_[1];
        z_[1] = c.b2 * xl - c.a2 * yl;
        l[i + k] = static_cast<float>(yl);
        const double xr = r[i + k];
        const double yr = c.b0 * xr + z_[2];
        z_[2] = c.b1 * xr - c.a1 * yr + z_[3];
        z_[3] = c.b2 * xr - c.a2 * yr;
        r[i + k] = static_cast<float>(yr);
      }
      cur_ = t;
      i += len;
    }
  }

 private:
  double sr_ = 48000;
  Coef cur_;
  double lastDb_ = 0;
  bool started_ = false;
  double z_[4] = {0, 0, 0, 0};
};

// ---- true-peak lookahead limiter -------------------------------------------------------
//
// Peak: for every sample interval the largest of the two end samples and three
// interpolated points (4x oversampling, 32-tap Kaiser-windowed sinc per phase), over both
// channels (linked, so the stereo image does not move). Gain: ceiling / peak where above.
// The required gain goes through a sliding minimum over the lookahead window and then a
// box average of the same length, which guarantees the smoothed gain is at or under every
// required gain in the window while ramping it in over the lookahead (no click). Release
// is exponential, never above the smoothed gain.

class TruePeakLimiter {
 public:
  void prepare(double sr, double ceilingDb, double lookaheadMs, double releaseMs) {
    ceil_ = std::pow(10.0, ceilingDb / 20.0);
    look_ = std::max(8, static_cast<int>(std::lround(lookaheadMs * sr / 1000.0)));
    delay_ = kTpHalfTaps + look_ - 1;
    relAlpha_ = 1.0 - std::exp(-1.0 / (releaseMs * 0.001 * sr));

    // Kaiser-windowed sinc, one row per interpolated phase.
    const double beta = 9.0;
    auto i0 = [](double x) {
      double sum = 1, term = 1;
      for (int k = 1; k < 40; ++k) {
        term *= (x / (2.0 * k)) * (x / (2.0 * k));
        sum += term;
      }
      return sum;
    };
    const double norm = i0(beta);
    for (int p = 0; p < kTpPhases; ++p) {
      const double frac = (p + 1) / 4.0;
      for (int m = 0; m < 2 * kTpHalfTaps; ++m) {
        const double u = (m - kTpHalfTaps + 1) - frac;
        const double w = i0(beta * std::sqrt(std::max(0.0, 1.0 - (u / kTpHalfTaps) * (u / kTpHalfTaps)))) / norm;
        const double s = std::fabs(u) < 1e-12 ? 1.0 : std::sin(kPi * u) / (kPi * u);
        h_[p][m] = static_cast<float>(s * w);
      }
    }

    for (int c = 0; c < 2; ++c) {
      hist_[c].assign(static_cast<size_t>(2 * kTpHalfTaps - 1 + kBlock), 0.0f);
      dly_[c].assign(static_cast<size_t>(delay_), 0.0f);
    }
    dqVal_.assign(static_cast<size_t>(look_ + 2), 1.0f);
    dqIdx_.assign(static_cast<size_t>(look_ + 2), 0);
    dqHead_ = dqCount_ = 0;
    box_.assign(static_cast<size_t>(look_), 1.0f);
    boxSum_ = look_;
    boxPos_ = 0;
    dlyPos_ = 0;
    index_ = 0;
    release_ = 1.0;
    minGain_ = 1.0;
    prevReq_ = 1.0f;
  }

  int latency() const { return delay_; }
  double lowestGain() const { return minGain_; }

  // n <= kBlock. In and out may alias.
  void process(const float* inL, const float* inR, float* outL, float* outR, int n) {
    const int carry = 2 * kTpHalfTaps - 1;
    float* hl = hist_[0].data();
    float* hr = hist_[1].data();
    std::memcpy(hl + carry, inL, sizeof(float) * static_cast<size_t>(n));
    std::memcpy(hr + carry, inR, sizeof(float) * static_cast<size_t>(n));
    const int dcap = static_cast<int>(dqVal_.size());

    for (int i = 0; i < n; ++i) {
      // Peak of the interval between x[j] and x[j+1], j = newest - 16.
      const float* wl = hl + i;
      const float* wr = hr + i;
      float peak = std::max(std::fabs(wl[kTpHalfTaps - 1]), std::fabs(wr[kTpHalfTaps - 1]));
      peak = std::max(peak, std::max(std::fabs(wl[kTpHalfTaps]), std::fabs(wr[kTpHalfTaps])));
      // Interpolation only matters near the ceiling; a sinc interpolant of a signal whose
      // 32 neighbours are all under 0.35 of it cannot reach it (sum |h| < 2.9).
      float local = 0;
      for (int m = 0; m < 2 * kTpHalfTaps; ++m) {
        local = std::max(local, std::max(std::fabs(wl[m]), std::fabs(wr[m])));
      }
      if (local * 2.9f > static_cast<float>(ceil_)) {
        for (int p = 0; p < kTpPhases; ++p) {
          const float* h = h_[p];
          float accL = 0, accR = 0;
          for (int m = 0; m < 2 * kTpHalfTaps; ++m) {
            accL += wl[m] * h[m];
            accR += wr[m] * h[m];
          }
          peak = std::max(peak, std::max(std::fabs(accL), std::fabs(accR)));
        }
      }
      const float intervalReq = peak > ceil_ ? static_cast<float>(ceil_ / peak) : 1.0f;
      // A sample's gain must respect both intervals it ends.
      const float req = std::min(intervalReq, prevReq_);
      prevReq_ = intervalReq;

      // Sliding minimum over the last `look_` required gains.
      while (dqCount_ > 0) {
        const int back = (dqHead_ + dqCount_ - 1) % dcap;
        if (dqVal_[static_cast<size_t>(back)] >= req) --dqCount_;
        else break;
      }
      const int slot = (dqHead_ + dqCount_) % dcap;
      dqVal_[static_cast<size_t>(slot)] = req;
      dqIdx_[static_cast<size_t>(slot)] = index_;
      ++dqCount_;
      while (dqIdx_[static_cast<size_t>(dqHead_)] <= index_ - look_) {
        dqHead_ = (dqHead_ + 1) % dcap;
        --dqCount_;
      }
      const float lowest = dqVal_[static_cast<size_t>(dqHead_)];

      // Box average of the last `look_` minima = the attack ramp.
      boxSum_ += static_cast<double>(lowest) - box_[static_cast<size_t>(boxPos_)];
      box_[static_cast<size_t>(boxPos_)] = lowest;
      boxPos_ = (boxPos_ + 1) % look_;
      double smooth = boxSum_ / look_;
      if (smooth > 1.0) smooth = 1.0;

      // Release.
      release_ = std::min(smooth, release_ + (1.0 - release_) * relAlpha_);
      if (1.0 - release_ < 1e-9) release_ = 1.0;
      if (release_ < minGain_) minGain_ = release_;

      // Delayed audio times the gain.
      const float dl = dly_[0][static_cast<size_t>(dlyPos_)];
      const float dr = dly_[1][static_cast<size_t>(dlyPos_)];
      dly_[0][static_cast<size_t>(dlyPos_)] = inL[i];
      dly_[1][static_cast<size_t>(dlyPos_)] = inR[i];
      dlyPos_ = (dlyPos_ + 1) % delay_;
      outL[i] = static_cast<float>(dl * release_);
      outR[i] = static_cast<float>(dr * release_);
      ++index_;
    }

    // Keep the last carry samples for the next block.
    std::memmove(hl, hl + n, sizeof(float) * static_cast<size_t>(carry));
    std::memmove(hr, hr + n, sizeof(float) * static_cast<size_t>(carry));
  }

 private:
  double ceil_ = 0.89;
  int look_ = 72;
  int delay_ = 87;
  double relAlpha_ = 0.0003;
  float h_[kTpPhases][2 * kTpHalfTaps] = {};
  std::vector<float> hist_[2];
  std::vector<float> dly_[2];
  std::vector<float> dqVal_;
  std::vector<int64_t> dqIdx_;
  int dqHead_ = 0, dqCount_ = 0;
  std::vector<float> box_;
  double boxSum_ = 0;
  int boxPos_ = 0;
  int dlyPos_ = 0;
  int64_t index_ = 0;
  double release_ = 1.0;
  double minGain_ = 1.0;
  float prevReq_ = 1.0f;
};

// Planar view over the B region for Signalsmith: view[channel][frame].
struct PlanarIn {
  const float* ch[2];
  const float* operator[](int c) const { return ch[c]; }
};
struct PlanarOut {
  float* ch[2];
  float* operator[](int c) const { return ch[c]; }
};

}  // namespace

// ---- MixRenderer::Impl ------------------------------------------------------------------

struct MixRenderer::Impl {
  bool prepared = false;
  RenderOptions opt;
  double sr = 48000;

  int64_t mixFrames = 0;
  double resumeMs = 0;
  bool bExhausted = false;
  int64_t pos = 0;  // input frames processed

  // envelopes
  CompiledEnv cOutGain, cInGain, cOutLow, cInLow;
  EnvCursor curOutGain, curInGain, curOutLow, curInLow;
  bool hasLow = false;
  double levelLin = 1.0;

  // B source, planar, zero padded
  std::vector<float> srcL, srcR;
  int64_t srcFrames = 0;
  std::vector<float> zeros;

  // stretch
  RateIntegral rate;
  bool stretchOn = false;
  signalsmith::stretch::SignalsmithStretch<float> stretch{1};
  int lIn = 0, lOut = 0;
  int64_t consumed = 0;

  // per-block scratch (preallocated)
  std::vector<float> aL, aR, bL, bR, mL, mR;
  std::vector<float> gOut, gIn, dbOut, dbIn;

  LowShelf shelfOut, shelfIn;
  TruePeakLimiter limiter;
  uint32_t rng = 0x9E3779B9u;

  int64_t consumedAt(int64_t m) const {
    return static_cast<int64_t>(std::llround(rate.sourceFrames(static_cast<double>(m + lOut)))) + lIn;
  }

  void processChunk(const float* a, float* out, int n) {
    const size_t un = static_cast<size_t>(n);
    // A, deinterleaved.
    if (a != nullptr) {
      // A non-finite sample (a corrupt decode) would poison the shelf filters for good:
      // it becomes silence here.
      for (int i = 0; i < n; ++i) {
        const float l = a[2 * i], r = a[2 * i + 1];
        aL[static_cast<size_t>(i)] = std::isfinite(l) ? l : 0.0f;
        aR[static_cast<size_t>(i)] = std::isfinite(r) ? r : 0.0f;
      }
    } else {
      std::fill(aL.begin(), aL.begin() + static_cast<std::ptrdiff_t>(un), 0.0f);
      std::fill(aR.begin(), aR.begin() + static_cast<std::ptrdiff_t>(un), 0.0f);
    }

    // B, stretched or straight.
    if (stretchOn) {
      const int64_t c0 = consumed;
      const int64_t c1 = std::max(c0, consumedAt(pos + n));
      const int inN = static_cast<int>(c1 - c0);
      PlanarIn in;
      if (c1 <= srcFrames) {
        in.ch[0] = srcL.data() + c0;
        in.ch[1] = srcR.data() + c0;
      } else {
        bExhausted = true;
        in.ch[0] = in.ch[1] = zeros.data();
      }
      PlanarOut o{{bL.data(), bR.data()}};
      stretch.process(in, inN, o, n);
      consumed = c1;
      if (c0 - lIn > static_cast<int64_t>(bFramesOriginal)) bExhausted = true;
    } else {
      for (int i = 0; i < n; ++i) {
        const int64_t s = pos + i;
        if (s < srcFrames) {
          bL[static_cast<size_t>(i)] = srcL[static_cast<size_t>(s)];
          bR[static_cast<size_t>(i)] = srcR[static_cast<size_t>(s)];
        } else {
          bL[static_cast<size_t>(i)] = bR[static_cast<size_t>(i)] = 0.0f;
          bExhausted = true;
        }
      }
      if (pos + n > static_cast<int64_t>(bFramesOriginal)) bExhausted = true;
    }

    // Envelopes, per sample.
    for (int i = 0; i < n; ++i) {
      const size_t k = static_cast<size_t>(i);
      gOut[k] = static_cast<float>(curOutGain.next());
      gIn[k] = static_cast<float>(curInGain.next() * levelLin);
      if (hasLow) {
        dbOut[k] = static_cast<float>(curOutLow.next());
        dbIn[k] = static_cast<float>(curInLow.next());
      }
    }
    for (int i = 0; i < n; ++i) {
      const size_t k = static_cast<size_t>(i);
      aL[k] *= gOut[k];
      aR[k] *= gOut[k];
      bL[k] *= gIn[k];
      bR[k] *= gIn[k];
    }
    if (hasLow) {
      shelfOut.process(aL.data(), aR.data(), dbOut.data(), n);
      shelfIn.process(bL.data(), bR.data(), dbIn.data(), n);
    }
    for (int i = 0; i < n; ++i) {
      const size_t k = static_cast<size_t>(i);
      mL[k] = aL[k] + bL[k];
      mR[k] = aR[k] + bR[k];
    }

    limiter.process(mL.data(), mR.data(), mL.data(), mR.data(), n);

    for (int i = 0; i < n; ++i) {
      float l = mL[static_cast<size_t>(i)];
      float r = mR[static_cast<size_t>(i)];
      if (opt.pcm16Dither) {
        l += dither();
        r += dither();
      }
      out[2 * i] = l;
      out[2 * i + 1] = r;
    }
    pos += n;
  }

  // TPDF, +-1 LSB of 16 bit.
  float dither() {
    auto next = [this]() {
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      return rng;
    };
    const double u1 = next() * (1.0 / 4294967296.0);
    const double u2 = next() * (1.0 / 4294967296.0);
    return static_cast<float>((u1 + u2 - 1.0) * (1.0 / 32768.0));
  }

  int64_t bFramesOriginal = 0;
};

MixRenderer::MixRenderer() : impl_(new Impl()) {}
MixRenderer::~MixRenderer() = default;

bool MixRenderer::prepare(const MixPlanData& plan, const float* b, int64_t bFrames,
                          const RenderOptions& options, std::string* error) {
  std::string scratch;
  std::string& err = error != nullptr ? *error : scratch;
  Impl& m = *impl_;
  m.prepared = false;
  if (!validatePlan(plan, &err)) return false;
  if (options.sampleRate < 8000 || options.sampleRate > 192000) {
    err = "render: sample rate outside 8000..192000";
    return false;
  }
  if (!plan.outLpHz.empty() || !plan.outHpHz.empty() || !plan.inHpHz.empty()) {
    err = "render: LP/HP filter envelopes need the P3 renderer";
    return false;
  }
  if (bFrames < 0 || (bFrames > 0 && b == nullptr)) {
    err = "render: bad B region";
    return false;
  }

  m.opt = options;
  m.sr = options.sampleRate;
  m.pos = 0;
  m.rng = 0x9E3779B9u;
  m.bExhausted = false;
  m.bFramesOriginal = bFrames;

  m.mixFrames = msToFrames(planMixMs(plan), m.sr);
  m.rate.build(plan.inRate, m.sr);
  m.stretchOn = !m.rate.unity();
  m.levelLin = std::pow(10.0, plan.levelDb / 20.0);

  compileEnv(plan.outGain, m.sr, &m.cOutGain);
  compileEnv(plan.inGain, m.sr, &m.cInGain);
  compileEnv(plan.outLowDb, m.sr, &m.cOutLow);
  compileEnv(plan.inLowDb, m.sr, &m.cInLow);
  m.hasLow = !m.cOutLow.empty() || !m.cInLow.empty();
  m.curOutGain.init(&m.cOutGain, 1.0);
  m.curInGain.init(&m.cInGain, 0.0);
  m.curOutLow.init(&m.cOutLow, 0.0);
  m.curInLow.init(&m.cInLow, 0.0);

  // Scratch and limiter.
  const size_t blk = static_cast<size_t>(kBlock);
  for (std::vector<float>* v : {&m.aL, &m.aR, &m.bL, &m.bR, &m.mL, &m.mR, &m.gOut, &m.gIn, &m.dbOut, &m.dbIn}) {
    v->assign(blk, 0.0f);
  }
  m.shelfOut.prepare(m.sr);
  m.shelfIn.prepare(m.sr);
  m.limiter.prepare(m.sr, plan.limiterCeilingDb - options.limiterMarginDb, kLimiterLookaheadMs,
                    kLimiterReleaseMs);

  // Stretcher: its latencies decide how much source it reads ahead.
  m.lIn = 0;
  m.lOut = 0;
  if (m.stretchOn) {
    const int block = std::max(64, static_cast<int>(options.stretchBlockMs * m.sr / 1000.0));
    const int interval = std::max(16, static_cast<int>(options.stretchIntervalMs * m.sr / 1000.0));
    m.stretch.configure(2, block, interval, options.stretchSplitComputation);
    m.stretch.reset();
    m.lIn = m.stretch.inputLatency();
    m.lOut = m.stretch.outputLatency();
  }

  // B source, planar and padded far enough that no read can leave the buffer within the mix
  // plus the limiter's tail; reads beyond that fall back to a zero buffer.
  const int64_t horizon = m.mixFrames + m.limiter.latency() + 8 * kBlock;
  const int64_t need = m.consumedAt(horizon) + 2 * kBlock + 64;
  m.srcFrames = std::max<int64_t>(bFrames, need);
  m.srcL.assign(static_cast<size_t>(m.srcFrames), 0.0f);
  m.srcR.assign(static_cast<size_t>(m.srcFrames), 0.0f);
  for (int64_t i = 0; i < bFrames; ++i) {
    const float l = b[2 * i], r = b[2 * i + 1];
    m.srcL[static_cast<size_t>(i)] = std::isfinite(l) ? l : 0.0f;
    m.srcR[static_cast<size_t>(i)] = std::isfinite(r) ? r : 0.0f;
  }
  m.zeros.assign(static_cast<size_t>(4 * kBlock + 16), 0.0f);

  m.resumeMs = plan.cueMs + m.rate.sourceFrames(static_cast<double>(m.mixFrames)) * 1000.0 / m.sr;

  if (m.stretchOn) {
    // Pre-roll so the first output sample is B at cueMs: the stretcher is handed
    // inputLatency + rate * outputLatency frames and thereby primed.
    m.consumed = m.consumedAt(0);
    PlanarIn in{{m.srcL.data(), m.srcR.data()}};
    m.stretch.outputSeek(in, static_cast<int>(m.consumed));
  } else {
    m.consumed = 0;
  }

  m.prepared = true;
  return true;
}

int64_t MixRenderer::mixFrames() const { return impl_->mixFrames; }
int MixRenderer::latencyFrames() const { return impl_->limiter.latency(); }
double MixRenderer::resumeMs() const { return impl_->resumeMs; }
bool MixRenderer::bExhausted() const { return impl_->bExhausted; }
double MixRenderer::lowestLimiterGain() const { return impl_->limiter.lowestGain(); }
int64_t MixRenderer::framesProcessed() const { return impl_->pos; }

void MixRenderer::process(const float* a, float* out, int frames) {
  Impl& m = *impl_;
  if (!m.prepared) {
    if (out != nullptr) std::memset(out, 0, sizeof(float) * 2 * static_cast<size_t>(std::max(0, frames)));
    return;
  }
  int done = 0;
  while (done < frames) {
    const int n = std::min(kBlock, frames - done);
    m.processChunk(a != nullptr ? a + 2 * static_cast<size_t>(done) : nullptr,
                   out + 2 * static_cast<size_t>(done), n);
    done += n;
  }
}

int64_t renderMix(const MixPlanData& plan, const float* a, int64_t aFrames, const float* b,
                  int64_t bFrames, const RenderOptions& options, float* out,
                  int64_t outCapacityFrames, RenderStats* stats, std::string* error) {
  MixRenderer r;
  if (!r.prepare(plan, b, bFrames, options, error)) return -1;
  const int64_t mix = r.mixFrames();
  if (mix > outCapacityFrames) {
    if (error != nullptr) *error = "render: output buffer too small for the mix";
    return -1;
  }
  const int64_t lat = r.latencyFrames();
  std::vector<float> chunkA(static_cast<size_t>(2 * kBlock), 0.0f);
  std::vector<float> chunkOut(static_cast<size_t>(2 * kBlock), 0.0f);
  int64_t fed = 0;
  int64_t written = 0;
  while (written < mix) {
    const int n = static_cast<int>(std::min<int64_t>(kBlock, mix + lat - fed));
    if (n <= 0) break;
    for (int i = 0; i < n; ++i) {
      const int64_t f = fed + i;
      chunkA[static_cast<size_t>(2 * i)] = (a != nullptr && f < aFrames) ? a[2 * f] : 0.0f;
      chunkA[static_cast<size_t>(2 * i + 1)] = (a != nullptr && f < aFrames) ? a[2 * f + 1] : 0.0f;
    }
    r.process(chunkA.data(), chunkOut.data(), n);
    for (int i = 0; i < n; ++i) {
      const int64_t f = fed + i;
      if (f >= lat && written < mix) {
        out[2 * written] = chunkOut[static_cast<size_t>(2 * i)];
        out[2 * written + 1] = chunkOut[static_cast<size_t>(2 * i + 1)];
        ++written;
      }
    }
    fed += n;
  }
  if (stats != nullptr) {
    stats->mixFrames = mix;
    stats->resumeMs = r.resumeMs();
    stats->latencyFrames = r.latencyFrames();
    stats->lowestLimiterGain = r.lowestLimiterGain();
    stats->bExhausted = r.bExhausted();
  }
  return written;
}

}  // namespace minemix
