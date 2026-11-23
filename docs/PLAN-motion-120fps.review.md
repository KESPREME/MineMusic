# Review of `docs/PLAN-motion-120fps.md`

Paths are relative to the repo root. I read the 20 skills named in the brief, opened the file:line cited for every step in Phases 0-8, and checked Flutter-side claims against the SDK on this machine (`D:\Microsoft VS Code\flutter`, 3.47.1): framework source, the Android embedding bytecode in `bin/cache/artifacts/engine/android-arm64-release/flutter.jar` (decompiled with `javap`), and pub-cache sources (just_audio 0.10.5, palette_generator 0.3.3+7, cached_network_image 3.4.1). Nothing was run and no device was available. Uncertain points are marked **[unverified]** and collected at the end.

## Summary

- The citations are good. About 70 file:line claims were checked and nearly all match. The mismatches are in section 1.
- Five steps are wrong or ineffective as written: **0.4** (the manifest opt-out crashes the app at launch), **1.1** (a vsync `Ticker` cannot reach 30 fps), **2.1** (frame-callback coalescing breaks background session writes and plain provider tests), **6.1** (changing `Accept-Encoding` does not bypass the proxy) and **7.3** (disabling runtime font fetching breaks the font picker).
- The `1.ui` thread named in section 2 and Phase 6 is probably the wrong thread to watch, because the UI isolate shares the platform thread in 3.47.1.
- Some steps should be gated by a measurement or dropped (section 4).
- Phase 8.1 (tokens) should come before Phases 1 and 3, not after. Phase 3 does not depend on Phase 1 once the scroll/route-quiet pause is dropped.

## 1. Factual errors

