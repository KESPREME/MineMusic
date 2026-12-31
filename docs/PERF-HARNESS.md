# Perf harness: measure the app on your phone

One command runs a fixed set of UI scenarios on an Android phone, in profile mode, and prints a
table per scenario. Run it on master and on this branch and compare. This is Phase 0.2 of
`PLAN-motion-120fps.md`; every "unmeasured" claim in that plan is checked with it.

Nothing in `lib/` changed to make this work. The harness is `integration_test/`, `test_driver/`
and `tool/perf/`, plus two dev dependencies (`integration_test`, `flutter_driver`).

## Before you start

- Android phone, USB debugging on, plugged in, `adb devices` lists it as `device`.
- Windows PowerShell or PowerShell 7, run from the repo root. `flutter` and `adb` on PATH
  (`adb` is also found under `%ANDROID_HOME%` or `%LOCALAPPDATA%\Android\Sdk`).
- An audio file of any length over 50 KB, for the `_playing` half. A 30 s mp3 is enough. It is
  played as a local file, so nothing depends on YouTube or the network.
- Close other apps, set the display to its highest refresh rate, unplug other USB devices that
  might reconnect, and leave the phone unlocked and untouched for the whole run (5 to 10 minutes after the build).
- If the app shows an update or "what's new" sheet, dismiss it once by hand first. It shows once
  per version and would cover the buttons the scenarios tap.

## Run it

```powershell
.\tool\perf\run_perf.ps1 -Fixture C:\music\fixture.mp3 -Label branch
```

The script:

1. checks `adb devices` and stops with instructions if no phone is ready;
2. pushes the fixture to `/sdcard/Music/perf_fixture.mp3` (and a copy under the app's own
   folder, which needs no storage permission) and grants the audio and notification permissions
   when the app is already installed;
3. records skin and battery temperature (`dumpsys thermalservice`, `dumpsys battery`) before and after, and the display refresh lines before;
4. runs `flutter drive --profile --no-dds --endless-trace-buffer` on the test and driver;
5. writes `build/perf/report-<timestamp>.md` and `.json` and prints the tables.

Useful options: `-Only tabs,skip5` for a quick run, `-DeviceId <serial>` with several phones,
`-ReportOnly` to rebuild the report from `build/perf/` without the phone, `-FramePolicy` (see
Limits), `-Apk <path>` to measure an APK built earlier from
`integration_test/perf_scenarios_test.dart` instead of building one (so two builds can be measured
turn about). The fixture is pushed once; later runs can leave `-Fixture` out.

A run deletes the earlier trace files in `build/perf/`, keeping only the reports: copy the folder
elsewhere first if the traces are still wanted.

On the very first run the app is not installed yet, so the permission grants are skipped and the
`_playing` half reads the fixture from the app-folder copy. If it still reports "no readable audio
fixture", run once more.

## Scenarios

Each runs twice: `_paused` (a fixture track loaded and paused, so the mini player is there but no
audio plays) and `_playing`. The gap between them is what playing audio costs the UI thread
(M1-M3 in the plan). Each scenario is played once untraced first, so the numbers are warm.

| Name | Plan | What it does |
|---|---|---|
| `tabs` | T1 | Home, Library, Search, Home through the real tab bar |
| `push_pop` | T2 | First playlist card on Home, then back. Skipped when Home is empty (offline) |
| `push_pop_liked` | T2 | Library > Liked Songs, then back. Works offline |
| `player_open_close` | T3 | Tap the mini player, then back |
| `lyrics_toggle` | T4 | Lyrics open and closed inside the player |
| `queue_toggle` | T5 | Queue open and closed inside the player |
| `options_sheet` | T6 | Long-press a song (Library "Recently played", else a Home row), then back |
| `scroll_home`, `scroll_library` | T7 | Two flings down, two back up |
| `skip5` | T8 | Five Next taps with the player open |
| `skip5_closed` | T9 | Five swipes on the mini player with the player closed |

Not covered yet: opening the player by drag (T3), scrolling a 200-track playlist (T7). A scenario
whose UI is missing is written to the report as `skipped: <reason>`; one that threw is `ERROR: ...`.
An error the app throws outside a scenario's own calls (from a timer or a stream, say) does not end
the run either: it gets a row of its own, `<scenario>_error`, and the next scenario starts.

## Reading the table

All times are milliseconds from the engine's own frame events.

| Column | Meaning |
|---|---|
| frames | Frames built while the scenario was traced |
| build p50 / p90 | Time on the UI thread (build, layout, paint) per frame |
| raster p50 / p90 | Time on the raster thread per frame |
| 120 Hz % | `120hz_frame_percentage`: share of vsyncs the engine ran at a 120 Hz cadence |
| >8.33 ms, >16.67 ms | Frames over one 120 Hz / one 60 Hz budget: `any (build/raster)`. `any` counts a frame once if either side is over; build and raster lists are paired by index, which is exact except at the two edges of the window |

