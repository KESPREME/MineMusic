// Offline render tests T0-T8 for the AutoMix renderer (docs/PLAN-automix-v2.md section 4).
//
// Synthetic signals only; every measurement uses code that is independent of the renderer
// (test_dsp.h). Each test prints the numbers it measured next to the limit, so a green run is
// also a report. Set MIX_TEST_VERBOSE=1 for per-click detail.
#include "render_tests.h"

#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>

#include "mix_plan.h"
#include "mix_renderer.h"
#include "test_dsp.h"

// ---- allocation hook (T8): counts global operator new while armed ---------------------

namespace {
bool g_countAllocs = false;
long g_allocs = 0;
}  // namespace

void* operator new(std::size_t n) {
  if (g_countAllocs) ++g_allocs;
  void* p = std::malloc(n ? n : 1);
  if (p == nullptr) throw std::bad_alloc();
  return p;
}
void* operator new[](std::size_t n) {
  if (g_countAllocs) ++g_allocs;
  void* p = std::malloc(n ? n : 1);
  if (p == nullptr) throw std::bad_alloc();
  return p;
}
void operator delete(void* p) noexcept { std::free(p); }
void operator delete[](void* p) noexcept { std::free(p); }
void operator delete(void* p, std::size_t) noexcept { std::free(p); }
void operator delete[](void* p, std::size_t) noexcept { std::free(p); }