| # | Plan claim | What the code says |
|---|---|---|
| 1 | 0.4: A/B the manifest opt-out `io.flutter.embedding.android.DisableMergedPlatformUIThread` | In 3.47.1 the flag is listed in `FlutterEngineFlags.DISABLED_FLAGS`. `FlutterLoader` throws `IllegalArgumentException("<key> is disabled and no longer allowed. Please remove this flag from your application manifest.")` when the key is present. Adding it kills the app at launch. The merged thread is permanent. I did not check the Intent/command-line path. |
| 2 | 0.1: extend `PerfTrace` with a jank counter, worst frame, fps and per-label windows | These already exist: `mark`/`summary` (`lib/core/perf_trace.dart:94,125`), jank count against 8.33 ms and worst frame (`:114-115`), fps and p50/p90 (`describeWindow`, `:59-72`). Missing: a >16.6 ms count and per-mark percentiles. `_onTimings` also prints a `PERF_FRAME` line per frame (`:117`), which perturbs a 120 fps run. |
| 3 | 0.2: read "frames over 8.3 ms" from `TimelineSummary` | `TimelineSummary` hard-codes `kBuildBudget = 16 ms` (`flutter_driver/lib/src/driver/timeline_summary.dart:42`), so `missed_frame_*_budget_count` cannot give the 8.3 ms count. Use the `frame_build_times` / `frame_rasterizer_times` arrays and `120hz_frame_percentage` (`:364-368`). `pubspec.yaml` has no `integration_test` or `flutter_driver` dev dependency, and there is no `integration_test/` or `test_driver/` directory. The plan lists none of this. |
| 4 | M3 / 6.1: `audio_service.dart:572` always adds `Accept-Encoding`, so every source goes through the Dart proxy | The main path is `LockCachingAudioSource` (`audio_service.dart:617`), a `StreamAudioSource` that just_audio always serves through `_ProxyHttpServer`. The transition deck's `AudioSource.uri` carries `User-Agent` (`audio_service.dart:575-583`, plus the resolver's UA), and `UriAudioSource._onLoad` proxies whenever `headers != null` (`just_audio.dart:2748-2751`). Dropping `Accept-Encoding` changes nothing for YouTube. |
| 5 | 2.3: "build the signature from lengths and first/last ids" | `SessionCore.signature` already is that (`session_snapshot.dart:59-61`). The cost is that `_captureSession()` (`music_provider.dart:139-154`) builds a whole `SessionCore` (`List.of(context)`, `List.of(queue)`, `order`) on every notify just to compute the string. The unused-`PlaybackController` claim is true: no consumer in `lib/` or `test/`. It also runs `copyWith` and a timer per position event (`playback_controller.dart:31-35,73-87`). |
| 6 | 2.4: `innertube_service.dart:1999,2157` are "artist/album pages" | `:1999` is album browse and `:2157` is playlist browse. `_saveRecentlyPlayed` (`music_provider.dart:5368`) already uses `compute` (`:5373`), and the list is capped at 20 (`:5311`). `response.body` is decoded on the UI isolate before any isolate sees it; pass `bodyBytes`. |
| 7 | 3.6: search scrim `setState` "per scroll step" | It is quantized to 20 steps and only within the first 90 px (`search_screen.dart:396-401`). Not per step. The `CurvedAnimation` in `home_sections.dart:603` does not really leak: `AnimatedBuilder`'s lazy listener removes it. The real cost is the `Opacity` rebuilt per tick (`:606`). |
| 8 | 4.5: `jumpToPage(1)` at `:2147` | It is at `now_playing_screen.dart:2129`. |
| 9 | 1.3: warm the `liquid_orb` pipeline | `LiquidOrbShaderManager` already loads and prewarms the `FragmentProgram` (`library_hero_artwork.dart:133-155,273-275`). What is missing is the first GPU pipeline compile. Say that. |
| 10 | 7.3: set `GoogleFonts.config.allowRuntimeFetching = false` in release | Runtime fetching is a feature. `AppFont.families` lists 8 Google families fetched on demand and cached (`lib/theme/app_font.dart:11-13,40-50`). Turning fetching off breaks the font picker. Bundle Caveat and any default-family faces that are really used, and leave fetching on. |
| 11 | 3.1: Android uses `FadeForwards` | Slightly off: the 3.47.1 default is `PredictiveBackPageTransitionsBuilder`, which falls back to `FadeForwards` for pushes (`page_transitions_theme.dart:766`, `predictive_back_page_transitions_builder.dart:95`). The mechanism you describe is right: a 450 ms fade of the outgoing page plus a `ColoredBox(surface)` while `secondaryAnimation.isAnimating` (`:518-552`). |
| 12 | 8.1: tokens "exist but are used in 10 files" | The tokens exist under other names: `fast 140`, `normal 220`, `emphasized 320`, `sheet 380`, `page 420`, `ambient 900`, `spring` k520/0.78, `springSoft` k340/0.85 (`lib/design/tokens/motion.dart:10-47`). The plan's `short/medium/long/surfaceSpring/controlSpring` are renames with no mapping. Counts: 13 files reference `Motion.`; 285 `Duration(milliseconds:` literals with 51 distinct values; 166 `Curves.` lines in 73 files, which the plan did not count. |

Verified correct, no action: equalizer `:39,48`; `collection_kit.dart:835,871`; vinyl `:145`; mesh `:68-80`; skeleton `:46`; `update_hero.dart:97`; mini pill `:73-81` and `:199-207`; `lyrics_screen.dart:886`; `main.dart:631-650`; `music_provider.dart` 7001-7013, 1092-1139, 4735, 4871; `palette_service.dart:101-104`; `analysis_service.dart:171-198`; `transition_engine.dart:307`; `lyric_sub_line.dart:578,622`; `root_navigator.dart:176-198`; `glass_options_sheet.dart:131,184-196,221`; `detail_glass.dart:429-470`; the `now_playing_screen.dart` morph lines (1229, 1315, 1378/1390, 1451, 1504/1521, 2062-2080, 1012, 2223-2245); `global_music_overlay.dart` 268-316, 407-411, 434, 514, 684-692; `MainActivity.java:181-217`; `accent_controller.dart:122` and `main.dart:315`; `ambient_backdrop.dart:138`; all 14 overshoot sites in 8.2; `flutter_animate` imported nowhere; two `StaggerIn` classes.

