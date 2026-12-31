// Offline render tests T0-T18 for the AutoMix renderer (docs/PLAN-automix-v2.md section 4; T9 is the
// F filter blend, T10 the S phrase segue, T11 the Apple-length B and F of AM5-B, and T12-T18 the v4
// fields of docs/PLAN-automix-v4.md: T12 pins the old plans' bits).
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
// `shaped` is the AutoMix curve of the Dart planner (AM5-B, MixPlanner.gainShape): the quarter
// circle is walked at u - sin(2 pi u) / 2 pi, so the outgoing song stays near full for the first
// 40 % and the incoming one arrives under it; out^2 + in^2 is 1 everywhere, as with plain sin/cos.
double gainShape(double u) { return u - std::sin(2 * kPi * u) / (2 * kPi); }

void equalPower(MixPlanData& p, double durMs, int segments = 32, bool shaped = false) {
  for (int i = 0; i <= segments; ++i) {
    const double u = static_cast<double>(i) / segments;
    const double a = (shaped ? gainShape(u) : u) * kPi / 2;
    pushPoint(p.outGain, u * durMs, std::cos(a));
    pushPoint(p.inGain, u * durMs, std::sin(a));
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
// `apple` is the AM5-B form the Dart planner builds for the long overlaps (32 beats and up): shaped
// gains, the bass swap at the bar nearest 0.55, and the stretch held for the whole overlap with the
// glide back after it.
BeatPlan makeBeatPlan(double bpmA, double rate0, int beats = 16, double cueMs = 0, bool apple = false) {
  BeatPlan r;
  r.beatMs = 60000.0 / bpmA;
  r.barMs = 4 * r.beatMs;
  r.overlapMs = beats * r.beatMs;
  MixPlanData& p = r.plan;
  p = basePlan(MixType::kBeat);
  p.cueMs = cueMs;
  p.handoffMs = std::round(r.overlapMs / 2);
  equalPower(p, r.overlapMs, 32, apple);
  double bar = std::round((apple ? 0.55 : 0.65) * r.overlapMs / r.barMs) * r.barMs;
  if (bar < r.barMs) bar = r.barMs;
  while (bar + r.beatMs > r.overlapMs && bar > r.barMs) bar -= r.barMs;
  r.swapStartMs = bar;
  r.swapEndMs = bar + r.beatMs;
  bassSwap(p, r.swapStartMs, r.beatMs, -18.0);
  const double pg = std::acos(std::pow(10.0, -10.0 / 20.0)) / (kPi / 2);
  r.glideStartMs = apple ? r.overlapMs : std::round(pg * r.overlapMs);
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
// eats > 16 with pple is the long AM5-B form (see makeBeatPlan); its limit is the 5 ms of the brief.
void t1Case(Check& c, const char* label, double bpmA, double bpmB, int beats = 16, bool apple = false, double maxOffsetMs = 3.0) {
  c.note("%s", label);
  const double rate0 = bpmA / bpmB;
  BeatPlan bp = makeBeatPlan(bpmA, rate0, beats, 0, apple);
  // Hold rate 1.0 for 2.5 s after the glide so there is something to measure "after the glide".
  pushPoint(bp.plan.inRate, bp.glideEndMs + 2500, 1.0);
  const double trackMs = std::max(20000.0, bp.glideEndMs + 6000.0);
  const Buf A = clickTrack(bpmA, 0, trackMs);
  const Buf B = clickTrack(bpmB, 0, trackMs);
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
  for (int k = 1; k < 160; ++k) {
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
  c.expect(mx <= maxOffsetMs, "max A/B click offset %.3f ms (limit %.1f)", mx, maxOffsetMs);
  c.expect(med <= 1.5, "median A/B click offset %.3f ms (limit 1.5)", med);

  // After the glide B is on its own grid: rate 1.0, clicks every srcBeat, where the integral says.
  std::vector<double> late, spacing;
  double prev = -1;
  for (int k = 1; k < 200; ++k) {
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

// ---- T9: F filter blend ---------------------------------------------------------------------------

struct FilterPlan {
  MixPlanData plan;
  double fadeMs = 0, swapStartMs = 0, swapEndMs = 0, hpOpenMs = 0;
};

// Type F, as the Dart planner builds it (docs/PLAN-automix-v2.md section 2, AM4-B): equal power;
// the outgoing song's low-pass sweeps 7 kHz -> 300 Hz (slow start: 4.8 kHz at 35 %); the incoming
// song's high-pass opens 1.2 kHz -> 20 Hz over the first 60 %, or holds at 700 Hz until
// `holdUntilMs` (the outgoing vocal ends) and then opens; bass swap at 0.5, one beat wide, -30 dB.
FilterPlan makeFilterPlan(double fadeMs, double beatMs = 500.0, double holdUntilMs = 0.0, bool shaped = false) {
  FilterPlan f;
  f.fadeMs = fadeMs;
  f.plan = basePlan(MixType::kFilter);
  f.plan.handoffMs = std::round(fadeMs / 2);
  equalPower(f.plan, fadeMs, 32, shaped);
  f.swapStartMs = 0.5 * fadeMs;
  f.swapEndMs = f.swapStartMs + beatMs;
  bassSwap(f.plan, f.swapStartMs, beatMs, -30.0);
  pushPoint(f.plan.outLpHz, 0, 7000);
  pushPoint(f.plan.outLpHz, 0.35 * fadeMs, 4800, Curve::kExp);
  pushPoint(f.plan.outLpHz, fadeMs, 300, Curve::kExp);
  if (holdUntilMs > 0) {
    f.hpOpenMs = std::min(fadeMs, std::max(holdUntilMs + 0.2 * fadeMs, 0.6 * fadeMs));
    pushPoint(f.plan.inHpHz, 0, 700);
    pushPoint(f.plan.inHpHz, holdUntilMs, 700);
    pushPoint(f.plan.inHpHz, f.hpOpenMs, 20, Curve::kExp);
  } else {
    f.hpOpenMs = 0.6 * fadeMs;
    pushPoint(f.plan.inHpHz, 0, 1200);
    pushPoint(f.plan.inHpHz, f.hpOpenMs, 20, Curve::kExp);
  }
  return f;
}

// Level of `out` in a band against `src` in the same band, both over [t0, t1) ms, with the
// planned gain taken out: 0 dB = the filters did nothing there, -24 dB = 24 dB removed.
double bandRatioDb(const std::vector<double>& out, const std::vector<double>& src, double t0, double t1,
                   const Envelope& gain, double whenEmpty) {
  const int64_t a = static_cast<int64_t>(msToFrames(t0)), z = static_cast<int64_t>(msToFrames(t1));
  double g2 = 0;
  int n = 0;
  for (double t = t0; t < t1; t += 1.0, ++n) {
    const double g = envelopeValue(gain, t, whenEmpty);
    g2 += g * g;
  }
  const double g = std::sqrt(g2 / std::max(1, n));
  return linToDb(rmsOf(out, a, z) / std::max(1e-12, rmsOf(src, a, z) * g));
}

// Noise with roughly the long-term spectrum of popular music: flat to 800 Hz, -6 dB per octave
// above it (white noise through a one-pole low-pass), a one-pole high-pass at 50 Hz under it.
// Pink noise carries far more of its power above 2 kHz than programme material does, which
// matters for anything that takes the top off a song.
Buf programmeNoise(uint32_t seed, double ms, double amp) {
  Buf b = silence(static_cast<int64_t>(msToFrames(ms)));
  Rng rng(seed);
  const double lp = 1.0 - std::exp(-2.0 * kPi * 800.0 / kRate), hp = 1.0 - std::exp(-2.0 * kPi * 50.0 / kRate);
  double y = 0, slow = 0;
  for (int64_t i = 0; i < frames(b); ++i) {
    y += lp * (rng.white() - y);
    slow += hp * (y - slow);
    const float v = static_cast<float>(amp * (y - slow));
    b[static_cast<size_t>(2 * i)] = v;
    b[static_cast<size_t>(2 * i + 1)] = v;
  }
  return b;
}

bool testT9() {
  Check c;
  const double L = 10000;
  Buf A = programmeNoise(31, 14000, 1.0), B = programmeNoise(37, 14000, 1.0);
  normaliseLufs(A, -14);
  normaliseLufs(B, -14);
  const FilterPlan f = makeFilterPlan(L);
  Buf outA, outB, mix;
  std::string err;
  if (!render(f.plan, &A, nullptr, &outA, &err) || !render(f.plan, nullptr, &B, &outB, &err) ||
      !render(f.plan, &A, &B, &mix, &err)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  c.expect(frames(mix) == static_cast<int64_t>(std::llround(msToFrames(L))), "the F mix is %.0f ms long (%lld frames)", L,
           static_cast<long long>(frames(mix)));

  // Outgoing low-pass: the 4-16 kHz band closes progressively and is 24 dB down by the end.
  const std::vector<double> hiO = bandpass(outA, 4000, 16000), hiS = bandpass(A, 4000, 16000);
  const double hi0 = bandRatioDb(hiO, hiS, 0, 100, f.plan.outGain, 1.0);
  const double hi20 = bandRatioDb(hiO, hiS, 0.2 * L - 50, 0.2 * L + 50, f.plan.outGain, 1.0);
  const double hi50 = bandRatioDb(hiO, hiS, 0.5 * L - 50, 0.5 * L + 50, f.plan.outGain, 1.0);
  const double hiEnd = bandRatioDb(hiO, hiS, L - 150, L - 50, f.plan.outGain, 1.0);
  c.expect(hiEnd <= -24.0, "outgoing 4-16 kHz band re its own source: %.1f dB at the start, %.1f at 20 %%, %.1f at 50 %%, %.1f at the end (end limit -24)",
           hi0, hi20, hi50, hiEnd);
  c.expect(hi20 >= -8.0 && hi0 >= -8.0, "slow start: the top is still open at 20 %% of the sweep (%.1f dB, limit -8)", hi20);
  c.expect(hi50 < hi20 && hiEnd < hi50, "the sweep only closes (%.1f > %.1f > %.1f dB)", hi20, hi50, hiEnd);

  // Incoming: no low end before the swap (high-pass, then the shelf), the full low end after it.
  const std::vector<double> loB = bandpass(outB, 40, 120), loBs = bandpass(B, 40, 120);
  double worstBefore = -99;
  int windows = 0;
  for (double t = 0.12 * L; t + 200 <= f.swapStartMs - 100; t += 200, ++windows) {
    worstBefore = std::max(worstBefore, bandRatioDb(loB, loBs, t, t + 200, f.plan.inGain, 0.0));
  }
  c.expect(windows >= 10 && worstBefore <= -20.0, "incoming 40-120 Hz before the swap: worst %.1f dB over %d windows re its source (limit -20)", worstBefore, windows);
  double worstAfter = 99;
  int after = 0;
  for (double t = f.swapEndMs + 0.12 * L; t + 200 <= L - 100; t += 200, ++after) {
    worstAfter = std::min(worstAfter, bandRatioDb(loB, loBs, t, t + 200, f.plan.inGain, 0.0));
  }
  c.expect(after >= 6 && worstAfter >= -1.0, "incoming 40-120 Hz after the swap: lowest %.2f dB over %d windows (limit -1: the filters are open)", worstAfter, after);

  // Outgoing: its low end is intact before the swap and gone after it.
  const std::vector<double> loA = bandpass(outA, 40, 120), loAs = bandpass(A, 40, 120);
  double aBeforeLo = 99, aBeforeHi = -99, aAfterWorst = -99;
  for (double t = 0.1 * L; t + 200 <= f.swapStartMs - 100; t += 200) {
    const double r = bandRatioDb(loA, loAs, t, t + 200, f.plan.outGain, 1.0);
    aBeforeLo = std::min(aBeforeLo, r);
    aBeforeHi = std::max(aBeforeHi, r);
  }
  for (double t = f.swapEndMs + 100; t + 100 <= L - 100; t += 100) {
    aAfterWorst = std::max(aAfterWorst, bandRatioDb(loA, loAs, t, t + 100, f.plan.outGain, 1.0));
  }
  // (The renderer's loudness makeup lifts the whole mix by up to +4 dB; here it is the 0 to +1.5 dB the model asks for.)
  c.expect(aBeforeLo >= -0.5 && aBeforeHi <= 2.0, "outgoing 40-120 Hz before the swap stays within %.2f..%.2f dB of its source (limit -0.5..+2.0 with the makeup)", aBeforeLo, aBeforeHi);
  c.expect(aAfterWorst <= -20.0, "outgoing 40-120 Hz after the swap: worst %.1f dB (limit -20)", aAfterWorst);

  // Loudness: both songs at -14 LUFS, the mix stays within +-1 LU through the overlap.
  const Momentary m = momentary(mix);
  double worst = 0, lo = 99, hi = -99;
  int blocks = 0;
  for (size_t i = 0; i < m.lufs.size(); ++i) {
    if (m.startMs[i] + 400.0 > L) break;
    ++blocks;
    worst = std::max(worst, std::fabs(m.lufs[i] + 14.0));
    lo = std::min(lo, m.lufs[i]);
    hi = std::max(hi, m.lufs[i]);
    if (verbose() && i % 5 == 0) std::printf("      F momentary at %.1f s: %.2f LUFS\n", m.startMs[i] / 1000.0, m.lufs[i]);
  }
  c.expect(blocks > 80 && worst <= 1.0, "%d momentary blocks over the %.0f s overlap, %.2f..%.2f LUFS, worst %.2f LU from -14 (limit 1.0)", blocks, L / 1000,
           lo, hi, worst);

  // For the record: the same blend on pink noise, which has far more top than a song does. The
  // makeup models programme material, so this is reported, not gated.
  {
    Buf pa = pinkNoise(41, 14000, 0.3), pb = pinkNoise(43, 14000, 0.3);
    normaliseLufs(pa, -14);
    normaliseLufs(pb, -14);
    Buf pm;
    if (render(f.plan, &pa, &pb, &pm, &err)) {
      const Momentary pmm = momentary(pm);
      double pw = 0;
      for (size_t i = 0; i < pmm.lufs.size() && pmm.startMs[i] + 400.0 <= L; ++i) pw = std::max(pw, std::fabs(pmm.lufs[i] + 14.0));
      c.note("pink noise (not programme-like): worst %.2f LU from -14 over the same overlap", pw);
    }
  }

  // True peak and finiteness on hot material.
  {
    const Buf hotA = hotSignal(7, 16000), hotB = hotSignal(11, 16000);
    Buf out;
    bool ok = render(makeFilterPlan(8000).plan, &hotA, &hotB, &out, &err);
    for (float v : out) ok = ok && std::isfinite(v);
    const double tp = truePeakLinear(out);
    c.expect(ok && tp <= dbToLin(-1.0), "hot inputs (-0.1 dBFS): true peak %.3f dBTP (limit -1.0), all samples finite", linToDb(tp));
  }

  // No click: tones through the full sweep; the second and first differences stay at the inputs'.
  {
    const Buf sa = sine(440.0, 0.5, 12000), sb = sine(660.0, 0.5, 12000);
    Buf out;
    if (render(makeFilterPlan(6000).plan, &sa, &sb, &out, &err)) {
      // From 2 ms in: the tones start from silence, and the kink of that start belongs to the source.
      const int64_t n = frames(out), from = 96;
      // The reference is the two songs' own steps added in power: the most an equal-power sum of them can move.
      const double sdA = maxSecondDifference(sa, from, n), sdB = maxSecondDifference(sb, from, n);
      const double sdIn = std::sqrt(sdA * sdA + sdB * sdB);
      const double sdOut = maxSecondDifference(out, from, n);
      double fdA = 0, fdB = 0, fdOut = 0;
      for (int64_t i = from; i < n; ++i) {
        fdA = std::max(fdA, std::fabs(static_cast<double>(sa[static_cast<size_t>(2 * i)]) - sa[static_cast<size_t>(2 * (i - 1))]));
        fdB = std::max(fdB, std::fabs(static_cast<double>(sb[static_cast<size_t>(2 * i)]) - sb[static_cast<size_t>(2 * (i - 1))]));
        fdOut = std::max(fdOut, std::fabs(static_cast<double>(out[static_cast<size_t>(2 * i)]) - out[static_cast<size_t>(2 * (i - 1))]));
      }
      const double fdIn = std::sqrt(fdA * fdA + fdB * fdB);
      c.expect(sdOut <= 1.2 * sdIn && fdOut <= 1.2 * fdIn, "no click: second difference %.6f vs inputs %.6f (%.3fx), sample step %.5f vs %.5f (%.3fx), limit 1.2x of the songs' steps added in power",
               sdOut, sdIn, sdOut / sdIn, fdOut, fdIn, fdOut / fdIn);
      if (verbose()) {
        double m = 0;
        int64_t at = 0;
        for (int64_t i = 2; i < n; ++i) {
          const double d = std::fabs(static_cast<double>(out[static_cast<size_t>(2 * i)]) - 2.0 * out[static_cast<size_t>(2 * (i - 1))] + out[static_cast<size_t>(2 * (i - 2))]);
          if (d > m) { m = d; at = i; }
        }
        c.note("worst second difference %.6f at %.2f ms", m, static_cast<double>(at) * 1000.0 / kRate);
      }
    } else {
      c.expect(false, "render failed: %s", err.c_str());
    }
  }

  // Takeover mid-song: A is a running tone (phase 60 degrees, 0.43 of full scale at frame 0); the filters
  // start in the steady state of that first sample, so the mix continues the sample before it.
  {
    Buf run = silence(static_cast<int64_t>(msToFrames(4000)));
    addSine(run, 440.0, 0.5, kPi / 3);
    Buf out;
    if (render(makeFilterPlan(4000).plan, &run, nullptr, &out, &err)) {
      const double first = out[0];
      double stepOut = 0, stepIn = 0;
      for (int64_t i = 1; i < 96; ++i) {
        stepOut = std::max(stepOut, std::fabs(static_cast<double>(out[static_cast<size_t>(2 * i)]) - out[static_cast<size_t>(2 * (i - 1))]));
        stepIn = std::max(stepIn, std::fabs(static_cast<double>(run[static_cast<size_t>(2 * i)]) - run[static_cast<size_t>(2 * (i - 1))]));
      }
      c.expect(std::fabs(first - run[0]) <= 0.02 && stepOut <= 1.5 * stepIn,
               "takeover mid-song: first sample %.4f vs the song's %.4f, largest step in the first 2 ms %.4f vs %.4f (limits 0.02 and 1.5x)", first, run[0], stepOut, stepIn);
    } else {
      c.expect(false, "render failed: %s", err.c_str());
    }
  }

  // The vocal hold: the incoming high-pass stays at 700 Hz until 4 s, then opens.
  {
    const double hold = 4000;
    const FilterPlan h = makeFilterPlan(L, 500.0, hold);
    Buf hb;
    if (render(h.plan, nullptr, &B, &hb, &err)) {
      const std::vector<double> mid = bandpass(hb, 100, 350), midS = bandpass(B, 100, 350);
      double held = -99;
      for (double t = 0.12 * L; t + 200 <= hold - 100; t += 200) held = std::max(held, bandRatioDb(mid, midS, t, t + 200, h.plan.inGain, 0.0));
      double open = 99;
      for (double t = h.hpOpenMs + 300; t + 200 <= L - 100; t += 200) open = std::min(open, bandRatioDb(mid, midS, t, t + 200, h.plan.inGain, 0.0));
      c.expect(held <= -20.0 && open >= -3.0, "vocal hold: incoming 100-350 Hz is %.1f dB down while held (limit -20) and %.2f dB once open at %.0f ms (limit -3)", held, open, h.hpOpenMs);
    } else {
      c.expect(false, "render failed: %s", err.c_str());
    }
  }
  return c.ok;
}

// ---- T10: S phrase segue --------------------------------------------------------------------------

// Type S: equal power over `overlapMs` (<= 1 s); a bass swap at 0.5, 0.25 wide; level gains only.
MixPlanData makeSeguePlan(double overlapMs) {
  MixPlanData p = basePlan(MixType::kSegue);
  p.handoffMs = std::round(overlapMs / 2);
  equalPower(p, overlapMs);
  bassSwap(p, 0.5 * overlapMs, 0.25 * overlapMs, -12.0);
  return p;
}

bool testT10() {
  Check c;
  std::string err;
  for (const double overlap : {250.0, 500.0, 1000.0}) {
    // A rings out to its last frame (the hard ending is the end of the overlap), B starts on its downbeat.
    Buf A = sine(220.0, 0.4, overlap), B = sine(330.0, 0.4, 4000);
    addSine(B, 70.0, 0.1);
    const MixPlanData p = makeSeguePlan(overlap);
    Buf out;
    if (!render(p, &A, &B, &out, &err)) {
      c.expect(false, "%.0f ms: render failed: %s", overlap, err.c_str());
      continue;
    }
    c.expect(frames(out) == static_cast<int64_t>(std::llround(msToFrames(overlap))), "%.0f ms segue renders %lld frames", overlap,
             static_cast<long long>(frames(out)));

    // No gap: in 10 ms windows the mix never sits more than 6 dB under what the two songs add up to
    // (equal power of two uncorrelated tones = one tone's power), for longer than 50 ms.
    const std::vector<double> mono = bandpass(out, 20, 20000);
    const int64_t win = kRate / 100;
    const double want = 0.4 / std::sqrt(2.0);
    int run = 0, longest = 0;
    double lowest = 99;
    for (int64_t s = 0; s + win <= static_cast<int64_t>(mono.size()); s += win) {
      const double db = linToDb(rmsOf(mono, s, s + win) / want);
      lowest = std::min(lowest, db);
      run = db < -6.0 ? run + 1 : 0;
      longest = std::max(longest, run);
    }
    c.expect(longest * 10 <= 50, "%.0f ms: longest stretch more than 6 dB under the songs' power %d ms (limit 50); lowest 10 ms window %.1f dB", overlap, longest * 10, lowest);

    // No click: 5 ms ramps at most, so the second difference stays at the inputs'.
    const int64_t n = frames(out);
    const double sdIn = std::max(maxSecondDifference(A, 0, n), maxSecondDifference(B, 0, n));
    const double sdOut = maxSecondDifference(out, 0, n);
    c.expect(sdOut <= 1.2 * sdIn, "%.0f ms: second difference %.6f vs inputs %.6f = %.3fx (limit 1.2x)", overlap, sdOut, sdIn, sdOut / sdIn);
  }

  // Hot material: true peak under -1 dBTP, and a hard cut in A (silence after 60 % of the overlap) never leaves a hole.
  {
    Buf hotA = hotSignal(5, 600), hotB = hotSignal(9, 4000);
    Buf out;
    bool ok = render(makeSeguePlan(600.0), &hotA, &hotB, &out, &err);
    for (float v : out) ok = ok && std::isfinite(v);
    const double tp = truePeakLinear(out);
    c.expect(ok && tp <= dbToLin(-1.0), "hot inputs: true peak %.3f dBTP (limit -1.0)", linToDb(tp));

    Buf cutA = hotSignal(5, 600);
    for (int64_t i = static_cast<int64_t>(msToFrames(360)); i < frames(cutA); ++i) cutA[static_cast<size_t>(2 * i)] = cutA[static_cast<size_t>(2 * i + 1)] = 0.0f;
    Buf cutOut;
    if (render(makeSeguePlan(600.0), &cutA, &hotB, &cutOut, &err)) {
      const std::vector<double> mono = bandpass(cutOut, 20, 20000);
      // From 60 % of the overlap on, A is gone and B carries the mix: its gain is already >= sin(0.6 * pi/2) = 0.81.
      const double db = linToDb(rmsOf(mono, static_cast<int64_t>(msToFrames(400)), static_cast<int64_t>(msToFrames(600))) /
                                std::max(1e-9, rmsOf(bandpass(hotB, 20, 20000), static_cast<int64_t>(msToFrames(400)), static_cast<int64_t>(msToFrames(600)))));
      c.expect(db >= -3.0, "A stops dead at 60 %% of the overlap: the mix after it is B at %.1f dB re its source (limit -3)", db);
    } else {
      c.expect(false, "render failed: %s", err.c_str());
    }
  }
  return c.ok;
}

// ---- T11: Apple-length overlaps (AM5-B) -----------------------------------------------------------

// The long forms the Dart planner builds since AM5-B: a 32-beat B (8 bars = 16 s at 120 BPM) and an F of
// 8 bars (17.5 s at 110 BPM), both with the shaped equal-power gains (the outgoing song near full for the
// first 40 %, the incoming one under it until 0.5). The same four checks as the short forms: beat error,
// loudness within +-1 LU, true peak, no click.
bool testT11() {
  Check c;
  std::string err;

  // Beat error: a 32-beat B at both stretch directions, 5 ms (the shorter forms hold 3 ms in T1).
  t1Case(c, "32-beat B: 120 BPM into 126 BPM (0.952), the stretch held for the whole 16 s", 120, 126, 32, true, 5.0);
  t1Case(c, "32-beat B: 126 BPM into 120 BPM (1.050), the stretch held for the whole 15 s", 126, 120, 32, true, 5.0);

  // Loudness: both songs at -14 LUFS, the mix stays within +-1 LU through the overlap.
  const BeatPlan bp = makeBeatPlan(120, 120.0 / 126.0, 32, 0, true);
  const double beatMs = 60000.0 / 110.0;
  const FilterPlan fp = makeFilterPlan(8 * 4 * beatMs, beatMs, 0.0, true);
  struct Long {
    const char* name;
    const MixPlanData* plan;
    double overlapMs;
  } longs[] = {{"32-beat B", &bp.plan, bp.overlapMs}, {"8-bar F", &fp.plan, fp.fadeMs}};
  for (const Long& l : longs) {
    Buf A = programmeNoise(51, l.overlapMs + 12000, 1.0), B = programmeNoise(53, l.overlapMs + 12000, 1.0);
    normaliseLufs(A, -14);
    normaliseLufs(B, -14);
    Buf mix;
    if (!render(*l.plan, &A, &B, &mix, &err)) {
      c.expect(false, "%s: render failed: %s", l.name, err.c_str());
      continue;
    }
    const Momentary m = momentary(mix);
    double worst = 0, lo = 99, hi = -99;
    int blocks = 0;
    for (size_t i = 0; i < m.lufs.size(); ++i) {
      if (m.startMs[i] + 400.0 > l.overlapMs) break;
      ++blocks;
      worst = std::max(worst, std::fabs(m.lufs[i] + 14.0));
      lo = std::min(lo, m.lufs[i]);
      hi = std::max(hi, m.lufs[i]);
    }
    c.expect(blocks > 100 && worst <= 1.0, "%s: %d momentary blocks over the %.1f s overlap, %.2f..%.2f LUFS, worst %.2f LU from -14 (limit 1.0)",
             l.name, blocks, l.overlapMs / 1000, lo, hi, worst);

    // True peak and finiteness on hot material (-0.1 dBFS inputs): the limiter holds -1 dBTP.
    const Buf hotA = hotSignal(7, l.overlapMs + 8000), hotB = hotSignal(11, l.overlapMs + 8000);
    Buf out;
    bool ok = render(*l.plan, &hotA, &hotB, &out, &err);
    for (float v : out) ok = ok && std::isfinite(v);
    const double tp = truePeakLinear(out);
    c.expect(ok && tp <= dbToLin(-1.0), "%s: hot inputs, true peak %.3f dBTP (limit -1.0), all samples finite", l.name, linToDb(tp));

    // No click: two tones through the whole overlap; the second difference stays at the inputs'.
    const Buf sa = sine(440.0, 0.5, l.overlapMs + 8000), sb = sine(660.0, 0.5, l.overlapMs + 8000);
    Buf tone;
    if (render(*l.plan, &sa, &sb, &tone, &err)) {
      const int64_t n = frames(tone), from = 96;
      const double sdIn = std::max(maxSecondDifference(sa, from, n), maxSecondDifference(sb, from, n));
      const double sdOut = maxSecondDifference(tone, from, n);
      c.expect(sdOut <= 1.2 * sdIn, "%s: second difference %.6f vs inputs %.6f = %.3fx (limit 1.2x)", l.name, sdOut, sdIn, sdOut / sdIn);
    } else {
      c.expect(false, "%s: render failed: %s", l.name, err.c_str());
    }
  }

  // The shaped gains do what the planner says: out >= 0.85 and in < out through the first 40 %, equal at 0.5.
  {
    const MixPlanData& p = bp.plan;
    double minOut = 1, worstGap = 1;
    for (double u = 0.0; u <= 0.4001; u += 0.01) minOut = std::min(minOut, envelopeValue(p.outGain, u * bp.overlapMs, 1.0));
    for (double u = 0.02; u < 0.49; u += 0.01) {
      worstGap = std::min(worstGap, envelopeValue(p.outGain, u * bp.overlapMs, 1.0) - envelopeValue(p.inGain, u * bp.overlapMs, 0.0));
    }
    const double mid = std::fabs(envelopeValue(p.outGain, 0.5 * bp.overlapMs, 1.0) - envelopeValue(p.inGain, 0.5 * bp.overlapMs, 0.0));
    c.expect(minOut >= 0.88 && worstGap > 0 && mid < 0.01, "shaped gains: outgoing never under %.3f in the first 40 %% (limit 0.88), the incoming under it until 0.5 (gap %.3f), meeting at 0.5 (diff %.4f)",
             minOut, worstGap, mid);
  }
  return c.ok;
}

// ---- T12: old plans render the same bits as before AutoMix v4 --------------------------------------

uint64_t fnv1a(const Buf& b) {
  uint64_t h = 1469598103934665603ull;
  const unsigned char* p = reinterpret_cast<const unsigned char*>(b.data());
  for (size_t i = 0; i < b.size() * sizeof(float); ++i) h = (h ^ p[i]) * 1099511628211ull;
  return h;
}

// Hashes recorded from the renderer as it was before v4 (86f88b2), MSVC x64. Another compiler or
// libm rounds differently, so elsewhere the hashes are only printed.
bool testT12() {
  Check c;
  std::string err;
  Buf A = hotSignal(61, 20000), B = hotSignal(62, 22000);
  scale(A, 0.8);
  addSine(B, 60.0, 0.15);
  struct Old {
    const char* name;
    MixPlanData plan;
    uint64_t hash;
  } olds[] = {{"B (stretch 0.952, bass swap)", makeBeatPlan(120, 120.0 / 126.0).plan, 0x7828dba924ca8902ull},
              {"F (sweeps, bass swap, makeup)", makeFilterPlan(10000).plan, 0x17f33debe0aac68bull},
              {"X (8 s, bass swap)", makeFadePlan(8000).plan, 0x83775cc133c9830full}};
  for (const Old& o : olds) {
    Buf out;
    if (!render(o.plan, &A, &B, &out, &err)) {
      c.expect(false, "%s: render failed: %s", o.name, err.c_str());
      continue;
    }
    const unsigned long long got = fnv1a(out), want = o.hash;
#if defined(_MSC_VER)
    c.expect(got == want, "%s: render hash %016llx (before v4: %016llx)", o.name, got, want);
#else
    c.note("%s: render hash %016llx (recorded on MSVC: %016llx; not compared here)", o.name, got, want);
#endif
  }
  return c.ok;
}

// ---- T13-T18: AutoMix v4 (mid and high bands, stereo width, echo, outRate, loudness hold) ----------

void flatEnv(Envelope& e, double v, double durMs) {
  pushPoint(e, 0, v);
  pushPoint(e, durMs, v);
}

// |H| of the analogue prototypes at the pre-warped frequency: what the RBJ biquads must measure.
double peakMagnitude(double f, double f0, double q, double db, double sr) {
  const double A = std::pow(10.0, db / 40.0);
  const std::complex<double> s(0, std::tan(kPi * f / sr) / std::tan(kPi * f0 / sr));
  return std::abs((s * s + s * (A / q) + 1.0) / (s * s + s / (A * q) + 1.0));
}

double highShelfMagnitude(double f, double f0, double db, double sr) {
  const double A = std::pow(10.0, db / 40.0);
  const std::complex<double> s(0, std::tan(kPi * f / sr) / std::tan(kPi * f0 / sr));
  const double k = std::sqrt(A) * std::sqrt(2.0);  // shelf slope 1
  return std::abs(A * (A * s * s + k * s + 1.0) / (s * s + k * s + A));
}

bool testT13() {
  Check c;
  std::string err;
  enum Band { kLow, kMid, kHigh };
  struct Case {
    const char* name;
    Envelope MixPlanData::*env;
    Band band;
    bool incoming;
    double db;
  } cases[] = {{"outLowDb", &MixPlanData::outLowDb, kLow, false, -12},  {"inLowDb", &MixPlanData::inLowDb, kLow, true, 6},
               {"outMidDb", &MixPlanData::outMidDb, kMid, false, -12},  {"inMidDb", &MixPlanData::inMidDb, kMid, true, 6},
               {"outHighDb", &MixPlanData::outHighDb, kHigh, false, -12}, {"inHighDb", &MixPlanData::inHighDb, kHigh, true, 6}};
  for (const Case& k : cases) {
    auto target = [&](double f) {
      if (k.band == kLow) return linToDb(shelfMagnitude(f, 200.0, k.db, kRate));
      if (k.band == kMid) return linToDb(peakMagnitude(f, 1000.0, 0.5, k.db, kRate));
      return linToDb(highShelfMagnitude(f, 3500.0, k.db, kRate));
    };
    // A probe tone where the band does next to nothing measures whatever broadband factor the
    // loudness hold applies, so the band's own gain can be read on top of it.
    const double probe = k.band == kLow ? 15000.0 : (k.band == kMid ? 20.0 : 40.0);
    Buf src = silence(static_cast<int64_t>(msToFrames(4000)));
    const double freqs[] = {probe, 60.0, 1000.0, 10000.0};
    for (double f : freqs) addSine(src, f, 0.08, f * 0.001);
    MixPlanData p = basePlan(MixType::kBeat);
    flatEnv(p.*(k.env), k.db, 4000);
    if (k.incoming) flatEnv(p.inGain, 1.0, 4000);
    Buf out;
    if (!render(p, k.incoming ? nullptr : &src, k.incoming ? &src : nullptr, &out, &err)) {
      c.expect(false, "%s: render failed: %s", k.name, err.c_str());
      continue;
    }
    auto gainDb = [&](double f) { return linToDb(toneAmplitude(out, f, 2000, 1000) / 0.08); };
    const double factor = gainDb(probe) - target(probe);
    double got[3], want[3];
    bool ok = true;
    for (int i = 0; i < 3; ++i) {
      const double f = freqs[i + 1];
      got[i] = gainDb(f) - factor;
      want[i] = target(f);
      const bool centre = (k.band == kLow && i == 0) || (k.band == kMid && i == 1) || (k.band == kHigh && i == 2);
      ok = ok && std::fabs(got[i] - want[i]) <= (centre ? 0.5 : 1.0);
    }
    c.expect(ok, "%s %+.0f dB: 60 Hz %.2f (RBJ %.2f), 1 kHz %.2f (%.2f), 10 kHz %.2f (%.2f) dB; broadband factor %+.2f dB", k.name,
             k.db, got[0], want[0], got[1], want[1], got[2], want[2], factor);
  }
  return c.ok;
}

bool testT14() {
  Check c;
  std::string err;
  // A centred voice (300 Hz, both channels) over a side signal (2 kHz, opposite phases).
  Buf A = silence(static_cast<int64_t>(msToFrames(4000)));
  addSine(A, 300.0, 0.2);
  for (int64_t i = 0; i < frames(A); ++i) {
    const float s = static_cast<float>(0.2 * std::sin(2 * kPi * 2000.0 * static_cast<double>(i) / kRate));
    A[static_cast<size_t>(2 * i)] += s;
    A[static_cast<size_t>(2 * i + 1)] -= s;
  }
  for (const double w : {0.5, 0.0}) {
    MixPlanData p = basePlan(MixType::kBeat);
    flatEnv(p.outWidth, w, 3000);
    Buf out;
    if (!render(p, &A, nullptr, &out, &err)) {
      c.expect(false, "render failed: %s", err.c_str());
      return false;
    }
    Buf mid = out, side = out;
    for (int64_t i = 0; i < frames(out); ++i) {
      const float l = out[static_cast<size_t>(2 * i)], r = out[static_cast<size_t>(2 * i + 1)];
      mid[static_cast<size_t>(2 * i)] = 0.5f * (l + r);
      side[static_cast<size_t>(2 * i)] = 0.5f * (l - r);
    }
    const double m = linToDb(toneAmplitude(mid, 300.0, 1500, 1000) / 0.2);
    const double s = linToDb(toneAmplitude(side, 2000.0, 1500, 1000) / 0.2);
    const bool sideOk = w > 0 ? std::fabs(s - linToDb(w)) <= 0.05 : s <= -90.0;
    c.expect(std::fabs(m) <= 0.05 && sideOk, "width %.1f: the centre at %+.3f dB, the side at %.2f dB (want %.2f)", w, m, s,
             w > 0 ? linToDb(w) : -120.0);
  }
  return c.ok;
}

double peakIn(const Buf& b, double fromMs, double toMs) {
  double p = 0;
  for (int64_t i = static_cast<int64_t>(msToFrames(fromMs)); i < std::min<int64_t>(frames(b), static_cast<int64_t>(msToFrames(toMs))); ++i)
    p = std::max(p, static_cast<double>(std::fabs(b[static_cast<size_t>(2 * i)])));
  return p;
}

bool testT15() {
  Check c;
  std::string err;
  const double echoMs = 300, end = 3000;
  // One click at 500 ms; the song is cut right after it, the echo goes on alone.
  const Buf A = clickTrack(1.0, 500.0, 4000);
  MixPlanData p = basePlan(MixType::kBeat);
  p.echoMs = echoMs;
  p.echoFeedback = 0.45;
  pushPoint(p.outGain, 0, 1.0);
  pushPoint(p.outGain, 600, 1.0);
  pushPoint(p.outGain, 605, 0.0);
  pushPoint(p.outEcho, 0, 1.0);
  pushPoint(p.outEcho, 600, 1.0);
  pushPoint(p.outEcho, 605, 0.0);
  pushPoint(p.outEcho, end, 0.0);
  Buf out;
  if (!render(p, &A, nullptr, &out, &err)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  const double d0 = detectClickMs(out, 500, 30);
  double prev = peakIn(out, 495, 510), worstT = 0;
  bool falling = true, found = true;
  for (int k = 1; k <= 5; ++k) {
    const double e = d0 + k * echoMs;
    const double d = detectClickMs(out, e, 30);
    found = found && d >= 0;
    worstT = std::max(worstT, std::fabs(d - e));
    const double pk = peakIn(out, e - 10, e + 15);
    falling = falling && pk < prev && pk > 0;
    c.note("repeat %d at %.3f ms (expected %.3f), peak %.1f dBFS", k, d, e, linToDb(pk));
    prev = pk;
  }
  c.expect(found && worstT <= 1.0, "repeats sit at k * %.0f ms within %.3f ms (limit 1)", echoMs, worstT);
  c.expect(falling, "every repeat is lower than the one before, and the echo is not scaled by outGain");
  const double tail = linToDb(peakIn(out, end - 5, end) / peakIn(out, 495, 510));
  c.expect(tail <= -60.0, "at the mix end the echo is %.1f dB under the source (limit -60)", tail);

  // A long, hot echo that would still ring at the mix end is faded over the last 50 ms; a constant
  // (DC) source leaves no DC in the repeats.
  MixPlanData q = basePlan(MixType::kBeat);
  q.echoMs = 100;
  q.echoFeedback = 0.9;
  flatEnv(q.outGain, 0.0, 2000);
  flatEnv(q.outEcho, 1.0, 2000);
  const Buf tone = sine(1000.0, 0.1, 3000);
  if (!render(q, &tone, nullptr, &out, &err)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  const double body = peakIn(out, 1800, 1900), last = peakIn(out, 1999, 2000);
  c.expect(body > 0.05 && last <= body * 0.03, "the wet rings at %.1f dBFS and is faded to %.1f dBFS in the last ms", linToDb(body), linToDb(last));
  c.expect(maxSecondDifference(out, 96, frames(out)) <= 2.0 * maxSecondDifference(out, static_cast<int64_t>(msToFrames(1500)), static_cast<int64_t>(msToFrames(1900))),
           "the fade does not click");
  Buf dc = silence(static_cast<int64_t>(msToFrames(3000)));
  for (float& v : dc) v = 0.2f;
  q.echoFeedback = 0.45;
  if (!render(q, &dc, nullptr, &out, &err)) {
    c.expect(false, "render failed: %s", err.c_str());
    return false;
  }
  double sum = 0;
  int n = 0;
  for (int64_t i = static_cast<int64_t>(msToFrames(1000)); i < static_cast<int64_t>(msToFrames(1500)); ++i, ++n) sum += out[static_cast<size_t>(2 * i)];
  c.expect(std::fabs(sum / n) <= 1e-4, "a DC source leaves %.6f of DC in the repeats (limit 0.0001)", sum / n);
  return c.ok;
}

// Renders a variable-rate plan the way the sink does: A arrives in pieces of `pushSizes`, and
// everything that is ready is pulled after each.
bool renderLive(const MixPlanData& plan, const Buf& a, const Buf* b, const std::vector<int>& pushSizes, Buf* out, std::string* err) {
  MixRenderer r;
  const Buf empty;
  const Buf& bb = b != nullptr ? *b : empty;
  if (!r.prepare(plan, bb.data(), frames(bb), RenderOptions(), err) || !r.variableRate()) return false;
  const int64_t lat = r.latencyFrames(), total = r.mixFrames() + lat;
  std::vector<float> chunk(2 * 2048), all;
  int64_t fed = 0, got = 0;
  size_t i = 0;
  while (got < total) {
    const int n = pushSizes[i++ % pushSizes.size()];
    const bool have = fed + n <= frames(a);
    r.push(have ? a.data() + 2 * fed : nullptr, n);
    fed += n;
    for (;;) {
      const int k = r.pull(chunk.data(), static_cast<int>(std::min<int64_t>(2048, total - got)));
      if (k <= 0) break;
      all.insert(all.end(), chunk.begin(), chunk.begin() + 2 * k);
      got += k;
    }
    if (fed > total * 3) return false;
  }
  out->assign(all.begin() + static_cast<std::ptrdiff_t>(2 * lat), all.end());
  return true;
}

MixPlanData liveRatePlan(double rate) {
  MixPlanData p = basePlan(MixType::kBeat);
  pushPoint(p.outRate, 0, 1.0);
  pushPoint(p.outRate, 1000, 1.0);
  pushPoint(p.outRate, 3000, rate);
  pushPoint(p.outRate, 4000, rate);
  return p;
}

bool testT16() {
  Check c;
  std::string err;
  const MixPlanData p = liveRatePlan(0.93);
  const Buf A = hotSignal(31, 8000);

  MixRenderer r;
  if (!r.prepare(p, nullptr, 0, RenderOptions(), &err)) {
    c.expect(false, "prepare failed: %s", err.c_str());
    return false;
  }
  c.expect(r.variableRate(), "a plan with a non-unity outRate has a variable rate");
  const int64_t first = r.neededInput(1), block = r.neededInput(256);
  c.note("priming: the first output frame needs %lld frames of A (%.1f ms), the first block of 256 needs %lld", static_cast<long long>(first),
         first * 1000.0 / kRate, static_cast<long long>(block));
  std::vector<float> out(2 * 4096);
  int early = 0, atNeed = 0;
  std::vector<float> in(static_cast<size_t>(2 * block), 0.1f);
  g_allocs = 0;
  g_countAllocs = true;
  r.push(in.data(), static_cast<int>(block - 1));
  early = r.pull(out.data(), 256);
  r.push(in.data(), 1);
  atNeed = r.pull(out.data(), 256);
  for (int i = 0; i < 400; ++i) {
    r.push(A.data() + 2 * 200 * i, 200);
    while (r.pull(out.data(), 2048) > 0) {
    }
  }
  g_countAllocs = false;
  c.expect(first > 4000 && first < block && early == 0 && atNeed == 256, "pull gives nothing until %lld frames are in (%d), then the block (%d)",
           static_cast<long long>(block), early, atNeed);
  c.expect(g_allocs == 0, "%ld allocations in push/pull, priming included (limit 0)", g_allocs);

  // Push sizes do not change a bit of the output, and it is renderMix()'s.
  Buf whole, pieces, ones;
  const bool ok = render(p, &A, nullptr, &whole, &err) && renderLive(p, A, nullptr, {1000, 1, 2048, 333}, &pieces, &err) &&
                  renderLive(p, A, nullptr, {7}, &ones, &err);
  c.expect(ok && whole.size() == pieces.size() && whole.size() == ones.size() && !whole.empty() &&
               std::memcmp(whole.data(), pieces.data(), whole.size() * sizeof(float)) == 0 &&
               std::memcmp(whole.data(), ones.data(), whole.size() * sizeof(float)) == 0,
           "the output does not depend on the push sizes and equals renderMix()");

  // The seam at t = 0: the dry song crossfades into the stretched one, time aligned.
  struct Seam {
    const char* name;
    Buf a;
  } seams[] = {{"440 Hz", sine(440.0, 0.5, 8000)}, {"noise", programmeNoise(91, 8000, 0.5)}};
  for (const Seam& s : seams) {
    Buf o;
    if (!render(p, &s.a, nullptr, &o, &err)) {
      c.expect(false, "%s: render failed: %s", s.name, err.c_str());
      continue;
    }
    const std::vector<double> src = bandpass(s.a, 20, 20000);
    Buf diff = o;
    for (int64_t i = 0; i < 2 * static_cast<int64_t>(msToFrames(200)); ++i) diff[static_cast<size_t>(i)] -= s.a[static_cast<size_t>(i)];
    const std::vector<double> d = bandpass(diff, 20, 20000);
    double worst = -200;
    for (double t = 0; t < 100; t += 10) {
      const int64_t a0 = static_cast<int64_t>(msToFrames(t)), a1 = static_cast<int64_t>(msToFrames(t + 10));
      worst = std::max(worst, linToDb(rmsOf(d, a0, a1) / std::max(1e-9, rmsOf(src, 0, static_cast<int64_t>(msToFrames(100))))));
    }
    const double sdIn = maxSecondDifference(s.a, 96, static_cast<int64_t>(msToFrames(200)));
    const double sdOut = maxSecondDifference(o, 96, static_cast<int64_t>(msToFrames(200)));
    c.expect(std::fabs(o[0] - s.a[0]) < 1e-6 && worst <= -20.0 && sdOut <= 1.2 * sdIn,
             "%s: starts on the input's first sample, the first 100 ms differ from it by at most %.1f dB (limit -20), second difference %.3fx (limit 1.2)",
             s.name, worst, sdOut / sdIn);
  }

  // A ends early: silence follows, nothing blows up, and renderMix() reports the whole mix.
  {
    const Buf shortA = sine(440.0, 0.5, 2000);
    Buf o;
    bool fine = render(liveRatePlan(1.12), &shortA, nullptr, &o, &err);
    for (float v : o) fine = fine && std::isfinite(v);
    c.expect(fine && frames(o) == static_cast<int64_t>(msToFrames(4000)) && peakIn(o, 3000, 4000) < 1e-4,
             "A ends at 2 s of a 4 s mix at rate 1.12: the rest is silence (peak %.6f)", peakIn(o, 3000, 4000));
  }
  return c.ok;
}

// The B blend of docs/PLAN-automix-v4.md as the planner (V4-P) builds it: one tempo curve for both
// songs, EQ on three bands, a swap on the middle downbeat, an echo on A's last beats.
struct V4Plan {
  MixPlanData plan;
  double overlapMs = 0, beatMs = 0;
};

V4Plan makeV4Plan(double bpmA, double bpmB, int beats = 32) {
  V4Plan v;
  const double D = beats * 60000.0 / ((bpmA + bpmB) / 2.0);
  v.overlapMs = D;
  v.beatMs = 60000.0 / bpmB;
  const double swap = 0.5 * D, one = 60000.0 / ((bpmA + bpmB) / 2.0);
  MixPlanData& p = v.plan;
  p = basePlan(MixType::kBeat);
  p.handoffMs = std::round(swap);
  auto env = [](Envelope& e, std::initializer_list<std::pair<double, double>> pts) {
    for (const auto& q : pts) pushPoint(e, q.first, q.second);
  };
  env(p.outRate, {{0, 1.0}, {0.2 * D, 1.0}, {0.8 * D, bpmB / bpmA}, {D, bpmB / bpmA}});
  env(p.inRate, {{0, bpmA / bpmB}, {0.2 * D, bpmA / bpmB}, {0.8 * D, 1.0}, {D, 1.0}});
  auto smooth = [](double x) {
    x = std::min(1.0, std::max(0.0, x));
    return 3 * x * x - 2 * x * x * x;
  };
  for (int i = 0; i <= 32; ++i) {
    const double u = i / 32.0;
    pushPoint(p.outGain, u * D, i == 32 ? 0.0 : std::cos(kPi / 2 * smooth((u - 0.5) / 0.5)));
    pushPoint(p.inGain, u * D, std::sin(kPi / 2 * smooth(u / 0.55)));
  }
  env(p.outLowDb, {{0, 0}, {swap - one, 0}, {swap, -30}});
  env(p.inLowDb, {{0, -30}, {swap - one, -30}, {swap, 0}});
  env(p.outMidDb, {{0, 0}, {0.25 * D, 0}, {swap, -5}, {D, -5}});
  env(p.inMidDb, {{0, -6}, {0.2 * D, -6}, {swap, 0}});
  env(p.inHighDb, {{0, -4}, {0.25 * D, 0}});
  env(p.outHighDb, {{0, 0}, {0.5 * D, 0}, {0.85 * D, -10}, {D, -10}});
  p.echoMs = v.beatMs;
  env(p.outEcho, {{0, 0}, {D - 2 * one, 0}, {D - 0.5 * one, 0.35}, {D, 0}, {D + 8 * one, 0}});
  return v;
}

bool testT17() {
  Check c;
  std::string err;
  for (const double bpmB : {93.0, 112.0}) {
    const double bpmA = 100.0;
    const V4Plan v = makeV4Plan(bpmA, bpmB);
    MixPlanData flat = basePlan(MixType::kBeat);
    flat.outRate = v.plan.outRate;
    flat.inRate = v.plan.inRate;
    flatEnv(flat.inGain, 1.0, v.overlapMs);
    const double trackMs = v.overlapMs * 1.2 + 3000;
    const Buf A = clickTrack(bpmA, 0, trackMs), B = clickTrack(bpmB, 0, trackMs);
    Buf outA, outB;
    if (!render(flat, &A, nullptr, &outA, &err) || !render(flat, nullptr, &B, &outB, &err)) {
      c.expect(false, "render failed: %s", err.c_str());
      return false;
    }
    const RateOracle oracle(flat.outRate, v.overlapMs + 100);
    double worst = 0, worstGrid = 0;
    int beats = 0;
    for (int k = 1; k < 32; ++k) {
      const double e = oracle.outputAt(k * 60000.0 / bpmA);
      if (e > v.overlapMs - 60) break;
      const double dA = detectClickMs(outA, e, 40), dB = detectClickMs(outB, e, 40);
      if (dA < 0 || dB < 0) {
        c.expect(false, "beat %d not found (A %.2f B %.2f)", k, dA, dB);
        continue;
      }
      ++beats;
      worst = std::max(worst, std::fabs(dA - dB));
      worstGrid = std::max(worstGrid, std::fabs(dA - e));
      if (verbose()) std::printf("      beat %d: A %.3f B %.3f expected %.3f\n", k, dA, dB, e);
    }
    c.expect(beats >= 30 && worst <= 5.0, "100 and %.0f BPM on one tempo curve: %d beats, A against B at most %.3f ms apart (limit 5); A against the curve %.3f ms",
             bpmB, beats, worst, worstGrid);
  }

  for (const double bpmB : {93.0, 112.0}) {
    const V4Plan v = makeV4Plan(100.0, bpmB);
    Buf A = programmeNoise(71, v.overlapMs * 1.3 + 4000, 1.0), B = programmeNoise(73, v.overlapMs * 1.3 + 8000, 1.0);
    normaliseLufs(A, -14);
    normaliseLufs(B, -14);
    Buf mix;
    if (!render(v.plan, &A, &B, &mix, &err)) {
      c.expect(false, "render failed: %s", err.c_str());
      return false;
    }
    const Momentary m = momentary(mix);
    double worst = 0, lo = 99, hi = -99;
    int blocks = 0;
    for (size_t i = 0; i < m.lufs.size() && m.startMs[i] + 400.0 <= v.overlapMs; ++i, ++blocks) {
      worst = std::max(worst, std::fabs(m.lufs[i] + 14.0));
      lo = std::min(lo, m.lufs[i]);
      hi = std::max(hi, m.lufs[i]);
      if (verbose() && i % 5 == 0) std::printf("      v4 momentary at %.1f s: %.2f LUFS\n", m.startMs[i] / 1000.0, m.lufs[i]);
    }
    c.expect(blocks > 150 && worst <= 1.0, "100/%.0f v4 blend: %d momentary blocks over %.1f s, %.2f..%.2f LUFS, worst %.2f LU from -14 (limit 1.0)", bpmB, blocks,
             v.overlapMs / 1000, lo, hi, worst);

    const Buf hotA = hotSignal(7, v.overlapMs * 1.3 + 4000), hotB = hotSignal(11, v.overlapMs * 1.3 + 8000);
    Buf out;
    bool ok = render(v.plan, &hotA, &hotB, &out, &err);
    for (float x : out) ok = ok && std::isfinite(x);
    const double tp = truePeakLinear(out);
    c.expect(ok && tp <= dbToLin(-1.0), "100/%.0f v4 blend: hot inputs, true peak %.3f dBTP (limit -1.0), all samples finite", bpmB, linToDb(tp));

    const Buf sa = sine(440.0, 0.5, v.overlapMs * 1.3 + 4000), sb = sine(660.0, 0.5, v.overlapMs * 1.3 + 8000);
    Buf tone;
    if (render(v.plan, &sa, &sb, &tone, &err)) {
      const int64_t n = frames(tone), from = 96;
      const double a = maxSecondDifference(sa, from, n), b = maxSecondDifference(sb, from, n);
      const double sdIn = std::sqrt(a * a + b * b), sdOut = maxSecondDifference(tone, from, n);
      c.expect(sdOut <= 1.2 * sdIn, "100/%.0f v4 blend: second difference %.6f vs inputs %.6f = %.3fx (limit 1.2x)", bpmB, sdOut, sdIn, sdOut / sdIn);
    } else {
      c.expect(false, "render failed: %s", err.c_str());
    }
  }

  // Speed of the heaviest plan: two stretchers, three bands a side, sweeps, width and echo.
  {
    V4Plan v = makeV4Plan(100.0, 93.0);
    const double D = v.overlapMs;
    flatEnv(v.plan.outWidth, 0.7, D);
    flatEnv(v.plan.outHpHz, 120, D);
    flatEnv(v.plan.outLpHz, 9000, D);
    flatEnv(v.plan.inHpHz, 40, D);
    const Buf A = hotSignal(81, D * 1.3 + 4000), B = hotSignal(82, D * 1.3 + 8000);
    MixRenderer r;
    if (!r.prepare(v.plan, B.data(), frames(B), RenderOptions(), &err)) {
      c.expect(false, "prepare failed: %s", err.c_str());
      return false;
    }
    std::vector<float> out(2 * 2048);
    const int64_t total = r.mixFrames() + r.latencyFrames();
    int64_t fed = 0, got = 0;
    g_allocs = 0;
    g_countAllocs = true;
    const auto t0 = std::chrono::steady_clock::now();
    while (got < total) {
      r.push(fed + 1024 <= frames(A) ? A.data() + 2 * fed : nullptr, 1024);
      fed += 1024;
      int k;
      while ((k = r.pull(out.data(), static_cast<int>(std::min<int64_t>(2048, total - got)))) > 0) got += k;
      if (fed > 3 * total) break;
    }
    const auto t1 = std::chrono::steady_clock::now();
    g_countAllocs = false;
    const double secs = std::chrono::duration<double>(t1 - t0).count();
    c.note("heaviest v4 plan: %.1f s of mix in %.3f s = %.1fx real time on this host (unmeasured on a phone)", total / static_cast<double>(kRate),
           secs, total / static_cast<double>(kRate) / secs);
    c.expect(got == total && g_allocs == 0, "%ld allocations in the render loop (limit 0)", g_allocs);
  }
  return c.ok;
}

bool testT18() {
  Check c;
  std::string err;
  // A alone at gain 1 under a v4 plan with flat bands: the loudness factor is exactly 1.
  {
    Buf A = programmeNoise(61, 3000, 0.4);
    MixPlanData p = basePlan(MixType::kBeat);
    flatEnv(p.outMidDb, 0.0, 2000);
    flatEnv(p.inGain, 0.0, 2000);
    Buf out;
    const bool ok = render(p, &A, &A, &out, &err);
    c.expect(ok && !out.empty() && std::memcmp(out.data(), A.data(), out.size() * sizeof(float)) == 0,
             "A alone at gain 1 is bit-identical to its input");
  }
  Buf A = programmeNoise(63, 14000, 1.0), B = programmeNoise(65, 14000, 1.0);
  normaliseLufs(A, -14);
  normaliseLufs(B, -14);
  // Two songs both at full gain: the sum is held at one song's power.
  {
    MixPlanData p = basePlan(MixType::kBeat);
    flatEnv(p.inMidDb, 0.0, 8000);
    flatEnv(p.inGain, 1.0, 8000);
    Buf out;
    if (render(p, &A, &B, &out, &err)) {
      const double l = integratedLufs(out);
      c.expect(std::fabs(l + 14.0) <= 0.5, "two songs at -14 LUFS and gain 1 sum to %.2f LUFS (limit -14 +-0.5)", l);
    } else {
      c.expect(false, "render failed: %s", err.c_str());
    }
    // ... and no further than 4 dB up.
    MixPlanData q = basePlan(MixType::kBeat);
    flatEnv(q.inMidDb, 0.0, 4000);
    flatEnv(q.outGain, 0.2, 4000);
    if (render(q, &A, nullptr, &out, &err)) {
      const double g = linToDb(peakIn(out, 1000, 3000) / peakIn(A, 1000, 3000) / 0.2);
      c.expect(std::fabs(g - 4.0) <= 0.01, "a quiet stretch is lifted by %.3f dB (the +4 dB clamp)", g);
    } else {
      c.expect(false, "render failed: %s", err.c_str());
    }
  }
  // The end: A gone, the level offset released. The factor is 1 and the release is left alone.
  for (const double levelDb : {3.0, -3.0}) {
    MixPlanData p = basePlan(MixType::kBeat);
    p.levelDb = levelDb;
    pushPoint(p.outGain, 0, 1.0);
    pushPoint(p.outGain, 4000, 0.0);
    pushPoint(p.inGain, 0, 0.0);
    pushPoint(p.inGain, 4000, 1.0);
    pushPoint(p.inGain, 6000, dbToLin(-levelDb), Curve::kExp);
    pushPoint(p.inGain, 9000, dbToLin(-levelDb));
    pushPoint(p.inMidDb, 0, -6.0);
    pushPoint(p.inMidDb, 2000, 0.0);
    Buf out;
    if (!render(p, &A, &B, &out, &err)) {
      c.expect(false, "render failed: %s", err.c_str());
      continue;
    }
    double worst = 0;
    for (double t : {4100.0, 5000.0, 7000.0, 8500.0}) {
      for (int64_t i = static_cast<int64_t>(msToFrames(t)); i < static_cast<int64_t>(msToFrames(t + 100)); ++i) {
        const double want = B[static_cast<size_t>(2 * i)] * envelopeValue(p.inGain, i * 1000.0 / kRate, 0) * dbToLin(levelDb);
        worst = std::max(worst, std::fabs(out[static_cast<size_t>(2 * i)] - want));
      }
    }
    c.expect(worst <= 2e-3, "level %+.0f dB: after A is gone the mix is B on its release curve and nothing else (worst sample error %.5f)", levelDb, worst);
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
      {"T9", "F filter blend: sweeps, bass, loudness, peak, clicks", testT9},
      {"T10", "S phrase segue: no gap, no click", testT10},
      {"T11", "Apple-length B and F (32 beats / 8 bars): beat error, loudness, true peak, no click", testT11},
      {"T12", "old plans render bit-identically to before v4", testT12},
      {"T13", "three-band EQ: each band against its RBJ target", testT13},
      {"T14", "outgoing stereo width", testT14},
      {"T15", "echo send: timing, decay, fade at the end, no DC", testT15},
      {"T16", "outRate: push/pull, priming, seam, allocations, A ending early", testT16},
      {"T17", "shared tempo curve: beats, loudness, true peak, clicks, speed", testT17},
      {"T18", "loudness hold: 1 at the start and the end, unit power between", testT18},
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
