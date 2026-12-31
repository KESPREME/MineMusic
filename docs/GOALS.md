# Project Goals

Status: DRAFT, baselines measured 2026-12-30, targets proposed. Awaiting the
owner's sign-off. Order is priority. Emulator numbers compare builds with each
other; only a phone says whether the app holds 120 Hz.

## Project goals

### G1 — The music never breaks

- **Metric:** silent gaps and stopped clocks across a run of mixed, skipped and offline songs
- **Baseline:** 0 gaps in the emulator recording of 2026-12-28 (correlation 1.000, 0 underruns)
- **Target:** 0, on the phone too, by the next release
- **Guardrail:** the full test suite stays green
- **Method:** the recording check in CONTEXT.md, "Native mixes on a real phone"; `flutter test`

### G2 — Every transition holds the display's rate

- **Metric:** 120 Hz share of the scripted transitions, and frames over 16.67 ms while playing
- **Baseline:** not yet measured on the phone with this build (2026-12-30: no phone connected)
- **Target:** 95 % or more, and 0 frames over 16.67 ms, by the next release
- **Guardrail:** skin temperature after ten minutes on Now Playing rises no more than it does today
- **Method:** `tool/perf/run_perf.ps1 -Fixture <song> -Label <name>`

### G3 — Nothing on screen is wrong or lost

- **Metric:** known races and dead ends (a page showing another page's songs, an empty page with no way on)
- **Baseline:** 4 found on the album and artist pages on 2026-12-30
- **Target:** 0 known, each closed with a test that fails without its fix
- **Guardrail:** no new analyzer issues (118 on 2026-12-28)
- **Method:** `flutter test`; `flutter analyze`

## Subsystem goals

### Album and artist pages → serves G2

- **Metric:** longest hold of the UI thread, and the worst single frame build, while five pages open
- **Baseline:** hold 781 to 2328 ms; build 24 to 135 ms (emulator, three runs, 2026-12-30)
- **Target:** hold under 170 ms (the emulator's own noise); build under 24 ms, in this round
- **Now:** hold 74 to 164 ms, met; build 15 to 34 ms, not met when an album opens (two quiet runs, 2026-12-30)
- **Guardrail:** scrolling: build p90 no worse than 3.8 ms with the song paused
- **Method:** `PERF_ONLY=open_artist,open_album,scroll_artist,scroll_album` build of `integration_test/perf_scenarios_test.dart`, `PERF_FRAMES` lines in the log

## Met goals

- none yet