## 2. Technical risks and wrong fixes (most severe first)

**R1. 1.1 cannot reach 30 fps with a vsync ticker.** `Ticker.scheduleTick` calls `scheduleFrameCallback` (`ticker.dart:291-300`), and `RenderView.compositeFrame` has no dirty check (`view.dart:347-362`). Any active `Ticker`, even one that only calls `markNeedsPaint` on every fourth tick, submits a scene each vsync, and Impeller re-rasterises it. The clock must be a `Timer` (about 33 ms) that requests a frame only on a step. The plan's own proof ("idle page schedules ≤30 frames per second") would catch this, so write the spec that way.

Other problems with 1.1:
- "Pauses holding its phase" is not what `TickerMode` gives. A muted `Ticker`'s clock keeps running (`ticker.dart:62-70,102-106`), so `repeat()` resumes at the wall-clock phase. The shared clock has to accumulate its own dt.
- It also has to be ref-counted. A singleton cannot see a subtree's `TickerMode`, so each painter registers only while `TickerMode.of(context)` is true and its route is current.
- `Timer`s are not muted by `TickerMode` or by lifecycle (see the comment at `music_provider.dart:1900-1906`), so add a `WidgetsBindingObserver`.
- Pausing on scroll or during a route transition saves almost nothing. Those frames are being drawn anyway, and the loop adds one tiny layer paint. The savings come from the idle rate and from stopping when covered, off-route or backgrounded.
- 30 fps is visible on wide motion such as skeleton sweeps. `PLAN-perf-battery.md` §5 recorded the opposite decision ("stepped bars are a visible downgrade") and this plan does not mention reversing it. Keep skeleton and mesh loops at display rate (they end when loading ends), or use 60.

**R2. 2.1 frame-callback coalescing.**
- (a) The engine stops frames when the app is not resumed. Deferred notifies would not fire while backgrounded, but `notifyListeners` also runs `_session.note` (`music_provider.dart:7011`), which drives the debounced session write and the 5 s position tick. A background auto-advance would not be persisted until the app returns to the foreground. The lifecycle flush at `:1909` only covers the moment of backgrounding.
- (b) Plain `test()` provider tests do not pump frames. `test/lyric_provider_selection_test.dart:110-122` adds a listener, awaits, then asserts `seen` is not empty. That fails under a frame callback, and 21 test files construct `MusicProvider`. "Tests that pump once keep passing" is true only for widget tests.
- Better: notify immediately on the leading edge, then coalesce trailing notifies within about 32 ms using a `Timer`. The codebase already does this in `PlaybackController._notifyThrottled`. The first notify stays synchronous for tap feedback and tests, and bursts still merge.
- The "25-35 notifies per track change" figure is unmeasured. Add a counter test before changing anything.
- Notify cost is multiplied by broad listeners: 47 `Provider.of/watch/Consumer<MusicProvider>` sites in 31 files. `home_screen.dart:296,1096,1149,1272` call `context.watch` inside `State` helper methods, so the whole `HomeScreen` rebuilds on every notify, and `search_screen.dart` has 8. The plan only narrows `lyrics_screen.dart:886` and `glass_options_sheet.dart:131`.
- Caution: `PLAN-perf-battery.md` §5 dropped a Queue `Selector` because of stale-field risk. Count rebuilds before narrowing.

