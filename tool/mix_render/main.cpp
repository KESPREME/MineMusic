// mix_render: host command line for the AutoMix native core (docs/PLAN-automix-v2.md).
//
//   mix_render --version
//   mix_render --self-test                     toolchain proof (P1a), exit 0 on success
//   mix_render render plan.json a.wav b.wav out.wav [--pcm16] [--block-ms N] [--interval-ms N]
//       plan.json  a MixPlan (lib/services/transition/mix_plan.dart toJson)
//       a.wav      the outgoing song from the takeover (frame 0 = takeoverMs)
//       b.wav      the incoming song from the cue (frame 0 = cueMs)
//       out.wav    exactly mixMs of mix (float32, or PCM16 with TPDF dither under --pcm16)
//   mix_render --test [T1 T2 ...]              the offline render tests T0-T18 (all by default)
//   mix_render --resampler-test                the sample-rate converter tests R1-R5
//
// Same sources and flags as libminemix (minemix_core.cmake), so a render that sounds right
// here is the render the phone makes.
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "minemix.h"
#include "mix_plan.h"
#include "mix_renderer.h"
#include "render_tests.h"
#include "wav.h"

namespace {

int usage(const char* argv0) {
  std::fprintf(stderr,
               "usage: %s --version | --self-test | --test [T1..T18] | --resampler-test\n"
               "       %s render plan.json a.wav b.wav out.wav [--pcm16] [--block-ms N] [--interval-ms N]\n",
               argv0, argv0);
  return 2;
}

bool readText(const std::string& path, std::string* out, std::string* err) {
  std::ifstream in(path, std::ios::binary);
  if (!in) {
    *err = "cannot open " + path;
    return false;
  }
  std::ostringstream ss;
  ss << in.rdbuf();
  *out = ss.str();
  return true;
}

int renderCommand(int argc, char** argv) {
  if (argc < 6) return usage(argv[0]);
  const std::string planPath = argv[2], aPath = argv[3], bPath = argv[4], outPath = argv[5];
  minemix::RenderOptions opt;
  bool pcm16 = false;
  for (int i = 6; i < argc; ++i) {
    if (std::strcmp(argv[i], "--pcm16") == 0) {
      pcm16 = true;
    } else if (std::strcmp(argv[i], "--block-ms") == 0 && i + 1 < argc) {
      opt.stretchBlockMs = std::atof(argv[++i]);
    } else if (std::strcmp(argv[i], "--interval-ms") == 0 && i + 1 < argc) {
      opt.stretchIntervalMs = std::atof(argv[++i]);
    } else {
      return usage(argv[0]);
    }
  }
  opt.pcm16Dither = pcm16;

  std::string err, planText;
  if (!readText(planPath, &planText, &err)) {
    std::fprintf(stderr, "%s\n", err.c_str());
    return 1;
  }
  minemix::MixPlanData plan;
  if (!minemix::parsePlanJson(planText, &plan, &err)) {
    std::fprintf(stderr, "%s: %s\n", planPath.c_str(), err.c_str());
    return 1;
  }
  wav::Data a, b;
  if (!wav::read(aPath, &a, &err) || !wav::read(bPath, &b, &err)) {
    std::fprintf(stderr, "%s\n", err.c_str());
    return 1;
  }
  if (a.sampleRate != b.sampleRate) {
    std::fprintf(stderr, "a.wav is %d Hz but b.wav is %d Hz: the renderer works at one device rate\n",
                 a.sampleRate, b.sampleRate);
    return 1;
  }
  opt.sampleRate = a.sampleRate;

  minemix::MixRenderer probe;
  if (!probe.prepare(plan, b.samples.data(), b.frames(), opt, &err)) {
    std::fprintf(stderr, "%s\n", err.c_str());
    return 1;
  }
  const int64_t frames = probe.mixFrames();
  std::vector<float> out(static_cast<size_t>(frames) * 2 + 2);
  minemix::RenderStats stats;
  const int64_t written = minemix::renderMix(plan, a.samples.data(), a.frames(), b.samples.data(), b.frames(), opt,
                                             out.data(), frames, &stats, &err);
  if (written < 0) {
    std::fprintf(stderr, "%s\n", err.c_str());
    return 1;
  }
  if (!wav::write(outPath, out.data(), written, opt.sampleRate, pcm16, &err)) {
    std::fprintf(stderr, "%s\n", err.c_str());
    return 1;
  }
  std::printf("rendered %lld frames (%.1f ms) at %d Hz, type %c, resumeMs %.3f, limiter latency %d frames, deepest limiter gain %.2f dB%s\n",
              static_cast<long long>(written), 1000.0 * static_cast<double>(written) / opt.sampleRate,
              opt.sampleRate, static_cast<char>(plan.type), stats.resumeMs, stats.latencyFrames,
              20.0 * std::log10(stats.lowestLimiterGain), stats.bExhausted ? ", B region ran out (zero padded)" : "");
  return 0;
}

}  // namespace

int main(int argc, char** argv) {
  if (argc >= 2 && std::strcmp(argv[1], "render") == 0) return renderCommand(argc, argv);
  if (argc >= 2 && std::strcmp(argv[1], "--resampler-test") == 0) return mixtests::runResamplerTests();
  if (argc >= 2 && std::strcmp(argv[1], "--test") == 0) {
    std::vector<std::string> only;
    for (int i = 2; i < argc; ++i) only.push_back(argv[i]);
    return mixtests::runAll(only);
  }

  bool wantVersion = false;
  for (int i = 1; i < argc; ++i) {
    if (std::strcmp(argv[i], "--version") == 0) {
      wantVersion = true;
    } else if (std::strcmp(argv[i], "--self-test") == 0) {
      // the default action
    } else {
      return usage(argv[0]);
    }
  }

  std::printf("%s\n", minemix::version());
  if (wantVersion) return 0;

  const minemix::SelfTestResult r = minemix::selfTest();
  std::printf("self-test: %s\n", r.detail.c_str());
  return r.ok ? 0 : 1;
}
