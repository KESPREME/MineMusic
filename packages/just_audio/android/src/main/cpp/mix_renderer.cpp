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
constexpr double kMidHz = 1000.0;     // mid peak, Q 0.5: about 250 Hz to 3.5 kHz
constexpr double kMidQ = 0.5;
constexpr double kHighHz = 3500.0;    // high-shelf corner
constexpr double kEchoHpHz = 500.0;   // in the echo loop: each repeat gets thinner
constexpr double kEchoLpHz = 5000.0;
constexpr double kEchoFadeMs = 50.0;  // the wet is faded to 0 at the mix end
constexpr double kSeamMs = 20.0;      // dry -> stretched crossfade at the takeover (variable outRate)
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

// ---- RBJ EQ band (low shelf, peak, high shelf), stereo, coefficients interpolated ------

struct Coef {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
};

enum class EqKind { kLowShelf, kPeak, kHighShelf };

Coef eqCoef(EqKind kind, double sr, double f0, double db) {
  const double A = std::pow(10.0, db / 40.0);
  const double w0 = 2.0 * kPi * f0 / sr;
  const double cw = std::cos(w0);
  const double sw = std::sin(w0);
  double b0, b1, b2, a0, a1, a2;
  if (kind == EqKind::kPeak) {
    const double alpha = sw / (2.0 * kMidQ);
    b0 = 1 + alpha * A;
    b1 = -2 * cw;
    b2 = 1 - alpha * A;
    a0 = 1 + alpha / A;
    a1 = -2 * cw;
    a2 = 1 - alpha / A;
  } else {
    const double alpha = sw / 2.0 * std::sqrt(2.0);  // shelf slope S = 1 (monotonic)
    const double sq = 2.0 * std::sqrt(A) * alpha;
    if (kind == EqKind::kLowShelf) {
      b0 = A * ((A + 1) - (A - 1) * cw + sq);
      b1 = 2 * A * ((A - 1) - (A + 1) * cw);
      b2 = A * ((A + 1) - (A - 1) * cw - sq);
      a0 = (A + 1) + (A - 1) * cw + sq;
      a1 = -2 * ((A - 1) + (A + 1) * cw);
      a2 = (A + 1) + (A - 1) * cw - sq;
    } else {
      b0 = A * ((A + 1) + (A - 1) * cw + sq);
      b1 = -2 * A * ((A - 1) + (A + 1) * cw);
      b2 = A * ((A + 1) + (A - 1) * cw - sq);
      a0 = (A + 1) - (A - 1) * cw + sq;
      a1 = 2 * ((A - 1) - (A + 1) * cw);
      a2 = (A + 1) - (A - 1) * cw - sq;
    }
  }
  Coef c;
  c.b0 = b0 / a0;
  c.b1 = b1 / a0;
  c.b2 = b2 / a0;
  c.a1 = a1 / a0;
  c.a2 = a2 / a0;
  return c;
}

class EqBand {
 public:
  void prepare(double sr, EqKind kind, double f0) {
    sr_ = sr;
    kind_ = kind;
    f0_ = f0;
    cur_ = Coef();
    lastDb_ = 0;
    started_ = false;
    for (double& z : z_) z = 0;
  }