**R3. Isolate steps (2.4, 2.5).**
- Entry points must be top-level functions with plain arguments. A closure that captures `this` (`InnerTubeService` holds an http client; `PaletteService` holds callbacks) fails at runtime with "Illegal argument in isolate message". Precedent: `compute(_jsonDecode, s)` at `music_provider.dart:5266` and `Isolate.run` at `saavn_service.dart:191`. In widget tests these need `tester.runAsync`.
- Palette: `PaletteGenerator.fromByteData` is documented as usable off the root isolate (`palette_generator.dart:108-110`). `image.toByteData()` still runs on the UI isolate (it reads the image back from the GPU). Return plain ints from the worker and build the `PaletteGenerator` on the UI isolate, or test that it survives a round trip. A 100×100 quantise is probably a few ms, and spawn plus copy cost is not free **[unverified]**: measure first.
- `jsonDecode`: a 32 KB threshold is likely below the spawn break-even. The tree walkers (`_collectRenderers`, `_parseHomeResults`) cost about as much and are not moved.
- Session `jsonEncode` in an isolate: sending the `Track` graph costs about what encoding costs, and the write is debounced and rare. Skip it.
- 2.5 is the one clearly worthwhile isolate step. At 11 025 Hz stereo, a 4-minute song is about 2.6 M frames, and the de-interleave loop (`analysis_service.dart:188-195`), the 10 MB `Uint8List.fromList` (`:185`) and the 10 MB channel reply all run on the UI isolate. Moving the loop is right. The channel reply is still decoded on the UI isolate; the best fix is for the Java side to write PCM to a temp file for the worker to read. "Reuse the player's cache" is partly built already (`AnalysisSource.network(cacheTo:)` plus promotion, `analysis_service.dart:205-251`). Say what is missing instead.
- 2.6: keep the first upcoming resolve immediate. `window_filler.dart:14` already staged the window so the next track is "first in line", and `product.md` lists sub-500 ms start. Deferring that resolve would slow T8 skip-spam. Defer only entries 2-4.

**R4. Phase 3.**
- Transparent pages: `album_detail_screen.dart:801`, `artist_detail_screen.dart:544` and `playlist_detail_screen.dart:638` use `Scaffold(backgroundColor: transparent)`. The album page paints its own `ArtworkWash`, but `user_playlist_screen.dart:381` is black and other routes differ. A slide with no fade and no `ColoredBox` shows page-over-page overlap on any route that is transparent at rest. Audit per route type.
- The plan's "wash shows through" and "no ColoredBox" conflict with that. Decide what covers the outgoing page.
- `GlassTheme.build` is the only theme (`main.dart:342`), so a theme-level builder also changes Material You routes (CONTEXT invariant 12, frozen).
- The predictive-back variant cannot work while the shell has `PopScope(canPop: false)` (`main.dart:568`). That is a separate shell refactor; split it out or drop it.
- 3.3: with the fade removed, the 18 px mini entry slide will pop in at full alpha. Slide from below the edge.

**R5. 4.7 `SnapshotWidget`.**
- `mode` defaults to `normal` and throws if a platform-view layer exists (`snapshot_widget.dart:96-100,306-309`); use `permissive`.
- The page subtree contains the glass tab bar and pill (PLAN-perf-battery P1) and Explore video textures. `Layer.toImageSync` renders the subtree as its own scene, so backdrop-sampling lenses would see an empty backdrop, and ticking content freezes (documented at `:88`) **[inferred from the API, not run]**.
- It adds a full-screen `toImageSync` on the first flight frame.
- Keep it measure-first. If used, snapshot only the page and never the chrome. `CoveredGate` already stops paint at rest.

**R6. Phase 7.**
- 7.2: the default `samplingOffset` is -38 ms (`gestures/binding.dart:224`). The resampler deliberately renders pointer positions behind frame time, tuned for 60 Hz. On 120 Hz panels Android already batches touch to the frame. It adds latency and works against the "finger 1:1" rule the plan cites in Phase 4. `resamplingEnabled` is not referenced in `lib/`. Move it to an experiment appendix, not a phase.
- 7.1: `preferredDisplayModeId` pins one mode. Whether `preferredRefreshRate` takes effect alongside it is **[unverified]**. Only add `Surface.setFrameRate` if the Phase 0 `120hz_frame_percentage` shows the app is not at 120.
- 7.1 and 7.5 both edit `MainActivity.java`; serialize them.

