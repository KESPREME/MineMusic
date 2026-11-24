// The offline render tests T0-T11 (docs/PLAN-automix-v2.md section 4, T9-T10 from AM4-B, T11 from AM5-B), run by
// `mix_render --test`. Synthetic signals only: nothing is read from disk.
#pragma once

#include <string>
#include <vector>

namespace mixtests {

// Runs the named tests (e.g. "T1"), or all of them when `only` is empty. Prints one line
// per check with the measured values. Returns 0 when everything passed, 1 otherwise.
int runAll(const std::vector<std::string>& only);

// The polyphase resampler tests (resampler_tests.cpp), `mix_render --resampler-test`.
int runResamplerTests();

}  // namespace mixtests
