// mix_render: host command line for the AutoMix native core.
//
// P1a: runs the same self-test the phone runs (libminemix, JNI nativeSelfTest),
// so the toolchain and the vendored Signalsmith code are proven off-device.
// P1b grows this into `plan JSON + two WAVs in, WAV out` for the offline render
// tests T1-T8 in docs/PLAN-automix-v2.md section 4.
//
//   mix_render --version
//   mix_render [--self-test]      exit 0 on success, 1 on failure
#include <cstdio>
#include <cstring>

#include "minemix.h"

int main(int argc, char** argv) {
  bool wantVersion = false;
  for (int i = 1; i < argc; ++i) {
    if (std::strcmp(argv[i], "--version") == 0) {
      wantVersion = true;
    } else if (std::strcmp(argv[i], "--self-test") == 0) {
      // the default action
    } else {
      std::fprintf(stderr, "usage: %s [--version | --self-test]\n", argv[0]);
      return 2;
    }
  }

  std::printf("%s\n", minemix::version());
  if (wantVersion) return 0;

  const minemix::SelfTestResult r = minemix::selfTest();
  std::printf("self-test: %s\n", r.detail.c_str());
  return r.ok ? 0 : 1;
}