**R7. Phase 6.**
- just_audio requires status 200 on the main fetch (`just_audio.dart:3483`), so adding `Range` means replacing `LockCachingAudioSource`.
- `ChunkedDownloader` (`lib/services/downloads/chunked_downloader.dart`, 421 lines: 1 MB ranges, `.part` resume, retries) already solves the ranged fetch. Reuse it instead of a new proxy.
- A lower-risk variant: ExoPlayer plays the network URL (`useProxyForRequestHeaders: false`) while `ChunkedDownloader` fills the cache in an isolate.
- Gate on main-thread CPU, not `1.ui` (see Summary).

**R8. Smaller points.**
- 5.2 edits `lib/services/lyrics/lyric_sub_line.dart:578,622`, which is the lyric engine. The plan's hard rule says synced-lyric motion is untouched. Get approval or exclude it.
- 5.3: `MaterialApp` sets no `themeAnimationDuration`, so the default 200 ms `AnimatedTheme` rebuilds every `Theme.of` dependent when the accent changes. `themeAnimationDuration: Duration.zero`, or scoping it, is a one-line alternative. Check what it does to the amoled and accent cross-fades.
- 8.1 changes `StaggerIn` from the approved 40 ms step, clamp 8 and 320 ms (`stagger_in.dart:12-13,39`) to 30 ms and 6. Invariant 11 says user-approved. It is not in the decisions list. `choreograph` rule 3 also forbids uniform stagger.

## 3. Gaps

- **Test fixture (`testing-strategy` rule 11).** T1-T9 "while playing" needs a deterministic source: a local file pushed with adb, not YouTube resolution. Scenarios also need timed `pump` loops, not `pumpAndSettle` (`flutter-add-integration-test` feedback loop; `testing-strategy` rule 10), because `repeat()` animations never settle.
- **Measurement list.** §2 has a skin-temperature target but 0.3 has no `dumpsys thermalservice` step (PLAN-perf-battery Phase 0 had it). Reconcile T1-T9 with the earlier S1-S7. `dumpsys SurfaceFlinger --latency` needs the SurfaceView layer name, and `gfxinfo` is useless for Flutter (`perf_trace.dart:5-9`).
- **Invariant 15** (never `dart format` `innertube_service.dart`, `home_screen.dart`, `home_tokens.dart`): put it in the briefs for 1.5, 2.4 and any Home narrowing.
- **Invariant 17 beyond the listed sites.** There are 52 `Opacity`/`AnimatedOpacity` sites in 33 files. For example `now_playing_screen.dart:1097-1108` wraps the embedded `QueueScreen`. The plan's widget-tree guard needs a defined way to recognise a lens, and should be scoped to the components touched (StepAside, mini entry, dock, route builder), not whole screens.
- **3.4.** `BlurredBackdrop` has no shared cache (`blurred_backdrop.dart:138-200`), so the options sheet would bake on first open and show the live blur or nothing meanwhile. Tie it to the plan's own 8.2 rule: wait for the bake (BitChord waits two frames plus ≤150 ms), or pre-bake at track change.
- **`motion-and-haptics`.** There are 235 `HapticFeedback` call sites in 68 files and no central toggle or event map (rules 5 and 8). Phase 8 builds only the motion half. Optional; ask the user.
- **`widget-composition` rule 1.** Home's `_buildTopPicks` is a `Widget _buildX()` method that watches the provider for the whole screen. It is the cleanest narrowing candidate if rebuild counts justify it.

## 4. Over-engineering, or gate by measurement