namespace mixtests {
namespace {

using namespace minemix;
using namespace tdsp;

bool verbose() { return std::getenv("MIX_TEST_VERBOSE") != nullptr; }

struct Check {
  bool ok = true;
  void expect(bool cond, const char* fmt, ...) {
    char buf[320];
    va_list ap;
    va_start(ap, fmt);
    std::vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    std::printf("    %s %s\n", cond ? "ok  " : "FAIL", buf);
    if (!cond) ok = false;
  }
  void note(const char* fmt, ...) {
    char buf[320];
    va_list ap;
    va_start(ap, fmt);
    std::vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    std::printf("    info %s\n", buf);
  }
};

// ---- plans, built the way the Dart planner builds them ---------------------------------

MixPlanData basePlan(MixType t) {
  MixPlanData p;
  p.type = t;
  p.id = "test";
  p.limiterCeilingDb = -1.0;
  return p;
}

void pushPoint(Envelope& e, double t, double v, Curve c = Curve::kLinear) {
  EnvPoint p;
  p.tMs = t;
  p.value = v;
  p.curve = c;
  e.pts.push_back(p);
}

// Equal-power gains over [0, durMs] as 33 linear points: max error 3e-4 against sin/cos.
void equalPower(MixPlanData& p, double durMs, int segments = 32) {
  for (int i = 0; i <= segments; ++i) {
    const double u = static_cast<double>(i) / segments;
    pushPoint(p.outGain, u * durMs, std::cos(u * kPi / 2));
    pushPoint(p.inGain, u * durMs, std::sin(u * kPi / 2));
  }
}

void bassSwap(MixPlanData& p, double startMs, double widthMs, double depthDb) {
  pushPoint(p.outLowDb, 0, 0);
  pushPoint(p.outLowDb, startMs, 0);
  pushPoint(p.outLowDb, startMs + widthMs, depthDb);
  pushPoint(p.inLowDb, 0, depthDb);
  pushPoint(p.inLowDb, startMs, depthDb);
  pushPoint(p.inLowDb, startMs + widthMs, 0);
}

struct BeatPlan {
  MixPlanData plan;
  double beatMs = 0, barMs = 0, overlapMs = 0;
  double swapStartMs = 0, swapEndMs = 0, glideStartMs = 0, glideEndMs = 0;
};

// Type B, as docs/PLAN-automix-v2.md section 2: `beats` of overlap at the outgoing tempo,
// equal power, bass swap at the bar nearest 0.65, one beat wide, 18 dB; incoming stretched by
// rate0 from the start, gliding to 1.0 at 0.75 %/beat once the outgoing is under -10 dB.
BeatPlan makeBeatPlan(double bpmA, double rate0, int beats = 16, double cueMs = 0) {
  BeatPlan r;
  r.beatMs = 60000.0 / bpmA;
  r.barMs = 4 * r.beatMs;
  r.overlapMs = beats * r.beatMs;
  MixPlanData& p = r.plan;
  p = basePlan(MixType::kBeat);
  p.cueMs = cueMs;
  p.handoffMs = std::round(r.overlapMs / 2);
  equalPower(p, r.overlapMs);
  double bar = std::round(0.65 * r.overlapMs / r.barMs) * r.barMs;
  if (bar < r.barMs) bar = r.barMs;
  while (bar + r.beatMs > r.overlapMs && bar > r.barMs) bar -= r.barMs;
  r.swapStartMs = bar;
  r.swapEndMs = bar + r.beatMs;
  bassSwap(p, r.swapStartMs, r.beatMs, -18.0);
  const double pg = std::acos(std::pow(10.0, -10.0 / 20.0)) / (kPi / 2);
  r.glideStartMs = std::round(pg * r.overlapMs);
  r.glideEndMs = r.glideStartMs + std::fabs(1.0 - rate0) / 0.0075 * r.beatMs;
  pushPoint(p.inRate, 0, rate0);
  pushPoint(p.inRate, r.glideStartMs, rate0);
  pushPoint(p.inRate, r.glideEndMs, 1.0);
  return r;
}

struct FadePlan {
  MixPlanData plan;
  double fadeMs = 0;
};

// Type X: equal power over fadeMs, bass swap at 0.6 of the fade, -12 dB, `swapWidthMs` wide.
FadePlan makeFadePlan(double fadeMs, double swapWidthMs = 500.0) {
  FadePlan f;
  f.fadeMs = fadeMs;
  f.plan = basePlan(MixType::kCrossfade);
  f.plan.handoffMs = std::round(fadeMs / 2);
  equalPower(f.plan, fadeMs);
  bassSwap(f.plan, 0.6 * fadeMs, swapWidthMs, -12.0);
  return f;
}

bool render(const MixPlanData& plan, const Buf* a, const Buf* b, Buf* out, std::string* err,
            RenderStats* stats = nullptr, RenderOptions opt = RenderOptions()) {
  MixRenderer probe;
  const Buf empty;
  const Buf& bb = b != nullptr ? *b : empty;
  if (!probe.prepare(plan, bb.data(), frames(bb), opt, err)) return false;
  out->assign(static_cast<size_t>(probe.mixFrames()) * 2, 0.0f);
  const int64_t n = renderMix(plan, a != nullptr ? a->data() : nullptr, a != nullptr ? frames(*a) : 0, bb.data(),
                              frames(bb), opt, out->data(), probe.mixFrames(), stats, err);
  return n == probe.mixFrames();
}

// The output time (ms) at which source time `srcMs` of B is played: the inverse of the
// integral of the rate envelope, by independent numeric integration (0.1 ms steps).
struct RateOracle {
  std::vector<double> cum;  // cum[i] = source ms consumed after i * step output ms
  double step = 0.1;
  explicit RateOracle(const Envelope& rate, double upToMs) {
    const int n = static_cast<int>(upToMs / step) + 2;
    cum.assign(static_cast<size_t>(n), 0.0);
    for (int i = 1; i < n; ++i) {
      const double r = envelopeValue(rate, (i - 0.5) * step, 1.0);
      cum[static_cast<size_t>(i)] = cum[static_cast<size_t>(i - 1)] + r * step;
    }
  }
  double sourceAt(double outMs) const {
    const double x = outMs / step;
    const size_t i = static_cast<size_t>(std::min<double>(std::floor(x), static_cast<double>(cum.size() - 2)));
    return cum[i] + (cum[i + 1] - cum[i]) * (x - static_cast<double>(i));
  }
  double outputAt(double srcMs) const {
    size_t lo = 0, hi = cum.size() - 1;
    while (hi - lo > 1) {
      const size_t mid = (lo + hi) / 2;
      (cum[mid] <= srcMs ? lo : hi) = mid;
    }
    return (static_cast<double>(lo) + (srcMs - cum[lo]) / (cum[hi] - cum[lo])) * step;
  }
};

double median(std::vector<double> v) {
  if (v.empty()) return 0;
  std::sort(v.begin(), v.end());
  return v[v.size() / 2];
}

// ---- T0: plan JSON ------------------------------------------------------------------------

bool testT0() {
  Check c;
  const char* json =
      "{\"v\":1,\"id\":\"mix-\\u00e9\",\"type\":\"B\",\"outId\":\"a\",\"inId\":\"b\",\"inFile\":\"C:\\\\music\\\\b.m4a\","
      "\"takeoverMs\":193000,\"outEndMs\":null,\"cueMs\":1000.5,\"levelDb\":-2.5,\"limiterCeilingDb\":-1.0,"
      "\"handoffMs\":4000,\"env\":{\"outGain\":[[0,1.0,\"linear\"],[1000,0.5,\"exp\"]],"
      "\"inGain\":[[0,0,\"linear\"],[1000,1,\"linear\"]],\"outLowDb\":[],\"inRate\":[[0,0.95,\"linear\"]]}}";
  MixPlanData p;
  std::string err;
  const bool parsed = parsePlanJson(json, &p, &err);
  c.expect(parsed, "parses a plan with escapes, null and an exp curve (%s)", err.empty() ? "no error" : err.c_str());
  if (parsed) {
    c.expect(p.type == MixType::kBeat && p.takeoverMs == 193000 && p.cueMs == 1000.5 && !p.hasOutEnd &&
                 p.levelDb == -2.5 && p.outGain.pts.size() == 2 && p.outGain.pts[1].curve == Curve::kExp &&
                 p.inRate.pts.size() == 1 && p.outLowDb.empty() && p.id == "mix-\xC3\xA9" &&
                 p.inFile == "C:\\music\\b.m4a",
             "fields decode (type, times, curves, UTF-8 id, escaped path)");
    c.expect(std::fabs(planMixMs(p) - 1000.0) < 1e-9, "mix length is the last envelope point (%.1f ms)", planMixMs(p));
  }
  struct Bad {
    const char* name;
    const char* json;
  } bad[] = {
      {"times going backwards", "{\"type\":\"X\",\"takeoverMs\":0,\"cueMs\":0,\"env\":{\"outGain\":[[0,1],[500,1],[400,0]]}}"},
      {"a gain above 4", "{\"type\":\"X\",\"takeoverMs\":0,\"cueMs\":0,\"env\":{\"inGain\":[[0,5]]}}"},
      {"an exp curve through zero", "{\"type\":\"X\",\"takeoverMs\":0,\"cueMs\":0,\"env\":{\"outGain\":[[0,1],[500,0,\"exp\"]]}}"},
      {"an unknown type", "{\"type\":\"Z\",\"takeoverMs\":0,\"cueMs\":0}"},
      {"a missing takeover", "{\"type\":\"X\",\"cueMs\":0}"},
      {"trailing junk", "{\"type\":\"X\",\"takeoverMs\":0,\"cueMs\":0} x"},
      {"a rate of 3", "{\"type\":\"B\",\"takeoverMs\":0,\"cueMs\":0,\"env\":{\"inRate\":[[0,3]]}}"},
  };
  for (const Bad& b : bad) {
    MixPlanData q;
    std::string e;
    const bool rejected = !parsePlanJson(b.json, &q, &e);
    c.expect(rejected, "rejects %s (%s)", b.name, e.c_str());
  }
  std::string points = "{\"type\":\"X\",\"takeoverMs\":0,\"cueMs\":0,\"env\":{\"outGain\":[";
  for (int i = 0; i < 65; ++i) points += (i ? ",[" : "[") + std::to_string(i * 10) + ",1.0]";
  points += "]}}";
  MixPlanData q;
  std::string e;
  const bool tooMany = !parsePlanJson(points, &q, &e);
  c.expect(tooMany, "rejects 65 points (%s)", e.c_str());
  return c.ok;
}

// ---- T1: beat alignment -----------------------------------------------------------------------

// One tempo pair: A at bpmA, B at bpmB stretched by bpmA / bpmB to meet it.
void t1Case(Check& c, const char* label, double bpmA, double bpmB) {
  c.note("%s", label);
  const double rate0 = bpmA / bpmB;
  BeatPlan bp = makeBeatPlan(bpmA, rate0);
  // Hold rate 1.0 for 2.5 s after the glide so there is something to measure "after the glide".
  pushPoint(bp.plan.inRate, bp.glideEndMs + 2500, 1.0);
  const Buf A = clickTrack(bpmA, 0, 20000);
  const Buf B = clickTrack(bpmB, 0, 20000);
  Buf outA, outB;
  std::string err;
  RenderStats stats;
  if (!render(bp.plan, &A, nullptr, &outA, &err) || !render(bp.plan, nullptr, &B, &outB, &err, &stats)) {
    c.expect(false, "render failed: %s", err.c_str());
    return;
  }
  const double mixMs = planMixMs(bp.plan);
  const RateOracle oracle(bp.plan.inRate, mixMs + 100);
  const double srcBeat = 60000.0 / bpmB;
  // The detector reads a click ~0.5 ms after its first sample (the burst is 1 ms long). Measured
  // once on the unprocessed source so the late-grid check below is about the renderer only.
  const double bias = detectClickMs(B, 3 * srcBeat, 40) - 3 * srcBeat;

  std::vector<double> offsets;
  for (int k = 1; k < 40; ++k) {
    const double s = k * srcBeat;
    const double e = oracle.outputAt(s);
    if (e > bp.glideStartMs - 40 || e > mixMs - 300) break;
    const int j = static_cast<int>(std::lround(e / (60000.0 / bpmA)));
    const double a = j * 60000.0 / bpmA;
    if (envelopeValue(bp.plan.inGain, e, 0) < 0.05 || envelopeValue(bp.plan.outGain, a, 1) < 0.05) continue;
    const double dB = detectClickMs(outB, e, 40), dA = detectClickMs(outA, a, 40);
    if (dA < 0 || dB < 0) {
      c.expect(false, "click %d not found (A %.2f B %.2f)", k, dA, dB);
      continue;
    }
    offsets.push_back(std::fabs(dB - dA));
    if (verbose()) std::printf("      pair %d: A %.3f ms  B %.3f ms (expected %.3f)  off %.3f\n", k, dA, dB, e, dB - dA);
  }
  double mx = 0;
  for (double o : offsets) mx = std::max(mx, o);
  const double med = median(offsets);
  c.expect(offsets.size() >= 6, "%zu click pairs measured in the audible overlap (both gains >= 0.05, before the glide)", offsets.size());
  c.expect(mx <= 3.0, "max A/B click offset %.3f ms (limit 3.0)", mx);
  c.expect(med <= 1.5, "median A/B click offset %.3f ms (limit 1.5)", med);

  // After the glide B is on its own grid: rate 1.0, clicks every srcBeat, where the integral says.
  std::vector<double> late, spacing;
  double prev = -1;
  for (int k = 1; k < 80; ++k) {
    const double e = oracle.outputAt(k * srcBeat);
    if (e < bp.glideEndMs + 400 || e > mixMs - 300) continue;
    const double d = detectClickMs(outB, e, 40);
    if (d < 0) continue;
    late.push_back(std::fabs(d - e - bias));
    if (prev > 0) spacing.push_back(std::fabs((d - prev) - srcBeat));
    prev = d;
    if (verbose()) std::printf("      late %d: %.3f ms (expected %.3f + detector bias %.3f)\n", k, d, e, bias);
  }
  double lateMax = 0, spMax = 0;
  for (double v : late) lateMax = std::max(lateMax, v);
  for (double v : spacing) spMax = std::max(spMax, v);
  c.expect(late.size() >= 2, "%zu clicks measured after the glide ends (%.0f ms)", late.size(), bp.glideEndMs);
  c.expect(lateMax <= 1.0, "after the glide B clicks sit within %.3f ms of the rate integral (detector bias %.3f ms removed; limit 1.0)", lateMax, bias);
  c.expect(spMax <= 1.0, "after the glide the click spacing is within %.3f ms of the source's %.3f ms (limit 1.0)", spMax, srcBeat);

  // resumeMs against an independent integral.
  const double want = bp.plan.cueMs + oracle.sourceAt(mixMs);
  c.expect(std::fabs(stats.resumeMs - want) < 0.05, "resumeMs %.3f vs oracle %.3f (limit 0.05)", stats.resumeMs, want);
}

bool testT1() {
  Check c;
  t1Case(c, "120 BPM into 126 BPM: B slowed to 0.952", 120, 126);
  t1Case(c, "126 BPM into 120 BPM: B sped up to 1.050", 126, 120);
  t1Case(c, "100 BPM into 94 BPM: B sped up to 1.064", 100, 94);
  return c.ok;
}

// ---- T2: bass ------------------------------------------------------------------------------------

bool testT2() {
  Check c;
  BeatPlan bp = makeBeatPlan(120, 120.0 / 126.0);
  Buf A = clickTrack(120, 0, 20000, 0.0, 0.3);
  Buf B = clickTrack(126, 0, 20000, 0.0, 0.3);
  addSine(A, 55.0, 0.4);
  addSine(B, 62.0, 0.4);
  Buf mix, outA, outB;
  std::string err;
  if (!render(bp.plan, &A, &B, &mix, &err) || !render(bp.plan, &A, nullptr, &outA, &err) ||
      !render(bp.plan, nullptr, &B, &outB, &err)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  const std::vector<double> lowMix = bandpass(mix, 40, 120), lowA = bandpass(outA, 40, 120), lowB = bandpass(outB, 40, 120);
  const std::vector<double> srcA = bandpass(A, 40, 120), srcB = bandpass(B, 40, 120);
  const int64_t win = kRate / 10;
  const double mixMs = planMixMs(bp.plan);
  double worstOver = -99, worstDominance = 1e9;
  int windows = 0, dominanceWindows = 0;
  for (int64_t s = kRate / 2; s + win < static_cast<int64_t>(lowMix.size()); s += win) {
    const double t0 = static_cast<double>(s) * 1000.0 / kRate, t1 = t0 + 100.0;
    if (t1 > mixMs) break;
    ++windows;
    const double m = linToDb(rmsOf(lowMix, s, s + win));
    const double ref = std::max(linToDb(rmsOf(srcA, s, s + win)), linToDb(rmsOf(srcB, s, s + win)));
    worstOver = std::max(worstOver, m - ref);
    const bool inSwap = t1 > bp.swapStartMs - 60 && t0 < bp.swapEndMs + 160;
    if (!inSwap && t0 < bp.overlapMs) {
      ++dominanceWindows;
      const double la = linToDb(rmsOf(lowA, s, s + win)), lb = linToDb(rmsOf(lowB, s, s + win));
      worstDominance = std::min(worstDominance, std::fabs(la - lb));
    }
  }
  c.expect(windows > 50, "%d windows of 100 ms checked", windows);
  c.expect(worstOver <= 2.0, "40-120 Hz level of the mix is at most %.2f dB over the louder source alone (limit +2.0)", worstOver);
  c.expect(dominanceWindows > 30 && worstDominance >= 9.0,
           "outside the 1-beat swap one song's low band leads the other by at least %.1f dB over %d windows (limit 9.0)",
           worstDominance, dominanceWindows);
  return c.ok;
}

// ---- T3: clipping -----------------------------------------------------------------------------

Buf hotSignal(uint32_t seed, double ms) {
  Buf b = pinkNoise(seed, ms, 1.0);
  Buf tones = silence(frames(b));
  addSine(tones, 440.0, 0.25);
  addSine(tones, 3000.0, 0.2);
  addSine(tones, 12000.0, 0.3, kPi / 4);  // inter-sample peaks: samples at 0.21, true peak 0.3
  for (size_t i = 0; i < b.size(); ++i) b[i] += tones[i];
  scale(b, 0.9886 / samplePeak(b));  // -0.1 dBFS
  return b;
}

bool testT3() {
  Check c;
  const Buf A = hotSignal(7, 16000), B = hotSignal(11, 16000);
  c.note("inputs peak at %.2f dBFS (sample), true peak A %.2f dBTP", linToDb(samplePeak(A)), linToDb(truePeakLinear(A)));

  struct Case {
    const char* name;
    MixPlanData plan;
  };
  std::vector<Case> cases;
  cases.push_back({"B (stretch 0.952, bass swap)", makeBeatPlan(120, 120.0 / 126.0).plan});
  cases.push_back({"X (8 s equal power, bass swap)", makeFadePlan(8000).plan});
  FadePlan sharp = makeFadePlan(3000, 250);
  cases.push_back({"X (3 s, short swap)", sharp.plan});
  for (Case& k : cases) {
    Buf out;
    std::string err;
    RenderStats st;
    if (!render(k.plan, &A, &B, &out, &err, &st)) {
      c.expect(false, "%s: render failed: %s", k.name, err.c_str());
      continue;
    }
    const double tp = truePeakLinear(out);
    const double sp = samplePeak(out);
    c.expect(tp <= dbToLin(-1.0) && sp < 1.0, "%s: true peak %.3f dBTP (limit -1.0), sample peak %.3f dBFS (< 0); deepest gain reduction %.2f dB", k.name,
             linToDb(tp), linToDb(sp), linToDb(st.lowestLimiterGain));
  }

  // G: nothing to render, nothing to clip.
  MixPlanData g = basePlan(MixType::kGapless);
  Buf gout;
  std::string err;
  c.expect(render(g, &A, &B, &gout, &err) && gout.empty(), "G renders an empty mix (the sink stays in PASS)");

  // Transparent when not needed: quiet input, ceiling -1 vs 0 dB must give the same bits.
  Buf qa = A, qb = B;
  scale(qa, dbToLin(-18)), scale(qb, dbToLin(-18));
  MixPlanData loose = makeFadePlan(6000).plan, tight = loose;
  loose.limiterCeilingDb = 0.0;
  Buf o1, o2;
  const bool ok = render(loose, &qa, &qb, &o1, &err) && render(tight, &qa, &qb, &o2, &err);
  c.expect(ok && o1.size() == o2.size() && std::memcmp(o1.data(), o2.data(), o1.size() * sizeof(float)) == 0,
           "with the signal 18 dB under the ceiling the limiter is bit-transparent");
  // A corrupt decode (NaN / Inf in A or B) must not poison the filters for the rest of the mix.
  {
    Buf badA = A, badB = B;
    badA[2 * 1000] = std::nanf("");
    badA[2 * 5000 + 1] = INFINITY;
    badB[2 * 3000] = -INFINITY;
    Buf bout;
    bool finite = render(makeFadePlan(8000).plan, &badA, &badB, &bout, &err);
    for (float v : bout) finite = finite && std::isfinite(v);
    c.expect(finite && !bout.empty(), "non-finite input samples are treated as silence: the output stays finite");
  }
  return c.ok;
}

// ---- T4: no clicks ------------------------------------------------------------------------------

bool testT4() {
  Check c;
  const double fade = 6000;
  const Buf A = sine(440.0, 0.5, 12000), B = sine(660.0, 0.5, 12000);
  FadePlan f = makeFadePlan(fade);
  Buf out;
  std::string err;
  if (!render(f.plan, &A, &B, &out, &err)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  const int64_t n = frames(out);
  const double sdIn = std::max(maxSecondDifference(A, 0, n), maxSecondDifference(B, 0, n));
  const double sdOut = maxSecondDifference(out, 0, n);
  c.expect(sdOut <= 1.2 * sdIn, "X: second difference %.6f vs inputs %.6f = %.3fx (limit 1.2x)", sdOut, sdIn, sdOut / sdIn);
  const double hf = maxHighBandDb(out, 100, fade);
  c.expect(hf <= -70.0, "X: highest 10-20 kHz level in any 5 ms hop %.1f dBFS (limit -70)", hf);

  // The same pair with the stretcher running (type B): reported, and held to the same click limits.
  BeatPlan bp = makeBeatPlan(120, 120.0 / 126.0);
  Buf outB;
  if (render(bp.plan, &A, &B, &outB, &err)) {
    const double sdB = maxSecondDifference(outB, 0, frames(outB));
    c.expect(sdB <= 1.2 * sdIn, "B: second difference %.6f vs inputs %.6f = %.3fx (limit 1.2x)", sdB, sdIn, sdB / sdIn);
    if (verbose() || sdB > 1.2 * sdIn) {
      // Where is the worst sample?
      double m = 0;
      int64_t at = 0;
      for (int64_t i = 2; i < frames(outB); ++i) {
        const double d = std::fabs(static_cast<double>(outB[static_cast<size_t>(2 * i)]) - 2.0 * outB[static_cast<size_t>(2 * (i - 1))] + outB[static_cast<size_t>(2 * (i - 2))]);
        if (d > m) { m = d; at = i; }
      }
      c.note("worst second difference %.6f at %.2f ms", m, static_cast<double>(at) * 1000.0 / kRate);
      Buf onlyB;
      if (render(bp.plan, nullptr, &B, &onlyB, &err)) {
        c.note("B alone: second difference %.6f; 10-20 kHz %.1f dBFS", maxSecondDifference(onlyB, 0, frames(onlyB)), maxHighBandDb(onlyB, 100, 9000));
      }
    }
  }

  // Fast automation must still not click: a 6 ms gain step (the planner never asks for less).
  MixPlanData step = basePlan(MixType::kCrossfade);
  pushPoint(step.outGain, 0, 1.0);
  pushPoint(step.outGain, 2000, 1.0);
  pushPoint(step.outGain, 2000.4, 0.0);  // asks for 0.4 ms; the renderer stretches it to 5 ms
  pushPoint(step.inGain, 0, 0.0);
  pushPoint(step.inGain, 3000, 0.0);
  Buf outS;
  if (render(step, &A, &B, &outS, &err)) {
    const double sd = maxSecondDifference(outS, 0, frames(outS));
    c.expect(sd <= 1.2 * sdIn, "a 0.4 ms request is ramped over >= 5 ms: second difference %.6f (limit %.6f)", sd, 1.2 * sdIn);
  }
  return c.ok;
}

// ---- T5: loudness ---------------------------------------------------------------------------------

// Mirrors the Dart planner: levelDb balances the incoming song during the overlap and the
// inGain envelope releases it back to its own level over releaseMs afterwards.
FadePlan makeLeveledFade(double fadeMs, double levelDb, double releaseMs) {
  FadePlan f = makeFadePlan(fadeMs);
  f.plan.levelDb = levelDb;
  pushPoint(f.plan.inGain, fadeMs + releaseMs, dbToLin(-levelDb), Curve::kExp);
  pushPoint(f.plan.outGain, fadeMs + releaseMs, 0.0);
  // Hold the settled level for 3 s so there is something to measure after the release.
  pushPoint(f.plan.inGain, fadeMs + releaseMs + 3000, dbToLin(-levelDb));
  return f;
}

bool testT5() {
  Check c;
  struct Case {
    const char* name;
    double outLufs, inLufs;
  } cases[] = {{"A -14 LUFS into B -20 LUFS", -14, -20}, {"A -20 LUFS into B -14 LUFS", -20, -14}};
  for (const Case& k : cases) {
    Buf A = pinkNoise(3, 22000, 0.3), B = pinkNoise(5, 22000, 0.3);
    normaliseLufs(A, k.outLufs);
    normaliseLufs(B, k.inLufs);
    c.note("%s: inputs measure %.2f and %.2f LUFS (peaks %.2f / %.2f dBFS)", k.name, integratedLufs(A), integratedLufs(B),
           linToDb(samplePeak(A)), linToDb(samplePeak(B)));
    const double fade = 8000;
    FadePlan f = makeLeveledFade(fade, k.outLufs - k.inLufs, 4000);
    Buf out;
    std::string err;
    if (!render(f.plan, &A, &B, &out, &err)) {
      c.expect(false, "render failed: %s", err.c_str());
      continue;
    }
    const Momentary m = momentary(out);
    double worst = 0;
    int blocks = 0;
    for (size_t i = 0; i < m.lufs.size(); ++i) {
      if (m.startMs[i] + 400.0 > fade) break;
      ++blocks;
      worst = std::max(worst, std::fabs(m.lufs[i] - k.outLufs));
    }
    const double level = std::max(k.outLufs, k.inLufs);
    c.expect(blocks > 60 && worst <= 1.5, "%s: %d momentary blocks over the %.0f s overlap, worst %.2f LU from the outgoing's %.0f LUFS (limit 1.5)",
             k.name, blocks, fade / 1000, worst, k.outLufs);
    if (k.outLufs == level) c.note("the outgoing is the louder song here, so this is the +-1.5 LU of the louder song's level criterion");
    // After the release the incoming plays at its own level.
    const Buf tail = Buf(out.begin() + static_cast<std::ptrdiff_t>(2 * static_cast<int64_t>(msToFrames(fade + 4500))), out.end());
    if (frames(tail) > kRate) {
      const double l = integratedLufs(tail);
      c.expect(std::fabs(l - k.inLufs) <= 1.0, "after the release the incoming is back at %.2f LUFS (its own %.0f, limit 1.0)", l, k.inLufs);
    }
  }
  return c.ok;
}

// ---- T7: envelope accuracy ------------------------------------------------------------------------

double shelfMagnitude(double f, double f0, double db, double sr) {
  // |H| of the analogue low shelf (RBJ, S = 1) at the pre-warped frequency: the exact
  // response the digital biquad must have.
  const double A = std::pow(10.0, db / 40.0);
  const double wn = std::tan(kPi * f / sr) / std::tan(kPi * f0 / sr);
  const double invQ = std::sqrt(2.0);
  const std::complex<double> s(0, wn);
  const std::complex<double> h = A * (s * s + std::sqrt(A) * invQ * s + A) / (A * s * s + std::sqrt(A) * invQ * s + 1.0);
  return std::abs(h);
}

double meanEnv(const Envelope& e, double t, double w, double idle) {
  double sum = 0;
  int n = 0;
  for (double x = t - w / 2; x <= t + w / 2; x += 0.05, ++n) sum += envelopeValue(e, x, idle);
  return sum / n;
}

bool testT7() {
  Check c;
  std::string err;
  // 64-point gain envelopes, alternating linear and exp segments.
  MixPlanData g = basePlan(MixType::kCrossfade);
  for (int i = 0; i < 64; ++i) {
    pushPoint(g.outGain, i * 110.0, 0.65 + 0.5 * std::sin(i * 0.31), i % 2 ? Curve::kExp : Curve::kLinear);
    pushPoint(g.inGain, i * 110.0, 0.7 + 0.45 * std::cos(i * 0.27), i % 3 ? Curve::kLinear : Curve::kExp);
  }
  const Buf A = sine(3200.0, 0.3, 7200), B = sine(2400.0, 0.3, 7200);
  Buf out;
  if (!render(g, &A, &B, &out, &err)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  double worstDb = 0;
  const double checkpoints[] = {820, 1930, 3055, 4215, 5380, 6490};
  for (double t : checkpoints) {
    const double w = 5.0;
    const double gotA = toneAmplitude(out, 3200.0, t, w) / 0.3, gotB = toneAmplitude(out, 2400.0, t, w) / 0.3;
    const double refA = meanEnv(g.outGain, t, w, 1.0), refB = meanEnv(g.inGain, t, w, 0.0);
    const double eA = std::fabs(linToDb(gotA / refA)), eB = std::fabs(linToDb(gotB / refB));
    worstDb = std::max(worstDb, std::max(eA, eB));
    if (verbose()) std::printf("      t=%.0f: out %.4f/%.4f in %.4f/%.4f\n", t, gotA, refA, gotB, refB);
  }
  c.expect(worstDb <= 0.1, "64-point linear/exp gain envelopes: worst gain error %.4f dB over 6 checkpoints x 2 paths (limit 0.1)", worstDb);

  // Low shelf: 60 Hz tone through the automated shelf.
  MixPlanData s = basePlan(MixType::kCrossfade);
  for (int i = 0; i < 64; ++i) pushPoint(s.outLowDb, i * 110.0, 7.0 * std::sin(i * 0.21) - 6.0);
  const Buf low = sine(60.0, 0.3, 7200);
  if (!render(s, &low, nullptr, &out, &err)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  double worstShelf = 0;
  for (double t : {900.0, 2000.0, 3100.0, 4100.0, 5200.0, 6300.0}) {
    const double w = 1000.0 * 4 / 60.0;  // four whole cycles
    const double got = toneAmplitude(out, 60.0, t, w) / 0.3;
    double ref = 0;
    int n = 0;
    for (double x = t - w / 2; x <= t + w / 2; x += 0.5, ++n) ref += shelfMagnitude(60.0, 200.0, envelopeValue(s.outLowDb, x, 0), kRate);
    ref /= n;
    worstShelf = std::max(worstShelf, std::fabs(linToDb(got / ref)));
    if (verbose()) std::printf("      shelf t=%.0f: got %.4f ref %.4f\n", t, got, ref);
  }
  c.expect(worstShelf <= 0.1, "automated 200 Hz low shelf: worst error %.4f dB against the analogue prototype (limit 0.1)", worstShelf);

  // Rate: 64-point envelope 0.93..1.07, linear and exp.
  MixPlanData r = basePlan(MixType::kBeat);
  for (int i = 0; i < 64; ++i) pushPoint(r.inRate, i * 125.0, 1.0 + 0.07 * std::sin(i * 0.19), i % 2 ? Curve::kExp : Curve::kLinear);
  pushPoint(r.inGain, 0, 1.0);
  pushPoint(r.inGain, 7875, 1.0);
  const Buf clicks = clickTrack(100, 0, 12000);
  RenderStats rstats;
  if (!render(r, nullptr, &clicks, &out, &err, &rstats)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  const RateOracle oracle(r.inRate, 8000);
  double worstRate = 0;
  int measured = 0;
  double prevD = -1, prevE = -1;
  for (int k = 1; k < 20; ++k) {
    const double e = oracle.outputAt(k * 600.0);
    if (e > 7500) break;
    const double d = detectClickMs(out, e, 60);
    if (d < 0) continue;
    if (prevD > 0 && std::fabs(d - prevD) > 50) {
      const double measuredRate = 600.0 / (d - prevD);
      const double refRate = 600.0 / (e - prevE);
      worstRate = std::max(worstRate, std::fabs(measuredRate / refRate - 1.0));
      ++measured;
    }
    prevD = d;
    prevE = e;
  }
  c.expect(measured >= 8 && worstRate <= 0.02, "stretch rate follows the 64-point envelope: worst deviation %.3f %% over %d click intervals (limit 2 %%)",
           worstRate * 100, measured);
  const double want = r.cueMs + oracle.sourceAt(planMixMs(r));
  c.expect(std::fabs(rstats.resumeMs - want) < 0.05, "resumeMs %.3f vs oracle %.3f (limit 0.05)", rstats.resumeMs, want);
  return c.ok;
}

// ---- T8: speed, allocation, determinism ----------------------------------------------------------

bool testT8() {
  Check c;
  BeatPlan bp = makeBeatPlan(120, 120.0 / 126.0);
  pushPoint(bp.plan.inGain, 30000, 1.0);
  pushPoint(bp.plan.outGain, 30000, 0.0);
  const Buf A = hotSignal(21, 31000), B = hotSignal(22, 36000);
  const double mixSeconds = planMixMs(bp.plan) / 1000.0;

  RenderOptions opt;
  const auto t0 = std::chrono::steady_clock::now();
  MixRenderer r;
  std::string err;
  const bool prepared = r.prepare(bp.plan, B.data(), frames(B), opt, &err);
  const auto t1 = std::chrono::steady_clock::now();
  if (!prepared) {
    c.expect(false, "prepare failed: %s", err.c_str());
    return false;
  }
  const double prepMs = std::chrono::duration<double, std::milli>(t1 - t0).count();

  // Process the whole mix in blocks of irregular sizes, with allocation counting armed.
  const int64_t total = r.mixFrames() + r.latencyFrames();
  std::vector<float> out(static_cast<size_t>(2 * 4096));
  const int sizes[] = {256, 1, 7, 480, 1000, 256, 4096, 33};
  int64_t done = 0;
  size_t si = 0;
  double worstBlock = 0;
  g_allocs = 0;
  g_countAllocs = true;
  const auto p0 = std::chrono::steady_clock::now();
  while (done < total) {
    const int n = static_cast<int>(std::min<int64_t>(sizes[si++ % 8], total - done));
    const auto b0 = std::chrono::steady_clock::now();
    r.process(A.data() + 2 * done, out.data(), n);
    const auto b1 = std::chrono::steady_clock::now();
    if (n >= 256) {
      const double ratio = std::chrono::duration<double>(b1 - b0).count() / (static_cast<double>(n) / kRate);
      worstBlock = std::max(worstBlock, ratio);
    }
    done += n;
  }
  g_countAllocs = false;
  const auto p1 = std::chrono::steady_clock::now();
  const long allocs = g_allocs;
  const double secs = std::chrono::duration<double>(p1 - p0).count();
  const double speed = mixSeconds / secs;
  // 20x is the product floor, measured on the dev machine; a shared CI runner sets
  // MIX_RENDER_SPEED_FLOOR lower (the allocation and determinism checks stay as they are).
  double floorSpeed = 20.0;
  if (const char* e = std::getenv("MIX_RENDER_SPEED_FLOOR")) floorSpeed = std::atof(e);
  c.expect(speed >= floorSpeed, "%.0f s of type-B mix (stretch + 2 shelves + limiter, stereo %d Hz) rendered in %.3f s = %.1fx real time (limit %.0fx); prepare %.1f ms",
           mixSeconds, kRate, secs, speed, floorSpeed, prepMs);
  c.note("worst block of >= 256 frames took %.1f %% of its duration on this host (the phone budget is 25 %% on its worst block; unmeasured there)", worstBlock * 100);
  c.expect(allocs == 0, "%ld allocations in the render loop (limit 0)", allocs);

  // Deterministic: same plan and inputs, same bits.
  BeatPlan small = makeBeatPlan(120, 120.0 / 126.0);
  Buf o1, o2;
  const bool ok = render(small.plan, &A, &B, &o1, &err) && render(small.plan, &A, &B, &o2, &err);
  c.expect(ok && o1.size() == o2.size() && std::memcmp(o1.data(), o2.data(), o1.size() * sizeof(float)) == 0,
           "two renders of the same plan are bit-identical");

  // Other device rates: the same plan at 44.1 and 96 kHz renders the planned length, finite and under the ceiling.
  for (const int sr : {44100, 96000}) {
    RenderOptions o;
    o.sampleRate = sr;
    const BeatPlan bp2 = makeBeatPlan(120, 120.0 / 126.0);
    Buf out2(static_cast<size_t>(std::llround(planMixMs(bp2.plan) * sr / 1000.0)) * 2 + 16, 0.0f);
    RenderStats st;
    const int64_t n = renderMix(bp2.plan, A.data(), frames(A), B.data(), frames(B), o, out2.data(), static_cast<int64_t>(out2.size() / 2), &st, &err);
    bool finite = true;
    double peak = 0;
    for (int64_t i = 0; i < n * 2; ++i) {
      finite = finite && std::isfinite(out2[static_cast<size_t>(i)]);
      peak = std::max(peak, static_cast<double>(std::fabs(out2[static_cast<size_t>(i)])));
    }
    c.expect(n == std::llround(planMixMs(bp2.plan) * sr / 1000.0) && finite && peak < 0.9,
             "%d Hz: %lld frames (planned %lld), finite, peak %.3f, latency %d frames", sr, static_cast<long long>(n),
             static_cast<long long>(std::llround(planMixMs(bp2.plan) * sr / 1000.0)), peak, st.latencyFrames);
  }

  // Block size independence: 1 frame at a time equals 256 at a time.
  MixRenderer a, b;
  const Buf shortB(B.begin(), B.begin() + 2 * 48000 * 8);
  MixPlanData tiny = makeFadePlan(2000).plan;
  const bool pa = a.prepare(tiny, shortB.data(), frames(shortB), opt, &err), pb = b.prepare(tiny, shortB.data(), frames(shortB), opt, &err);
  if (pa && pb) {
    const int n = 48000;
    std::vector<float> ra(static_cast<size_t>(2 * n)), rb(static_cast<size_t>(2 * n));
    for (int i = 0; i < n; i += 256) a.process(A.data() + 2 * i, ra.data() + 2 * i, std::min(256, n - i));
    for (int i = 0; i < n; ++i) b.process(A.data() + 2 * i, rb.data() + 2 * i, 1);
    c.expect(std::memcmp(ra.data(), rb.data(), ra.size() * sizeof(float)) == 0, "output does not depend on the call sizes (256 vs 1 frame)");
  }
  return c.ok;
}

struct Entry {
  const char* id;
  const char* name;
  bool (*run)();
};

}  // namespace

int runAll(const std::vector<std::string>& only) {
  const Entry tests[] = {
      {"T0", "plan JSON round trip and validation", testT0},
      {"T1", "beat alignment (120 vs 126 BPM click tracks)", testT1},
      {"T2", "bass: one low band at a time", testT2},
      {"T3", "true peak and clipping", testT3},
      {"T4", "no clicks", testT4},
      {"T5", "loudness", testT5},
      {"T7", "envelope accuracy", testT7},
      {"T8", "speed, allocation, determinism", testT8},
  };
  int failed = 0, ran = 0;
  for (const Entry& t : tests) {
    if (!only.empty() && std::find(only.begin(), only.end(), t.id) == only.end()) continue;
    std::printf("%s %s\n", t.id, t.name);
    std::fflush(stdout);
    const bool ok = t.run();
    ++ran;
    if (!ok) ++failed;
    std::printf("%s %s\n", t.id, ok ? "PASS" : "FAIL");
  }
  if (only.empty()) std::printf("T6 splice: not run here - the splice and RESUME correlation belong to the sink wiring (P1c)\n");
  std::printf("%d of %d render tests passed\n", ran - failed, ran);
  return failed == 0 ? 0 : 1;
}

}  // namespace mixtests
