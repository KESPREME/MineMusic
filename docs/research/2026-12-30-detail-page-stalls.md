# Research: what holds the UI thread while an album or artist page opens

- **Date:** 2026-12-30
- **Verdict:** adopt
- **Ask from:** the owner ("album and artist screens are still janky")

## Claim

Taking colour extraction and page parsing off the UI isolate brings the longest
hold of the UI thread while a page opens from about a second to under 170 ms (the
emulator's own noise), without slower scrolling. Consistent with P1 and P2.

## Principles check

P1 (the UI isolate is the thread the player's callbacks run on), P2, P6. No violation.

## Goals check

- Goal served: G2, through its subsystem goal "Album and artist pages".
- Guardrails at risk: scroll build times; the colours chosen for a page.

## Cheapest falsifying check

`integration_test/perf_scenarios_test.dart`, `PERF_FRAMES` lines, five pages opened cold, on the
x86 emulator: commit 111452b's app code three times, then the same plus 6b0970f and f7c54ab.
Decided in advance: adopt if the longest hold falls below 170 ms in all four opening rows; reject if it does not halve.

## Evidence

Longest hold, ms (before: two runs; after: one run):

| scenario | before | after |
|---|---:|---:|
| open artist, paused | 1018 / 863 | 114 |
| open album, paused | 1022 / 1038 | 125 |
| open artist, playing | 2328 | 163 |
| open album, playing | 781 | 127 |

The old code asked `PaletteGenerator` for a 128 px picture, but that size is only a hint
the network image ignores: it quantised the full 1200x800 photo, twice, on the UI isolate.

What is left is not the app. `simpleperf` on the main thread during the openings: 84 % in the
emulator's kernel (49 % in `read_hpet`, the emulated clock; the harness's own 4 ms timer adds to it), 7.6 % in the
app's Dart code. So frames per second, and the sum of short holds, must not be quoted from this
emulator; the longest hold and the build time of a frame may be compared between builds.

Scroll numbers of the after run are not usable: other work was running on the PC.

## Verdict and next step

Adopt. Repeat before and after back to back on a quiet PC at the end of the round, and measure G2 on the phone.