  // `db[i]` is the band's gain at sample i. Transposed direct form II in double.
  void process(float* l, float* r, const float* db, int n) {
    if (!started_) {
      cur_ = eqCoef(kind_, sr_, f0_, db[0]);
      lastDb_ = db[0];
      started_ = true;
    }
    int i = 0;
    while (i < n) {
      const int len = std::min(kShelfSub, n - i);
      const double target = db[i + len - 1];
      Coef t = cur_;
      if (target != lastDb_) {
        t = eqCoef(kind_, sr_, f0_, target);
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
  EqKind kind_ = EqKind::kLowShelf;
  double f0_ = kShelfHz;
  Coef cur_;
  double lastDb_ = 0;
  bool started_ = false;
  double z_[4] = {0, 0, 0, 0};
};

// ---- 4th-order Butterworth low-/high-pass, cutoff automated per sample -----------------
//
// Two RBJ biquads in series (Q 0.5412 and 1.3066: the Butterworth pole pairs), 24 dB/octave.
// Like the shelf, the coefficients are re-derived every kShelfSub samples and interpolated in
// between (the stability triangle is convex, so interpolating two stable sections stays
// stable); transposed direct form II in double. Used for the F blend's sweeps; when its
// envelope is empty the filter is not run at all.

enum class PassKind { kLow, kHigh };

Coef passCoef(PassKind kind, double sr, double f0, double q) {
  const double w0 = 2.0 * kPi * std::min(std::max(f0, 10.0), 0.45 * sr) / sr;
  const double cw = std::cos(w0);
  const double alpha = std::sin(w0) / (2.0 * q);
  const double a0 = 1.0 + alpha;
  Coef c;
  if (kind == PassKind::kLow) {
    c.b0 = (1.0 - cw) / 2.0 / a0;
    c.b1 = (1.0 - cw) / a0;
    c.b2 = c.b0;
  } else {
    c.b0 = (1.0 + cw) / 2.0 / a0;
    c.b1 = -(1.0 + cw) / a0;
    c.b2 = c.b0;
  }
  c.a1 = -2.0 * cw / a0;
  c.a2 = (1.0 - alpha) / a0;
  return c;
}

class ButterPass {
 public:
  void prepare(double sr, PassKind kind) {
    sr_ = sr;
    kind_ = kind;
    started_ = false;
    for (double& z : z_) z = 0;
  }

  // `hz[i]` is the cutoff at sample i.
  void process(float* l, float* r, const float* hz, int n) {
    static const double kQ[2] = {0.5411961, 1.3065630};
    if (!started_) {
      for (int s = 0; s < 2; ++s) cur_[s] = passCoef(kind_, sr_, hz[0], kQ[s]);
      started_ = true;
      // The song is already running when the mix takes over: start each section as if its input
      // had been this first sample forever (the steady state of a constant), so the filter does
      // not answer a step from silence with a click.
      double xl = l[0], xr = r[0];
      for (int s = 0; s < 2; ++s) {
        const Coef& q = cur_[s];
        const double dc = (q.b0 + q.b1 + q.b2) / (1.0 + q.a1 + q.a2);
        double* z = z_ + 4 * s;
        z[0] = (dc - q.b0) * xl;
        z[1] = q.b2 * xl - q.a2 * dc * xl;
        z[2] = (dc - q.b0) * xr;
        z[3] = q.b2 * xr - q.a2 * dc * xr;
        xl *= dc;
        xr *= dc;
      }
    }
    int i = 0;
    while (i < n) {
      const int len = std::min(kShelfSub, n - i);
      const double target = hz[i + len - 1];
      Coef t[2];
      for (int s = 0; s < 2; ++s) t[s] = passCoef(kind_, sr_, target, kQ[s]);
      const double inv = 1.0 / len;
      Coef d[2], c[2];
      for (int s = 0; s < 2; ++s) {
        d[s].b0 = (t[s].b0 - cur_[s].b0) * inv;
        d[s].b1 = (t[s].b1 - cur_[s].b1) * inv;
        d[s].b2 = (t[s].b2 - cur_[s].b2) * inv;
        d[s].a1 = (t[s].a1 - cur_[s].a1) * inv;
        d[s].a2 = (t[s].a2 - cur_[s].a2) * inv;
        c[s] = cur_[s];
      }
      for (int k = 0; k < len; ++k) {
        double xl = l[i + k], xr = r[i + k];
        for (int s = 0; s < 2; ++s) {
          Coef& q = c[s];
          q.b0 += d[s].b0; q.b1 += d[s].b1; q.b2 += d[s].b2; q.a1 += d[s].a1; q.a2 += d[s].a2;
          double* z = z_ + 4 * s;
          const double yl = q.b0 * xl + z[0];
          z[0] = q.b1 * xl - q.a1 * yl + z[1];
          z[1] = q.b2 * xl - q.a2 * yl;
          const double yr = q.b0 * xr + z[2];
          z[2] = q.b1 * xr - q.a1 * yr + z[3];
          z[3] = q.b2 * xr - q.a2 * yr;
          xl = yl;
          xr = yr;
        }
        l[i + k] = static_cast<float>(xl);
        r[i + k] = static_cast<float>(xr);
      }
      for (int s = 0; s < 2; ++s) cur_[s] = t[s];
      i += len;
    }
  }

 private:
  double sr_ = 48000;
  PassKind kind_ = PassKind::kLow;
  Coef cur_[2];
  bool started_ = false;
  double z_[8] = {0, 0, 0, 0, 0, 0, 0, 0};
};

// ---- loudness makeup for the filtered blend ----------------------------------------------
//
// Taking the top off one song, the bottom off the other and swapping their bass removes power
// while the gains stay equal-power, so the mix would dip by a LU or more in the middle of the
// overlap. For a plan with filter envelopes the renderer therefore estimates the share of a
// song's K-weighted power that each chain keeps, for a programme-like spectrum (white noise
// through a one-pole low-pass at 800 Hz and a one-pole high-pass at 50 Hz: flat to 800 Hz, then
// -6 dB per octave, roughly the long-term spectrum of popular music), and lifts both songs by one
// factor so the mix keeps the power the unfiltered gains would have given. The factor is never
// below 1 and never above +4 dB. It is a model of a typical song, not a measurement of these two:
// a bass-heavy pair dips more than it predicts, a thin one less.
class FilterMakeup {
 public:
  static constexpr int kN = 48;
  static constexpr double kModelRate = 48000.0;  // the K-weighting coefficients below are for 48 kHz

  FilterMakeup() {
    double sum = 0;
    for (int i = 0; i < kN; ++i) {
      f_[i] = 25.0 * std::pow(18000.0 / 25.0, static_cast<double>(i) / (kN - 1));
      const double lp = 1.0 / (1.0 + (f_[i] / 800.0) * (f_[i] / 800.0));
      const double hp = (f_[i] / 50.0) * (f_[i] / 50.0) / (1.0 + (f_[i] / 50.0) * (f_[i] / 50.0));
      const double w = 2.0 * kPi * f_[i] / kModelRate;
      const double k = biquadPower(1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241,
                                   0.73248077421585, w) *
                       biquadPower(1.0, -2.0, 1.0, -1.99004745483398, 0.99007225036621, w);
      w_[i] = lp * hp * k * f_[i];  // a log-spaced grid: the bandwidth of a point grows with f
      sum += w_[i];
    }
    for (double& w : w_) w /= sum;
  }

  // The share of the programme's power a chain keeps: a 4th-order low-pass at lpHz (<= 0: none),
  // a 4th-order high-pass at hpHz (<= 0: none), the 200 Hz low shelf at lowDb, the mid peak at
  // midDb and the high shelf at highDb.
  double kept(double lpHz, double hpHz, double lowDb, double midDb = 0, double highDb = 0) const {
    double total = 0;
    const bool shelf = std::fabs(lowDb) > 0.01;
    const bool mid = std::fabs(midDb) > 0.01, high = std::fabs(highDb) > 0.01;
    const double a = std::pow(10.0, lowDb / 40.0);
    const Coef m = mid ? eqCoef(EqKind::kPeak, kModelRate, kMidHz, midDb) : Coef();
    const Coef t = high ? eqCoef(EqKind::kHighShelf, kModelRate, kHighHz, highDb) : Coef();
    for (int i = 0; i < kN; ++i) {
      const double f = f_[i];
      double h = 1.0;
      if (lpHz > 0) {
        const double x = f / lpHz, x2 = x * x, x4 = x2 * x2;
        h *= 1.0 / (1.0 + x4 * x4);
      }
      if (hpHz > 0) {
        const double x = f / hpHz, x2 = x * x, x4 = x2 * x2, x8 = x4 * x4;
        h *= x8 / (1.0 + x8);
      }
      if (shelf) h *= shelfPower(f, a);
      const double w = 2.0 * kPi * f / kModelRate;
      if (mid) h *= biquadPower(m.b0, m.b1, m.b2, m.a1, m.a2, w);
      if (high) h *= biquadPower(t.b0, t.b1, t.b2, t.a1, t.a2, w);
      total += w_[i] * h;
    }
    return total;
  }

  // The lift (>= 1, <= +4 dB) that keeps the mix's power at gOut^2 + gIn^2.
  double lift(double gOut, double gIn, double lpOut, double hpOut, double lowOutDb, double hpIn,
              double lowInDb) const {
    const double want = gOut * gOut + gIn * gIn;
    const double got = gOut * gOut * kept(lpOut, hpOut, lowOutDb) + gIn * gIn * kept(0.0, hpIn, lowInDb);
    if (want < 1e-9 || got < 1e-12) return 1.0;
    return std::min(1.5849, std::max(1.0, std::sqrt(want / got)));
  }

  // The v4 rule: the factor (-4..+4 dB) that puts the sum's modelled power `got` at one song's (1).
  static double hold(double got) {
    if (got < 1e-9 || std::fabs(got - 1.0) < 1e-5) return 1.0;  // exactly 1 for one song as recorded
    return std::min(1.5849, std::max(1.0 / 1.5849, std::sqrt(1.0 / got)));
  }

 private:
  static double biquadPower(double b0, double b1, double b2, double a1, double a2, double w) {
    const double c1 = std::cos(w), s1 = std::sin(w), c2 = std::cos(2 * w), s2 = std::sin(2 * w);
    const double nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2);
    const double dr = 1.0 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2);
    return (nr * nr + ni * ni) / std::max(1e-30, dr * dr + di * di);
  }

  // |H|^2 of the RBJ low shelf (slope 1, corner kShelfHz) of linear amplitude A = 10^(dB/40).
  static double shelfPower(double f, double a) {
    const double wn = std::tan(kPi * f / kModelRate) / std::tan(kPi * kShelfHz / kModelRate);
    const double b = std::sqrt(a) * std::sqrt(2.0) * wn;
    const double nr = a * (a - wn * wn), ni = a * b;
    const double dr = 1.0 - a * wn * wn, di = b;
    return (nr * nr + ni * ni) / std::max(1e-30, dr * dr + di * di);
  }

  double f_[kN] = {};
  double w_[kN] = {};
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

// ---- the echo ------------------------------------------------------------------------------
//
// A stereo feedback delay. The high-pass and low-pass sit inside the loop, before both the output
// and the feedback, so the first repeat is already thinner and each one more so, and no DC can
// circulate (and with feedback <= 0.9 and filters that never gain, it always dies away).

class Echo {
 public:
  void prepare(double sr, double ms, double feedback) {
    const size_t len = static_cast<size_t>(std::max<int64_t>(1, msToFrames(ms, sr)));
    for (std::vector<float>& d : line_) d.assign(len, 0.0f);
    pos_ = 0;
    fb_ = feedback;
    const double q = std::sqrt(0.5);
    c_[0] = passCoef(PassKind::kHigh, sr, kEchoHpHz, q);
    c_[1] = passCoef(PassKind::kLow, sr, kEchoLpHz, q);
    for (double& z : z_) z = 0;
  }

  // `l`/`r` hold the send on the way in and the repeats on the way out.
  void process(float* l, float* r, int n) {
    for (int i = 0; i < n; ++i) {
      float* io[2] = {l + i, r + i};
      for (int ch = 0; ch < 2; ++ch) {
        double y = line_[ch][pos_];
        for (int s = 0; s < 2; ++s) {
          const Coef& c = c_[s];
          double* z = z_ + 4 * ch + 2 * s;
          const double out = c.b0 * y + z[0];
          z[0] = c.b1 * y - c.a1 * out + z[1];
          z[1] = c.b2 * y - c.a2 * out;
          y = out;
        }
        const float next = static_cast<float>(*io[ch] + fb_ * y);
        line_[ch][pos_] = std::fabs(next) < 1e-15f ? 0.0f : next;  // no denormals in a dying tail
        *io[ch] = static_cast<float>(y);
      }
      if (++pos_ == line_[0].size()) pos_ = 0;
    }
  }

 private:
  std::vector<float> line_[2];
  size_t pos_ = 0;
  double fb_ = 0;
  Coef c_[2];
  double z_[8] = {};
};

// Planar view over a power-of-two ring of A frames, from `start`, for Signalsmith.
struct RingChannel {
  const float* data;
  int64_t start, mask;
  float operator[](int i) const { return data[(start + i) & mask]; }
};
struct RingIn {
  const float* ch[2];
  int64_t start, mask;
  RingChannel operator[](int c) const { return {ch[c], start, mask}; }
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
  CompiledEnv cOutGain, cInGain, cOutLow, cInLow, cOutLp, cOutHp, cInHp;
  EnvCursor curOutGain, curInGain, curOutLow, curInLow, curOutLp, curOutHp, curInHp;
  CompiledEnv cOutMid, cInMid, cOutHigh, cInHigh, cOutWidth, cOutEcho;
  EnvCursor curOutMid, curInMid, curOutHigh, curInHigh, curOutWidth, curOutEcho;
  bool hasLow = false;
  bool hasOutLp = false, hasOutHp = false, hasInHp = false;
  bool hasOutMid = false, hasInMid = false, hasOutHigh = false, hasInHigh = false;
  bool hasWidth = false, hasEcho = false;
  bool holdUnity = false;  // the v4 loudness rule
  double levelLin = 1.0;

  // A at a variable speed: a ring of pushed frames, and the dry start kept for the seam.
  bool variable = false, primed = false;
  RateIntegral rateA;
  signalsmith::stretch::SignalsmithStretch<float> stretchA{2};
  int lInA = 0, lOutA = 0;
  int64_t consumedA = 0, pushed = 0, seamFrames = 0;
  std::vector<float> ringL, ringR, dryL, dryR;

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
  std::vector<float> gOut, gIn, dbOut, dbIn, hzOutLp, hzOutHp, hzInHp;
  std::vector<float> dbOutMid, dbInMid, dbOutHigh, dbInHigh, width, send, eL, eR;

  EqBand shelfOut, shelfIn, midOut, midIn, highOut, highIn;
  Echo echo;
  int64_t echoFadeFrames = 1;
  ButterPass lpOut, hpOut, hpIn;
  FilterMakeup makeup;
  double makeupPrev = 1.0;
  TruePeakLimiter limiter;
  uint32_t rng = 0x9E3779B9u;

  int64_t consumedAt(int64_t m) const {
    return static_cast<int64_t>(std::llround(rate.sourceFrames(static_cast<double>(m + lOut)))) + lIn;
  }
  int64_t consumedAtA(int64_t m) const {
    return static_cast<int64_t>(std::llround(rateA.sourceFrames(static_cast<double>(m + lOutA)))) + lInA;
  }

  void processChunk(const float* a, float* out, int n) {
    const size_t un = static_cast<size_t>(n);
    // A: stretched from the ring, or deinterleaved.
    if (variable) {
      const int64_t c1 = std::max(consumedA, consumedAtA(pos + n));
      const RingIn in{{ringL.data(), ringR.data()}, consumedA, static_cast<int64_t>(ringL.size()) - 1};
      PlanarOut o{{aL.data(), aR.data()}};
      stretchA.process(in, static_cast<int>(c1 - consumedA), o, n);
      consumedA = c1;
      // The seam: the rate is 1 here, so the dry frame at the same index is the same moment.
      for (int i = 0; i < n && pos + i < seamFrames; ++i) {
        const size_t f = static_cast<size_t>(pos + i);
        const float w = static_cast<float>(pos + i) / static_cast<float>(seamFrames);
        aL[static_cast<size_t>(i)] = dryL[f] * (1.0f - w) + aL[static_cast<size_t>(i)] * w;
        aR[static_cast<size_t>(i)] = dryR[f] * (1.0f - w) + aR[static_cast<size_t>(i)] * w;
      }
    } else if (a != nullptr) {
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
    const int midAt = n / 2;
    double inShapeMid = 0;  // the incoming gain without the level offset, for the v4 loudness rule
    for (int i = 0; i < n; ++i) {
      const size_t k = static_cast<size_t>(i);
      gOut[k] = static_cast<float>(curOutGain.next());
      const double inShape = curInGain.next();
      if (i == midAt) inShapeMid = inShape;
      gIn[k] = static_cast<float>(inShape * levelLin);
      if (hasOutMid) dbOutMid[k] = static_cast<float>(curOutMid.next());
      if (hasInMid) dbInMid[k] = static_cast<float>(curInMid.next());
      if (hasOutHigh) dbOutHigh[k] = static_cast<float>(curOutHigh.next());
      if (hasInHigh) dbInHigh[k] = static_cast<float>(curInHigh.next());
      if (hasWidth) width[k] = static_cast<float>(curOutWidth.next());
      if (hasEcho) send[k] = static_cast<float>(curOutEcho.next());
      if (hasLow) {
        dbOut[k] = static_cast<float>(curOutLow.next());
        dbIn[k] = static_cast<float>(curInLow.next());
      }
      if (hasOutLp) hzOutLp[k] = static_cast<float>(curOutLp.next());
      if (hasOutHp) hzOutHp[k] = static_cast<float>(curOutHp.next());
      if (hasInHp) hzInHp[k] = static_cast<float>(curInHp.next());
    }
    // With an echo the outgoing gain moves behind the EQ (the send is taken before it); without
    // one it stays here, so older plans keep their bits.
    for (int i = 0; i < n; ++i) {
      const size_t k = static_cast<size_t>(i);
      if (!hasEcho) {
        aL[k] *= gOut[k];
        aR[k] *= gOut[k];
      }
      bL[k] *= gIn[k];
      bR[k] *= gIn[k];
    }
    if (hasWidth) {
      for (int i = 0; i < n; ++i) {
        const size_t k = static_cast<size_t>(i);
        const float mid = 0.5f * (aL[k] + aR[k]), side = 0.5f * (aL[k] - aR[k]) * width[k];
        aL[k] = mid + side;
        aR[k] = mid - side;
      }
    }
    // The F blend's sweeps: the outgoing song's top closes, the incoming song's bottom opens.
    if (hasOutHp) hpOut.process(aL.data(), aR.data(), hzOutHp.data(), n);
    if (hasOutLp) lpOut.process(aL.data(), aR.data(), hzOutLp.data(), n);
    if (hasInHp) hpIn.process(bL.data(), bR.data(), hzInHp.data(), n);
    if (hasLow) {
      shelfOut.process(aL.data(), aR.data(), dbOut.data(), n);
      shelfIn.process(bL.data(), bR.data(), dbIn.data(), n);
    }
    if (hasOutMid) midOut.process(aL.data(), aR.data(), dbOutMid.data(), n);
    if (hasInMid) midIn.process(bL.data(), bR.data(), dbInMid.data(), n);
    if (hasOutHigh) highOut.process(aL.data(), aR.data(), dbOutHigh.data(), n);
    if (hasInHigh) highIn.process(bL.data(), bR.data(), dbInHigh.data(), n);
    if (hasEcho) {
      for (int i = 0; i < n; ++i) {
        const size_t k = static_cast<size_t>(i);
        eL[k] = aL[k] * send[k];
        eR[k] = aR[k] * send[k];
        aL[k] *= gOut[k];
        aR[k] *= gOut[k];
      }
      echo.process(eL.data(), eR.data(), n);
      for (int i = 0; i < n; ++i) {
        const size_t k = static_cast<size_t>(i);
        const float fade = static_cast<float>(
            std::min(1.0, std::max(0.0, static_cast<double>(mixFrames - 1 - (pos + i)) / static_cast<double>(echoFadeFrames))));
        eL[k] *= fade;
        eR[k] *= fade;
      }
    }
    if (hasOutLp || hasOutHp || hasInHp || holdUnity) {
      // Loudness makeup, evaluated at the middle of the block and ramped to over its length.
      const size_t mid = static_cast<size_t>(midAt);
      double lift;
      if (holdUnity) {
        const double a = gOut[mid];
        // Once A is silent the incoming song stands alone, level release and all: its gain is not ours.
        const double b = a > 0 ? inShapeMid : 1.0;
        lift = FilterMakeup::hold(
            a * a * makeup.kept(hasOutLp ? hzOutLp[mid] : 0.0, hasOutHp ? hzOutHp[mid] : 0.0, hasLow ? dbOut[mid] : 0.0,
                                hasOutMid ? dbOutMid[mid] : 0.0, hasOutHigh ? dbOutHigh[mid] : 0.0) +
            b * b * makeup.kept(0.0, hasInHp ? hzInHp[mid] : 0.0, hasLow ? dbIn[mid] : 0.0, hasInMid ? dbInMid[mid] : 0.0,
                                hasInHigh ? dbInHigh[mid] : 0.0));
      } else {
        lift = makeup.lift(gOut[mid], gIn[mid], hasOutLp ? hzOutLp[mid] : 0.0, hasOutHp ? hzOutHp[mid] : 0.0,
                           hasLow ? dbOut[mid] : 0.0, hasInHp ? hzInHp[mid] : 0.0, hasLow ? dbIn[mid] : 0.0);
      }
      const double step = (lift - makeupPrev) / n;
      double g = makeupPrev;
      for (int i = 0; i < n; ++i) {
        g += step;
        const size_t k = static_cast<size_t>(i);
        mL[k] = static_cast<float>((aL[k] + bL[k]) * g);
        mR[k] = static_cast<float>((aR[k] + bR[k]) * g);
      }
      makeupPrev = lift;
    } else {
      for (int i = 0; i < n; ++i) {
        const size_t k = static_cast<size_t>(i);
        mL[k] = aL[k] + bL[k];
        mR[k] = aR[k] + bR[k];
      }
    }

    if (hasEcho) {
      for (int i = 0; i < n; ++i) {
        const size_t k = static_cast<size_t>(i);
        mL[k] += eL[k];
        mR[k] += eR[k];
      }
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
  compileEnv(plan.outLpHz, m.sr, &m.cOutLp);
  compileEnv(plan.outHpHz, m.sr, &m.cOutHp);
  compileEnv(plan.inHpHz, m.sr, &m.cInHp);
  m.hasOutLp = !m.cOutLp.empty();
  m.hasOutHp = !m.cOutHp.empty();
  m.hasInHp = !m.cInHp.empty();
  m.curOutLp.init(&m.cOutLp, 20000.0);
  m.curOutHp.init(&m.cOutHp, 20.0);
  m.curInHp.init(&m.cInHp, 20.0);
  auto band = [&m](const Envelope& e, CompiledEnv* c, EnvCursor* cur, double idle) {
    compileEnv(e, m.sr, c);
    cur->init(c, idle);
    return !c->empty();
  };
  m.hasOutMid = band(plan.outMidDb, &m.cOutMid, &m.curOutMid, 0.0);
  m.hasInMid = band(plan.inMidDb, &m.cInMid, &m.curInMid, 0.0);
  m.hasOutHigh = band(plan.outHighDb, &m.cOutHigh, &m.curOutHigh, 0.0);
  m.hasInHigh = band(plan.inHighDb, &m.cInHigh, &m.curInHigh, 0.0);
  m.hasWidth = band(plan.outWidth, &m.cOutWidth, &m.curOutWidth, 1.0);
  m.hasEcho = band(plan.outEcho, &m.cOutEcho, &m.curOutEcho, 0.0) && plan.echoMs > 0;
  m.holdUnity = m.hasOutMid || m.hasInMid || m.hasOutHigh || m.hasInHigh || m.hasWidth;
  if (m.hasEcho) m.echo.prepare(m.sr, plan.echoMs, plan.echoFeedback);
  m.echoFadeFrames = std::max<int64_t>(1, msToFrames(kEchoFadeMs, m.sr));

  // Scratch and limiter.
  const size_t blk = static_cast<size_t>(kBlock);
  for (std::vector<float>* v : {&m.aL, &m.aR, &m.bL, &m.bR, &m.mL, &m.mR, &m.gOut, &m.gIn, &m.dbOut, &m.dbIn,
                                  &m.hzOutLp, &m.hzOutHp, &m.hzInHp, &m.dbOutMid, &m.dbInMid, &m.dbOutHigh,
                                  &m.dbInHigh, &m.width, &m.send, &m.eL, &m.eR}) {
    v->assign(blk, 0.0f);
  }
  m.shelfOut.prepare(m.sr, EqKind::kLowShelf, kShelfHz);
  m.shelfIn.prepare(m.sr, EqKind::kLowShelf, kShelfHz);
  m.midOut.prepare(m.sr, EqKind::kPeak, kMidHz);
  m.midIn.prepare(m.sr, EqKind::kPeak, kMidHz);
  m.highOut.prepare(m.sr, EqKind::kHighShelf, kHighHz);
  m.highIn.prepare(m.sr, EqKind::kHighShelf, kHighHz);
  m.makeupPrev = 1.0;
  m.lpOut.prepare(m.sr, PassKind::kLow);
  m.hpOut.prepare(m.sr, PassKind::kHigh);
  m.hpIn.prepare(m.sr, PassKind::kHigh);
  m.limiter.prepare(m.sr, plan.limiterCeilingDb - options.limiterMarginDb, kLimiterLookaheadMs,
                    kLimiterReleaseMs);

  // Stretcher: its latencies decide how much source it reads ahead.
  m.lIn = 0;
  m.lOut = 0;
  const int block = std::max(64, static_cast<int>(options.stretchBlockMs * m.sr / 1000.0));
  const int interval = std::max(16, static_cast<int>(options.stretchIntervalMs * m.sr / 1000.0));
  m.rateA.build(plan.outRate, m.sr);
  m.variable = !m.rateA.unity();
  m.primed = false;
  m.consumedA = m.pushed = 0;
  m.lInA = m.lOutA = 0;
  m.seamFrames = 0;
  if (m.variable) {
    m.stretchA.configure(2, block, interval, options.stretchSplitComputation);
    m.stretchA.reset();
    m.lInA = m.stretchA.inputLatency();
    m.lOutA = m.stretchA.outputLatency();
    // Room for what one block can read ahead at the fastest rate (2x), plus a full push.
    size_t ring = 1;
    while (ring < static_cast<size_t>(m.lInA + 2 * (m.lOutA + 2 * kBlock) + kMaxPushFrames)) ring *= 2;
    m.ringL.assign(ring, 0.0f);
    m.ringR.assign(ring, 0.0f);
    m.seamFrames = msToFrames(kSeamMs, m.sr);
    m.dryL.assign(static_cast<size_t>(m.seamFrames), 0.0f);
    m.dryR.assign(static_cast<size_t>(m.seamFrames), 0.0f);
  }
  if (m.stretchOn) {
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
  if (!m.prepared || m.variable) {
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

bool MixRenderer::variableRate() const { return impl_->prepared && impl_->variable; }

int64_t MixRenderer::neededInput(int64_t outFrames) const {
  const Impl& m = *impl_;
  const int64_t end = m.pos + std::max<int64_t>(0, outFrames);
  return variableRate() ? m.consumedAtA(end) : end;
}

void MixRenderer::push(const float* a, int frames) {
  Impl& m = *impl_;
  if (!variableRate()) return;
  const int64_t size = static_cast<int64_t>(m.ringL.size());
  for (int i = 0; i < frames && m.pushed - m.consumedA < size; ++i, ++m.pushed) {
    float l = a != nullptr ? a[2 * i] : 0.0f, r = a != nullptr ? a[2 * i + 1] : 0.0f;
    if (!std::isfinite(l)) l = 0.0f;
    if (!std::isfinite(r)) r = 0.0f;
    const size_t at = static_cast<size_t>(m.pushed & (size - 1));
    m.ringL[at] = l;
    m.ringR[at] = r;
    if (m.pushed < m.seamFrames) {
      m.dryL[static_cast<size_t>(m.pushed)] = l;
      m.dryR[static_cast<size_t>(m.pushed)] = r;
    }
  }
}

int MixRenderer::pull(float* out, int maxFrames) {
  Impl& m = *impl_;
  if (!variableRate()) return 0;
  int done = 0;
  while (done < maxFrames) {
    const int n = std::min(kBlock, maxFrames - done);
    if (m.pushed < m.consumedAtA(m.pos + n)) break;
    if (!m.primed) {
      // As for B: handed inputLatency + rate * outputLatency frames, the stretcher's next output
      // is A's frame 0.
      m.consumedA = m.consumedAtA(0);
      const RingIn in{{m.ringL.data(), m.ringR.data()}, 0, static_cast<int64_t>(m.ringL.size()) - 1};
      m.stretchA.outputSeek(in, static_cast<int>(m.consumedA));
      m.primed = true;
    }
    m.processChunk(nullptr, out + 2 * static_cast<size_t>(done), n);
    done += n;
  }
  return done;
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
  if (r.variableRate()) {
    int64_t got = 0;
    while (written < mix) {
      const int k = r.pull(chunkOut.data(), static_cast<int>(std::min<int64_t>(kBlock, mix + lat - got)));
      if (k <= 0) {
        for (int i = 0; i < kBlock; ++i) {
          const int64_t f = fed + i;
          chunkA[static_cast<size_t>(2 * i)] = (a != nullptr && f < aFrames) ? a[2 * f] : 0.0f;
          chunkA[static_cast<size_t>(2 * i + 1)] = (a != nullptr && f < aFrames) ? a[2 * f + 1] : 0.0f;
        }
        r.push(chunkA.data(), kBlock);
        fed += kBlock;
        continue;
      }
      for (int i = 0; i < k; ++i, ++got) {
        if (got >= lat && written < mix) {
          out[2 * written] = chunkOut[static_cast<size_t>(2 * i)];
          out[2 * written + 1] = chunkOut[static_cast<size_t>(2 * i + 1)];
          ++written;
        }
      }
    }
  }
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