`flutter_driver`'s own "missed budget" counts are hard-coded to 16 ms, so they are ignored. The raw
summary (`<name>.timeline_summary.json`) and trace (`<name>.timeline.json`, open it in
https://ui.perfetto.dev) stay in `build/perf/`.

The report header lists the facts the test recorded (frame policy, build mode, the display's
reported refresh rate, the fixture path). `display_refresh_rate_hz` is read as the app starts and
`display_refresh_rate_hz_end` as it ends; some phones keep reporting 90 while the panel runs at
120. `vsync_hz_in_traces` is what the frames really ran at (the deadlines the engine was given): if
that is not 120, `120 Hz %` will be low for that reason alone.

The skin temperature is the live reading ("Current temperatures from HAL"), not the cached list,
which some phones never update.

## Targets (plan section 2)

| Target | Where to read it |
|---|---|
| `120hz_frame_percentage` >= 95% in each scripted transition (warm) | `120 Hz %` column |
| Build p90 <= 6 ms, raster p90 <= 7 ms in the transitions | p90 columns |
| Frames over 16.6 ms while playing: 0 | `>16.67 ms` column of the `_playing` rows (per scenario, not a 60 s session) |
| Frames drawn per second when idle, <= 30 | Not measured here (see Limits). Use `PERF_WINDOW` below |
| Main-thread CPU while a cold track buffers | By hand: `adb shell top -H -p <pid>` during the first 30 s |
| Skin temperature after 10 min on Now Playing | The script prints skin and battery temperature before and after the run, which is a mix of scenarios, not 10 min on one screen. For the target, read it by hand |

For the idle frame rate, install a profile build with `--dart-define=PERF_TRACE=true`, open the
page, and read `adb logcat -s flutter | findstr PERF_WINDOW`: the `fps=` field is frames per second.

## Pictures and layers of each screen

`integration_test/layer_probe_test.dart` walks the main screens, prints every layer that makes the
GPU open an offscreen pass (blur, opacity, shader mask) with the widgets that own it, and holds
still at each screen. `tool/perf/shot_tour.sh <serial> <out-dir>` installs it and takes one
screenshot per stop:

```bash
flutter build apk --profile --target-platform android-arm64 \
  --target=integration_test/layer_probe_test.dart
tool/perf/shot_tour.sh <serial> build/shots
```

Run it on two builds to compare them picture by picture; `<out-dir>/layers.txt` has the layers.

## Compare master and this branch

The harness files do not exist on master, so the baseline is master plus a copy of them.

```powershell
# the baseline: master with the harness copied in
$m = '..\mine-master'
git worktree add $m master
Copy-Item integration_test, test_driver -Destination $m -Recurse
New-Item -ItemType Directory -Force "$m\tool" | Out-Null
Copy-Item tool\perf -Destination "$m\tool" -Recurse
```

In `$m\pubspec.yaml`, under `dev_dependencies:` add the two lines
`integration_test: {sdk: flutter}` and `flutter_driver: {sdk: flutter}`, then:

```powershell
cd $m
flutter pub get
.\tool\perf\run_perf.ps1 -Fixture C:\music\fixture.mp3 -Label master
# prints build\perf\report-<stamp>.json
cd D:\Projects\music_streaming_app
.\tool\perf\run_perf.ps1 -Label branch -Baseline ..\mine-master\build\perf\report-<stamp>.json
```

The second report adds a "vs baseline" table: `before -> after (change)` for build p90, raster
p90, 120 Hz % and the over-budget counts. Run both on the same phone, at a similar battery level
and temperature, and repeat a run if one number looks odd: the first run after a reboot or a long
idle is slower. Remove the worktree afterwards with `git worktree remove $m`.

## Limits

- **Idle frame rate is not measurable here.** The test binding asks for another frame after every
  frame, so every screen draws at the display rate during a run. The harness measures what a frame
  costs and whether transitions hold the refresh rate. It cannot show that a screen stopped
  drawing, which is what Phase 1 changes. `-FramePolicy fadePointers` (Flutter's default) skips
  frames nothing asked for, but then also draws fewer frames in animations and under-counts them.
- **It was written without a phone.** The harness was compiled, analyzed and its report code unit
  tested, and the scenarios were not run on an Android device when it was written. Expect to adjust a finder or a
  wait on the first real run; a finder that finds nothing produces a `skipped` row with its reason,
  not a failure.
- Traces are recorded with all timeline streams. A long run holds them in memory until the end.
  If the app is killed or `flutter drive` times out, run fewer scenarios with `-Only`.
- The fixture plays the same file for every track, so artwork, lyrics and palette are the
  placeholder case. `skip5_paused` starts playing at the first skip.
- The scenarios read `MusicProvider` and a few widget types from `lib/`. If one is renamed, the
  test stops compiling; fix the import.
