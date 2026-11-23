# Vendored third-party C++ (header-only, MIT)

Both libraries are copied unmodified from their upstream tags. Only the files the
Android and host builds actually include are kept (no tests, no web demo, no
vendor-specific FFT back-ends). Licence text sits next to each library.

| Directory | Upstream | Tag | Commit | Licence |
|---|---|---|---|---|
| `signalsmith-stretch/` | https://github.com/Signalsmith-Audio/signalsmith-stretch | `1.4.0` | `a670068d9aeb64913331d5cc29337b19a457a7df` (2026-09-25) | MIT, (c) 2022 Geraint Luff / Signalsmith Audio Ltd. |
| `signalsmith-linear/` | https://github.com/Signalsmith-Audio/linear | `0.6.4` | `de55e6a50ffcf6f8f43f649692d94691c7025151` (2026-09-25) | MIT, (c) 2025 Signalsmith Audio |

Notes

- `signalsmith-linear` is Signalsmith Stretch's only dependency (FFT + STFT). The
  upstream stretch `CMakeLists.txt` pins 0.6.4 for the 1.4.0 tag, which is what is
  vendored. The default portable FFT (`platform/fft-linear.h`) is used: no
  Accelerate/IPP/PFFFT/XSIMD/CMSIS back-end is compiled in.
- The header's own `version[]` constant reads `{1, 3, 2}` at the 1.4.0 tag
  (upstream did not bump it); the tag and commit above are the source of truth.
- `signalsmith-stretch/include/signalsmith-stretch/signalsmith-stretch.h` and the
  four wrappers under `signalsmith-linear/include/signalsmith-linear/` are
  upstream's one-line forwarding headers; they let `#include
  "signalsmith-linear/stft.h"` resolve with a single include directory.
- To update: re-clone the new tags, replace the files, change this table, run
  `tool/mix_render` (host self-test) and the Android build.