| Item | Verdict |
|---|---|
| 0.1 | Mostly exists. Add the >16.6 ms count and gate `PERF_FRAME` behind a second define. |
| 0.4 | Delete (R1 in section 1). |
| 1.1 pause on scroll/route (`MotionQuiet`) | Drop. This removes the Phase 3 → Phase 1 dependency. `IdleScheduler` becomes a `Timer` cancelled on the next track change. |
| 1.2 skeletons (5 files) | Measure first. They run only while loading. |
| 2.3 isolate encode, 2.4 palette/InnerTube/lyrics offload | Measure-gated. Keep 2.3's delete of `PlaybackController` and the signature fix. |
| 2.7 `kDebugMode` guards | The messages are one-liners with negligible frame cost. Do it as hygiene and do not count it as perf. |
| 3.6 search scrim and `CurvedAnimation` | Skip unless measured. Keep the `StaggerIn` first-appearance fix. |
| 4.7, 4.8 | Correctly gated. |
| 5.3 | Try the one-line alternative first (R8). |
| 6 | Gated; reuse `ChunkedDownloader`. |
| 7.2 | Drop. |
| 7.3 | Reduce to bundling Caveat (and any italic/w300 that is actually used). |
| 8.1, 8.3 | Keep existing names, add only what is missing (`colour`, `ambientFps`, a `long` alias for `page`). Migrating 285 durations and 166 curves has the least frame benefit of anything in the plan. Do tokens plus the guard, and migrate only files touched by earlier phases. |
| 8.4 guard | Needs a ratchet baseline. Today it would fail on 451 literals. |

## 5. Ordering and task split

