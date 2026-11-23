// Host tests of the polyphase resampler (packages/just_audio/android/src/main/cpp/resampler.h),
// run by `mix_render --resampler-test`. The same code the sink and the region decoder run on the
// phone, measured with signals whose answer is known:
//
//   R1 passband      a tone anywhere up to 0.9 of the lower Nyquist keeps its level within 0.01 dB
//   R2 stopband      what lies above the lower Nyquist (aliases when going down, images when going
//                    up) ends up at least 90 dB below the tone
//   R3 alignment     the output is the input signal at the new sample times: no group delay, and
//                    the waveform matches an ideally generated one to -90 dB
//   R4 chunking      pushing the input in odd-sized pieces gives bit-for-bit the one-shot output
//   R5 length/unity  output lengths follow the ratio; equal rates copy the input untouched
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "resampler.h"

namespace {

constexpr double kPi = 3.14159265358979323846;

struct Reporter {
  int ran = 0;
  int passed = 0;
  void check(bool ok, const std::string& name, const std::string& detail) {
    ++ran;
    if (ok) ++passed;
    std::printf("%s %s: %s\n", ok ? "PASS" : "FAIL", name.c_str(), detail.c_str());
  }
};

// A stereo tone (right channel in antiphase so a channel mix-up shows).
std::vector<float> tone(double freq, int rate, int64_t frames, double amp = 0.5, double phase = 0.0) {
  std::vector<float> v(static_cast<size_t>(frames) * 2);
  for (int64_t i = 0; i < frames; ++i) {
    const float s = static_cast<float>(amp * std::sin(2.0 * kPi * freq * static_cast<double>(i) / rate + phase));
    v[static_cast<size_t>(2 * i)] = s;
    v[static_cast<size_t>(2 * i + 1)] = -s;
  }
  return v;
}

// Resamples everything in one call, plus the flush. Returns the stereo output.
std::vector<float> convert(const std::vector<float>& in, int src, int dst) {
  minemix::StereoResampler r;
  std::string err;
  if (!r.configure(src, dst, &err)) {
    std::printf("configure %d -> %d failed: %s\n", src, dst, err.c_str());
    return {};
  }
  const int64_t nIn = static_cast<int64_t>(in.size() / 2);
  std::vector<float> out(2 * static_cast<size_t>(r.maxOutputFrames(nIn) + r.maxOutputFrames(r.latencyInputFrames()) + 4));
  const int64_t a = r.process(in.data(), nIn, out.data(), r.maxOutputFrames(nIn));
  const int64_t b = r.flush(out.data() + 2 * a, r.maxOutputFrames(r.latencyInputFrames()));
  out.resize(2 * static_cast<size_t>(a + b));
  return out;
}

// Amplitude of `freq` in channel 0 of x[from, to), via a Hann-windowed single-bin DFT.
double amplitudeAt(const std::vector<float>& x, int rate, double freq, int64_t from, int64_t to) {
  double re = 0, im = 0, wsum = 0;
  const int64_t n = to - from;
  for (int64_t i = 0; i < n; ++i) {
    const double w = 0.5 - 0.5 * std::cos(2.0 * kPi * static_cast<double>(i) / static_cast<double>(n - 1));
    const double ph = 2.0 * kPi * freq * static_cast<double>(from + i) / rate;
    const double s = x[static_cast<size_t>(2 * (from + i))];
    re += w * s * std::cos(ph);
    im += w * s * std::sin(ph);
    wsum += w;
  }
  return 2.0 * std::sqrt(re * re + im * im) / wsum;
}

double db(double ratio) { return 20.0 * std::log10(std::max(ratio, 1e-12)); }

struct Pair {
  int src, dst;
};

void passband(Reporter& rep) {
  const Pair pairs[] = {{44100, 48000}, {48000, 44100}, {48000, 96000}, {96000, 48000}, {32000, 48000}, {22050, 44100}};
  for (const Pair& p : pairs) {
    const double nyq = 0.5 * std::min(p.src, p.dst);
    double worst = 0.0;
    double worstAt = 0.0;
    for (double frac : {0.03, 0.2, 0.45, 0.7, 0.85, 0.9}) {
      const double f = frac * nyq;
      const int64_t n = p.src * 2;  // two seconds
      const std::vector<float> out = convert(tone(f, p.src, n, 0.5), p.src, p.dst);
      const int64_t m = static_cast<int64_t>(out.size() / 2);
      const int64_t margin = 2000;
      const double amp = amplitudeAt(out, p.dst, f, margin, m - margin);
      const double err = std::fabs(db(amp / 0.5));
      if (err > worst) {
        worst = err;
        worstAt = f;
      }
    }
    char buf[160];
    std::snprintf(buf, sizeof buf, "%d -> %d: worst level error %.5f dB at %.0f Hz (limit 0.01)", p.src, p.dst, worst, worstAt);
    rep.check(worst <= 0.01, "R1 passband", buf);
  }
}

void stopband(Reporter& rep) {
  struct Case {
    int src, dst;
    double tone;   // input tone, Hz
    double image;  // where its alias / image lands in the output, Hz
    const char* what;
  };
  const Case cases[] = {
      {48000, 44100, 23000.0, 21100.0, "alias of 23 kHz"},
      {48000, 44100, 23900.0, 20200.0, "alias of 23.9 kHz"},
      {44100, 48000, 15000.0, 18900.0, "image of 15 kHz at 44.1k - f folded"},
      {44100, 48000, 15000.0, 11100.0, "image of 15 kHz at 44.1k + f folded"},
      {48000, 96000, 20000.0, 28000.0, "image of 20 kHz at 48k - f"},
      {96000, 48000, 25000.0, 23000.0, "alias of 25 kHz"},
  };
  for (const Case& c : cases) {
    const int64_t n = c.src * 2;
    const std::vector<float> out = convert(tone(c.tone, c.src, n, 0.5), c.src, c.dst);
    const int64_t m = static_cast<int64_t>(out.size() / 2);
    const int64_t margin = 4000;
    const double leak = amplitudeAt(out, c.dst, c.image, margin, m - margin);
    const double rel = db(leak / 0.5);
    char buf[160];
    std::snprintf(buf, sizeof buf, "%d -> %d, %s at %.0f Hz: %.1f dB (limit -90)", c.src, c.dst, c.what, c.image, rel);
    rep.check(rel <= -90.0, "R2 stopband", buf);
  }
}

void alignment(Reporter& rep) {
  const Pair pairs[] = {{44100, 48000}, {48000, 44100}, {48000, 96000}, {32000, 48000}};
  for (const Pair& p : pairs) {
    const double f = 1000.0;
    const int64_t n = p.src;  // one second
    const double phase = 0.7;
    const std::vector<float> out = convert(tone(f, p.src, n, 0.5, phase), p.src, p.dst);
    const int64_t m = static_cast<int64_t>(out.size() / 2);
    double err = 0, ref = 0;
    for (int64_t j = 3000; j < m - 3000; ++j) {
      const double want = 0.5 * std::sin(2.0 * kPi * f * static_cast<double>(j) / p.dst + phase);
      const double d = out[static_cast<size_t>(2 * j)] - want;
      err += d * d;
      ref += want * want;
      const double dr = out[static_cast<size_t>(2 * j + 1)] + want;  // right is the antiphase copy
      err += dr * dr;
      ref += want * want;
    }
    const double rel = db(std::sqrt(err / ref));
    char buf[160];
    std::snprintf(buf, sizeof buf, "%d -> %d: waveform error %.1f dB vs the ideal tone (limit -90)", p.src, p.dst, rel);
    rep.check(rel <= -90.0, "R3 alignment", buf);
  }
}

void chunking(Reporter& rep) {
  const Pair pairs[] = {{44100, 48000}, {48000, 44100}, {48000, 96000}};
  for (const Pair& p : pairs) {
    std::vector<float> in = tone(440.0, p.src, p.src, 0.4);
    // Something less regular than a tone too.
    uint32_t s = 12345;
    for (float& v : in) {
      s ^= s << 13;
      s ^= s >> 17;
      s ^= s << 5;
      v += 0.05f * (static_cast<float>(s) / 2147483648.0f - 1.0f);
    }
    const std::vector<float> whole = convert(in, p.src, p.dst);

    minemix::StereoResampler r;
    std::string err;
    r.configure(p.src, p.dst, &err);
    std::vector<float> pieces;
    const int64_t total = static_cast<int64_t>(in.size() / 2);
    int64_t at = 0;
    int k = 0;
    const int sizes[] = {1, 7, 480, 1023, 4096, 33, 2};
    std::vector<float> tmp(2 * 20000);
    while (at < total) {
      const int64_t take = std::min<int64_t>(sizes[k++ % 7], total - at);
      const int64_t n = r.process(in.data() + 2 * at, take, tmp.data(), r.maxOutputFrames(take));
      pieces.insert(pieces.end(), tmp.begin(), tmp.begin() + 2 * n);
      at += take;
    }
    const int64_t tail = r.flush(tmp.data(), r.maxOutputFrames(r.latencyInputFrames()));
    pieces.insert(pieces.end(), tmp.begin(), tmp.begin() + 2 * tail);

    bool same = pieces.size() == whole.size();
    size_t firstDiff = 0;
    if (same) {
      for (size_t i = 0; i < whole.size(); ++i) {
        if (pieces[i] != whole[i]) {
          same = false;
          firstDiff = i;
          break;
        }
      }
    }
    char buf[160];
    std::snprintf(buf, sizeof buf, "%d -> %d: %zu vs %zu samples, first difference at %zu", p.src, p.dst, pieces.size(),
                  whole.size(), firstDiff);
    rep.check(same, "R4 chunking", buf);
  }
}

void lengths(Reporter& rep) {
  const Pair pairs[] = {{44100, 48000}, {48000, 44100}, {48000, 96000}, {22050, 48000}};
  for (const Pair& p : pairs) {
    const int64_t n = p.src * 3;
    const std::vector<float> out = convert(tone(500.0, p.src, n), p.src, p.dst);
    const double expect = static_cast<double>(n) * p.dst / p.src;
    const double got = static_cast<double>(out.size() / 2);
    char buf[160];
    std::snprintf(buf, sizeof buf, "%d -> %d: %.0f frames out, %.1f expected", p.src, p.dst, got, expect);
    rep.check(std::fabs(got - expect) <= 2.0, "R5 length", buf);
  }
  // Equal rates are a copy.
  const std::vector<float> in = tone(1234.0, 48000, 5000);
  const std::vector<float> out = convert(in, 48000, 48000);
  rep.check(out == in, "R5 unity", "48000 -> 48000 returns the input bit for bit");

  minemix::StereoResampler r;
  std::string err;
  rep.check(!r.configure(44100, 47999, &err) && !err.empty(), "R5 refuses an odd ratio", err);
  rep.check(!r.configure(100, 48000, &err), "R5 refuses a silly rate", "100 Hz is not audio");
}

}  // namespace

namespace mixtests {

int runResamplerTests() {
  Reporter rep;
  passband(rep);
  stopband(rep);
  alignment(rep);
  chunking(rep);
  lengths(rep);
  std::printf("%d of %d resampler tests passed\n", rep.passed, rep.ran);
  return rep.passed == rep.ran ? 0 : 1;
}

}  // namespace mixtests