**Rules.**
- One lane per file. L1: `music_provider.dart` (2.1, 2.2, 2.3, 2.6, the `_saveRecentlyPlayed` edit). L2: `now_playing_screen.dart` (4.1, 4.2, 4.3, 4.5). L3: `global_music_overlay.dart` (4.4 overlay half, 4.6, 4.7, 4.8). L4: `mini_player.dart` (1.4, 3.3). L5: `MainActivity.java` (7.1, 7.5). L6: `analysis_service.dart` (2.5, 7.5's skip). L7: `main.dart` (1.5, 3.1 wiring, 5.3). L8: `library_hero_artwork.dart` (1.3, 7.3).
- L2 and L3 can run in parallel if the 4.4 shared provider helper lands first.
- 8.1 tokens go first, so new code in 1.1, 3.1 and 5.x does not add literals the 8.4 guard flags.
- These are provable by unit tests today, without a device: 1.4, 2.5, 2.2, 2.3 delete, 4.3, 4.4. Everything else cites the Phase 0 table and waits for it.
- Every brief must carry the invariants (11, 12, 15, 16, 17), the `.kiro/skills` to read, and the three gates.

| ID | Title | Files | Test-first idea |
|---|---|---|---|
| T0a | PerfTrace: >16.6 count, quiet per-frame log | `lib/core/perf_trace.dart`, `test/perf_trace_test.dart` | `describeWindow` with a 17 ms frame reports `over16=1` |
| T0b | Integration harness | `pubspec.yaml`, `integration_test/`, `test_driver/`, local audio fixture | Device-gated. Smoke on T3; JSON has `frame_build_times` |
| T1 | Tokens: `colour`, `ambientFps`, aliases; guard with baseline | `lib/design/tokens/motion.dart`, new guard test | Guard fails when a new literal is added in a temp file |
| T2 | `AmbientClock` (Timer-driven, ref-counted, lifecycle-aware) | new `lib/design/motion/ambient_clock.dart` | FakeAsync: 0 subscribers means no timer; phase holds across pause; `onBeginFrame` count ≤ 30 per second |
| T3 | Equalizer icons onto the clock | `animated_equalizer_icon.dart`, `collection_kit.dart` | Golden at fixed phase; frame counter |
| T4 | Orb gate plus warm-up | `library_hero_artwork.dart` | Orb off-viewport schedules no frames |
| T5 | Mini pill `distinct` | `mini_player.dart` | 5 events in one second means 1 build |
| T6 | Gate Home/Library under search | `main.dart:631-650` | `TickerMode` false under the overlay |
| T7 | Notify counter, then leading/trailing coalesce | `music_provider.dart` | Counter fails at ~N before; first notify synchronous; burst merges to ≤5 |
| T8 | Lyric provider states to `ValueNotifier` | `music_provider.dart`, `lyric_providers_sheet.dart` | Sheet updates; provider notifies only on lyric change |
| T9 | Delete `PlaybackController`; signature without capture | `music_provider.dart`, `playback_controller.dart`, `session_store.dart` | Signature equals the old string for fixtures; `note` copies no lists |
| T10 | AutoMix PCM in the worker | `analysis_service.dart` | `analyzeInput` on interleaved fixture equals the old de-interleave |
| T11 | Defer prefetch (not the first window entry) | `music_provider.dart` | First upcoming resolves immediately; prefetch after 1.5 s |
| T12 | Palette off-isolate (measure-gated) | `palette_service.dart` | Identical result to inline |
| T13 | `GlassPageTransitionsBuilder` (glass variant only) | new file, `lib/theme/glass_theme.dart` | No `FadeTransition` ancestor; Material You unchanged |
| T14 | Instant tab switch | `fade_indexed_stack.dart` | Index changes in the same frame; state kept |
| T15 | StepAside and mini entry slide-only | `root_navigator.dart`, `mini_player.dart` | No `Opacity` above a lens during the animation |
| T16 | Options sheet bake | `glass_options_sheet.dart` | No blur filter in the sheet tree once baked |
| T17 | Detail top bar `child:` split | `bitchord_detail/detail_glass.dart` | Capsule build count constant while scrolling |
| T18 | Library `StaggerIn` first appearance | `stagger_in.dart`, `library_screen.dart` | Re-entering item does not replay |
| T19 | Morph with `Transform`, one decode key, shared hero provider | `now_playing_screen.dart`, `global_music_overlay.dart` | Layout counter constant across the morph; image-cache key equals the precache key |
| T20 | Deck hide/show with `Transform` | `now_playing_screen.dart` | After T19. Layout counter constant |
| T21 | Dock Opacity and mask | `global_music_overlay.dart` | Parallel with T20 |
| T22 | Mix visuals and translation unfold on tickers | `mix_overlays.dart`, `lyric_sub_line.dart` | Needs approval for the lyric file |
| T23 | Android refresh rate and thermal | `MainActivity.java` | Native; verify with `dumpsys display` |
| T24 | Caveat font | `pubspec.yaml`, `assets/`, `library_hero_artwork.dart` | Font resolves with fetching blocked |

**Waves.**
1. Parallel: T0a, T0b, T1, T5, T10, T14, T17, T18, T23, T24.
2. Parallel: the T2 chain (T3, T4, T6 after T2), the L1 lane (T7 → T8, T9 → T11) and the Phase 3 tasks (T13, T15, T16) — they touch different files, except T15 and T5 share `mini_player.dart`.
3. After the device baseline: player lane (T19 → T20, T21), T22, T12.
4. Whole-branch review with the Phase 0 before/after table.

## Unverified

- That `1.ui` is gone or idle under the merged thread. The engine source is not on this machine; the evidence is the disabled flag and the libflutter string "Unable to move the UI task runner to the platform thread".
- The "25-35 notifies" and "5-20 ms" burst figures.
- Isolate spawn break-even sizes and the cost of quantising 100×100 pixels.
- Whether the Intent/command-line path accepts the merged-thread flag.
- Precedence of `preferredRefreshRate` and `preferredDisplayModeId`.
- Per-route transparency (R4) and `SnapshotWidget` behaviour with lenses (R5).
- Whether `PaletteGenerator` instances survive a round trip through an isolate.
