# Plan: jitter-free motion at 120 Hz (v2)

Status: implemented on branch `perf/motion-120fps`, except T20 (deck hide), T21 (dock lens) and
Phase 6 (audio proxy), which wait for device measurements. Nothing has run on a device yet. Review
follow-ups landed after the whole-branch review: back swipe previews again as a 1:1 slide (F1), the
thermal status is re-read before AutoMix refuses a job (F2), the search cover is dropped on a switch
to Material You (F3), the hero path is held while a new cover's shape is unknown (F4), CONTEXT.md
invariants 20-21 corrected (F6). v2 folds in the skill-grounded review
(`PLAN-motion-120fps.review.md`), which checked ~70 citations against the code and the Flutter
3.47.1 SDK and corrected five wrong steps. Findings come from reading code; Phase 0 produces the
first device measurement.

Builds on, and does not repeat: `PLAN-perf-battery.md` (CoveredGate, baked player wash, scrubber
boundary, window filler) and `PLAN-motion-perf-downloads.md` P4–P5 (120 Hz request, baked ambient
blur, nav/mini `select`, PressableScale spring, StaggerIn FadeTransition).

Hard rules for every task:
- The UI looks the same unless a step says otherwise and you approve it. Synced-lyric motion (wave,
  fill, curves, `lib/services/lyrics/*`, `lib/widgets/lyric_line/*`) is untouched unless approved.
- CONTEXT.md invariants hold: 11 (stagger/hero/mini/nav values are user-approved), 12 (Material You
  frozen), 15 (never `dart format` innertube_service / home_screen / home_tokens), 16 (no overshoot on
  state changes), 17 (no `Opacity`/`AnimatedOpacity` above or around a glass lens).
- Gates: `flutter analyze --no-pub` at or under the current count, all tests pass,
  `flutter build apk --debug --no-pub` builds. Performance claims are measured or marked unmeasured.
- Skills: `.kiro/steering/workflow.md` lists which `.kiro/skills/` each kind of task reads.

---

## 1. Why it janks, and why playing music makes it worse

Budget: 8.3 ms per frame at 120 Hz. Impeller has no raster cache, so every frame re-rasterises the
whole scene, including every glass lens. In Flutter 3.47.1 the UI isolate runs **on the Android main
thread** permanently (the opt-out flag is disabled in the engine), so ExoPlayer, MediaSession and
`MainActivity` callbacks share the thread that builds frames.

| # | Mechanism | Effect |
|---|---|---|
| M1 | **Frames that never stop.** While a track plays, equalizer bars `repeat()` at full refresh rate on album, playlist, liked, queue and artist pages; the Library orb runs whenever Library is the tab; Explore's mesh and vinyl run while Explore is active. Any active `Ticker` submits a frame every vsync. | The GPU sits at 120 fps for the whole song. Transitions start with no headroom; heat leads to thermal throttling. |
| M2 | **Work on the UI thread at track start.** Many full `MusicProvider` notifies (lyrics race callbacks, advance, palette), each building a full `SessionCore` copy for a signature and a `PlaybackController` projection nobody listens to; 47 broad provider listeners in 31 files (Home rebuilds whole on every notify); palette quantise; large `/player` JSON decode; prefetch races; AutoMix copying ~10 MB of PCM and de-interleaving 2.6 M frames. | With frames already running (M1), each 5–20 ms task is a dropped frame, and it lands while the backdrop fade, hero swap and player open run. (Counts and costs unmeasured; Phase 0 and the T7 counter test establish them.) |
| M3 | **Every audio byte crosses the UI thread.** `LockCachingAudioSource` is a `StreamAudioSource`, which just_audio always serves through its Dart loopback proxy; the transition deck is proxied too because it carries a User-Agent header. The fetch sends no `Range`, so YouTube paces it across most of the song. | Small, constant UI-thread tasks and GC churn for as long as music plays: the one cost that exists only while playing. |
| M4 | **Transitions expensive by construction.** Opacity over glass (routes, tabs, sheet step-aside, mini entry, dock); whole-page rebuilds per tick (lyrics morph); layout per frame (hero `Positioned`, `fontSize` lerp, `SizeTransition` deck); live double blur under the song sheet; an image-cache key change mid-flight. | Each janks alone; on top of M1–M3 the drops are visible. |

## 2. Targets (definition of done)

Measured with the Phase 0 harness on your phone, profile build:

| Metric | Target |
|---|---|
| `120hz_frame_percentage` during each scripted transition | ≥ 95% (warm run) |
| Build p90 / raster p90 during scripted transitions | ≤ 6 ms / ≤ 7 ms |
| Frames over 16.6 ms in a 60 s session while playing | 0 |
| Frames drawn per second, idle on a page showing the playing indicator | ≤ 30 (today ~120) |
| Main-thread CPU while a cold track buffers (`top -H`) | Down by half from baseline |
| Skin temperature after 10 min on Now Playing (`dumpsys thermalservice`) | Not above baseline |

Honest limit: sustained 120 fps with refraction glass depends on the GPU. If a mid-range GPU still
misses with lenses visible, the existing Glass rendering setting (Frosted) is the fallback.

---

## 3. Phases

### Phase 0: Measure first (no behaviour change)

- **0.1 PerfTrace.** `lib/core/perf_trace.dart` already has marks, jank count at 8.33 ms, worst frame,
  fps and p50/p90 (`:59-72,94,114-115,125`). Add a > 16.6 ms count and per-mark percentiles, and put
  the per-frame `PERF_FRAME` print (`:117`) behind its own define so it doesn't disturb a 120 fps run.
- **0.2 Scripted scenarios.** Add `integration_test` and `flutter_driver` dev dependencies,
  `integration_test/` and `test_driver/`. Playback uses a **local audio fixture** pushed with adb, not
  YouTube, so runs are repeatable. Scenarios use timed `pump` loops, never `pumpAndSettle` (`repeat()`
  never settles). Read `frame_build_times`, `frame_rasterizer_times` and `120hz_frame_percentage` from
  the timeline summary (its built-in "missed budget" counts are hard-coded to 16 ms).
  - T1 tab switch Home→Library→Search→Home; T2 push/pop album, artist, playlist
  - T3 open/close player by tap and by drag; T4 lyrics open/close; T5 queue open/close
  - T6 song options sheet; T7 scroll Home, Library grid, a 200-track playlist
  - T8 skip 5 tracks with the player open; T9 the same with it closed
  - Each runs playing and paused. The gap between them is the M1–M3 share.
- **0.3 System traces** for T3 and T8: Perfetto (`sched freq gfx view`), `top -H` during a cold
  track's first 30 s (the main thread, not `1.ui`), `dumpsys thermalservice` at 0 and 10 min,
  `dumpsys display` and SurfaceFlinger latency on the Flutter SurfaceView layer for the real rate.
- Exit: a baseline table in this file. It decides every "measure first" step below.

### Phase 1: Stop drawing frames nobody needs (M1)

- **1.1 Ambient clock.** New `lib/design/motion/ambient_clock.dart`, a **`Timer`, not a `Ticker`**.
  A ticker requests a frame every vsync no matter how often it repaints; the clock instead fires
  every ~33 ms and requests a frame only on a step.
  - Ref-counted: no subscribers means no timer.
  - Each painter subscribes only while `TickerMode.of(context)` is true (covers `CoveredGate`,
    hidden tabs, offstage routes) and unsubscribes otherwise.
  - Keeps its own accumulated phase, so a loop resumes where it stopped instead of jumping to wall
    clock.
  - A `WidgetsBindingObserver` stops it when the app is not resumed (timers are not muted by the
    scheduler).
  - No pause on scroll or route transitions: those frames are drawn anyway, and the loop's cost in
    them is one small layer.
- **1.2 Loops moved onto it:** `animated_equalizer_icon.dart:39,48`; `collection_kit.dart:835` (and
  replace its per-tick `Row` of `Container`s, `:871`, with the shared painter); `explore_vinyl.dart:145`.
  `explore_mesh.dart:68-80` becomes a paint-only painter (no full-screen `Stack` rebuild) and stays at
  display rate unless Phase 0 shows Explore idle frames matter. Skeleton sweeps stay at display rate:
  they end when loading ends, and a stepped sweep is visible.
  - This reverses `PLAN-perf-battery.md` §5 ("equalizer at full refresh rate"). That decision counted
    only the 16 dp repaint; the real cost is the whole-scene frame each tick forces (BitChord hit the
    same wall and capped its bars). Decision 1 below.
- **1.3 Library orb.** `library_hero_artwork.dart:257,302`: run only while in the viewport, on the
  ambient clock. The `FragmentProgram` is already prewarmed (`:133-155,273-275`); add one off-screen
  draw at startup so the GPU pipeline compile doesn't land on a tab switch.
- **1.4 Mini pill progress.** `mini_player.dart:73-81`: rebuild only when the drawn pixel changes
  (`map(toPixel).distinct()`).
- **1.5 Hidden listeners.** Narrow `lyrics_screen.dart:886` to `select` (it rebuilds on every notify
  while hidden). Under the opaque search overlay, put the tab stack under `TickerMode(false)` and the
  `CoveredGate` paint gate while search is fully shown (`main.dart:631-650`).
- Proof: FakeAsync clock tests (no subscribers → no timer; phase held across pause; ≤ 30 frame
  requests per second); golden of the bars at a fixed phase; frame counters for 1.3 and 1.4.

### Phase 2: Keep the UI thread free at track change (M2)

- **2.1 Coalesce notifies, leading edge first.** First add a test that counts notifies across a
  scripted track change (records today's number). Then: the first notify in a burst stays
  synchronous (tap feedback and plain `test()` provider tests keep working; 21 test files build
  `MusicProvider`); later notifies within ~32 ms merge into one trailing notify via a `Timer`, the
  pattern `PlaybackController._notifyThrottled` already uses. A frame callback is not used: it
  doesn't fire in the background, where `_session.note` must still persist auto-advances.
- **2.2 Lyrics race off the provider.** `onStarted`/`onCancelled`/not-found
  (`music_provider.dart:1092-1139`) only change `_lyricsProviderStates`. Move that map to a
  `ValueNotifier` read by `lyric_providers_sheet.dart`; notify the provider only when the lyrics on
  screen change.
- **2.3 Delete per-notify copies.** Remove `PlaybackController` (no consumer in `lib/` or `test/`; it
  also copies state and runs a timer per position event, `playback_controller.dart:31-35,73-87`) and
  its projection in `notifyListeners`. `_captureSession` (`music_provider.dart:139-154`) builds a full
  `SessionCore` (`List.of` context, queue and order) on every notify only to compute its signature:
  compute the same signature string from fields directly, and build the snapshot only in `flush()`.
- **2.4 Narrow the broadest listeners (measure first).** `home_screen.dart:296,1096,1149,1272` call
  `context.watch<MusicProvider>()` inside helper methods, so the whole Home screen rebuilds per
  notify; `search_screen.dart` has 8 such sites. Count rebuilds per track change first, then narrow
  with `select` (Home's `_buildTopPicks` is the cleanest first candidate). Respect invariant 15.
  The queue `Selector` stays dropped (stale-field risk recorded in `PLAN-perf-battery.md`).
- **2.5 AutoMix analysis off the UI thread.** `analysis_service.dart:171-198` copies ~10 MB of PCM
  (`:185`) and de-interleaves ~2.6 M frames (`:188-195`) on the UI thread, after a 10 MB channel
  reply. Have the Java side write PCM to a temp file; a top-level worker function reads it,
  de-interleaves and analyses. Start analysis ~10 s after the track settles. Cache reuse
  (`AnalysisSource.network(cacheTo:)`, `:205-251`) is already there; only use it when the cache file
  is complete.
- **2.6 Defer what can wait.** Artist/album `prefetchMetadata` (`:4871`) and upcoming-lyrics races
  (`:4735`, capped to the top 3–4 providers) run ~1.5–2 s after the advance, via a `Timer` cancelled
  by the next track change. The **first** upcoming window resolve stays immediate (sub-500 ms start
  and skip-spam depend on it, `window_filler.dart:14`); only entries 2–4 wait.
- **2.7 Isolate decodes (measure first).** Only if Phase 0 shows them in T8/T9: palette quantise
  (`palette_service.dart:101-104`; `toByteData` stays on the UI thread, the worker returns plain
  ints) and `/player` JSON decode (pass `bodyBytes`, decode and walk in the worker). Workers are
  top-level functions with plain arguments. Session `jsonEncode` stays inline (rare, debounced, and
  sending the track graph costs as much as encoding it).
- **2.8 Hygiene.** Guard resolve-path `debugPrint`s with `kDebugMode`
  (`stream_resolution_service.dart:165-189`, `innertube_service.dart:947-986`,
  `po_token_webview.dart:138`). Not counted as a perf fix.
- Proof: the notify counter drops to ≤ 5 per track change; the first notify is synchronous; signature
  equality on fixtures; AutoMix analysis output identical to today's on a fixture.

### Phase 3: Transitions built for glass (M4, navigation and surfaces)

- **3.1 Glass page transitions.** Android today uses `PredictiveBackPageTransitionsBuilder`, which
  falls back to a 450 ms `FadeForwards` that fades both pages (glass goes flat) and paints a
  `ColoredBox(surface)` behind the outgoing page (`page_transitions_theme.dart:518-552`).
  - Before coding, audit each route type: album, artist and playlist pages have transparent
    scaffolds (`album_detail_screen.dart:801`, `artist_detail_screen.dart:544`,
    `playlist_detail_screen.dart:638`); `user_playlist_screen.dart:381` is black. Decide per route what
    covers the outgoing page so a slide never shows page-over-page overlap.
  - Glass variant only: Material You routes keep the default (invariant 12).
  - Incoming slides in over `Motion.page` (420 ms, `easeInOutCubicEmphasized`), outgoing parallaxes
    to −25%, no `FadeTransition`. Pop mirrors push and is shorter (~300 ms).
  - Predictive back is a separate shell refactor (the shell's root `PopScope(canPop: false)`,
    `main.dart:568`, blocks it). Not in this plan.
- **3.2 Tab switch: no animation.** `fade_indexed_stack.dart` fades out 150 ms, leaves an empty frame,
  then fades in 150 ms, as an opacity layer over the whole stack. Tabs are the most frequently used
  control (`remove-animations`), and Apple Music switches instantly; the tab bar indicator already
  gives the cue. Swap the index in the same frame and keep `IndexedStack` state.
- **3.3 Glass never fades.** `StepAsideForModals` (`root_navigator.dart:176-198`) and the floating
  mini entry (`mini_player.dart:199-207`): slide only, starting from below the screen edge so nothing
  pops in at full alpha, then drop from paint at the end.
- **3.4 Song options sheet.** `glass_options_sheet.dart`: replace the live `ImageFiltered` σ45 on an
  800 px decode (`:184-196`) with a baked backdrop, pre-baked at track change through a shared cache
  (today `BlurredBackdrop` has none, `blurred_backdrop.dart:138-200`, so a first open would have
  nothing to show). Drop the sheet surface's second blur (`:221`). Narrow the `Consumer` (`:131`).
- **3.5 Detail top bar.** `detail_glass.dart:429-470`: build the glass capsule once as `child`; drive
  only the scrim alpha and title fade from a derived `ValueNotifier`.
- **3.6 Library stagger.** `StaggerIn` replays when a card re-enters a lazy grid
  (`library_screen.dart:351,623,787,917`): play it only on a data set's first appearance, with today's
  approved values (40 ms step, clamp 8, 320 ms; invariant 11). Drop the nested
  `SliverFadeTransition` (`:1079`).
- Proof: for the components touched (route builder, StepAside, mini entry, dock), a test fails if an
  `Opacity`/`AnimatedOpacity`/`FadeTransition` is an ancestor of a glass lens mid-animation; tab
  index changes in the same frame with state kept; capsule build count constant while scrolling.

### Phase 4: Player morphs: transform, never layout (M4, player)

- **4.1 Lyrics morph.** `now_playing_screen.dart:1229-1540`: the `AnimatedBuilder` has no `child`, so
  every tick rebuilds the page and a new `LyricsScreen`. Build it once as `child`. Lay the hero out at
  its final size and animate it with `Transform` plus a clip instead of lerped `Positioned`
  (`:1315`); fixed font size with `Transform.scale` instead of a lerped `fontSize` (`:1451`); same for
  the glass buttons (`:1504,1521`).
- **4.2 Deck hide/show.** `:2062-2080` uses `SizeTransition`, so the `LayoutBuilder` at `:1012`
  re-lays out the `PageView`, main page and queue every frame. Overlay the deck and slide it with
  `Transform`; the lyric list's bottom inset comes from a `ValueListenable` applied at the end.
- **4.3 One decode per flight.** `cacheSize: t > 0.5 ? morph : hero` (`:1378,1390`) changes the image
  key mid-flight. Keep the hero decode for the whole flight.
- **4.4 Precache that hits.** The overlay precaches `CachedNetworkImageProvider(maxWidth: 800,
  maxHeight: 800)` (`global_music_overlay.dart:684-692`) but the player reads
  `ResizeImage(CachedNetworkImageProvider(url), width: 800)`; the keys differ, so each track decodes
  twice. One shared helper builds the provider for both. Lands before 4.1–4.6.
- **4.5 Queue warm-up.** `jumpToPage(1)` (`:2129`) builds the queue page in the morph's first frame.
  Warm it hidden once the player settles, as `_panelWarm` does for lyrics.
- **4.6 Dock flight.** `global_music_overlay.dart:434,514-531`: exclude the deck lens from
  `Opacity(playerAlpha)` (fade its own tint, or switch it to frosted for the flight); bake the
  sleeve's soft-edge mask once per track. Hoist the queue-morph gradient shader (`:2223-2245`).
- **Keep as is:** the player drag is 1:1 and releases into a velocity-seeded spring with a 400 dp/s
  flick rule (`global_music_overlay.dart:268-316`), as `gestures` asks. Nothing goes in the tracking
  path.
- **4.7 Player first open (measure first).** The player unmounts at t = 0 (`:407-411`); if T3's first
  frame is heavy, keep it mounted under `Offstage` + `TickerMode(false)` with the clock feed stopped.
- Not planned: `SnapshotWidget` over the page during a flight. Its default mode throws on platform
  views, a snapshot renders without the backdrop the glass lenses sample, and `CoveredGate` already
  stops painting at rest. Revisit only if T3 raster p90 is still over target after 4.1–4.6.
- Proof: layout counter on the player page constant across a lyrics morph and a deck hide/show;
  golden parity of the hero at t = 0, 0.25, 0.5, 0.75, 1; image-cache key equals the precache key.

### Phase 5: Playback visuals on the display clock

- **5.1 Mix visuals.** `transition_engine.dart:307` ticks every 30 ms; the backdrop, seek zone and
  mix badge step at 33 Hz on a 120 Hz screen. Keep the timer for audio only; drive visuals from a
  `Ticker` that interpolates engine progress, extrapolating at most 120 ms and never backwards
  (BitChord's rule).
- **5.2 Translation unfold (needs approval: lyric engine).** `lyric_sub_line.dart:578,622` steps a
  fixed 16 ms per `Timer.periodic(16 ms)`; use a `Ticker` with real elapsed time.
- **5.3 Track-change colour.** Colours land at 350 (nav), 380 (mini), 450 (backdrop), 800 (mesh) and
  900 ms (ambient). Proposed: one `Motion.colour` (600 ms). With album-adaptive accent on, first try
  `themeAnimationDuration: Duration.zero` on `MaterialApp` (`main.dart:315`) and check the AMOLED and
  accent cross-fades; scope the accent to the player only if that isn't enough.
- **5.4 Ambient backdrop.** `ambient_backdrop.dart:138`: fold the 0.85 into the image paint alpha
  (the `Opacity` becomes a full-screen offscreen pass during the cross-fade). Share one bake between
  the player and ambient washes.

### Phase 6: Audio bytes off the UI thread (M3; only if Phase 0 shows main-thread load while buffering)

- Reuse `lib/services/downloads/chunked_downloader.dart` (ranged 1 MB fetches, `.part` resume,
  retries) instead of writing a new proxy. just_audio's proxy requires a 200 response, so `Range`
  can't be added inside `LockCachingAudioSource`.
- Lower-risk variant first: ExoPlayer plays the network URL directly
  (`useProxyForRequestHeaders: false`, UA applied natively), while `ChunkedDownloader` fills the
  cache in a background isolate. Check ExoPlayer actually sends the UA.
- Ship behind a debug flag; A/B start time, gapless and offline replay on device before switching.

### Phase 7: Platform polish

- **7.1 Refresh rate that survives (measure first).** `MainActivity.java:181-217` sets
  `preferredDisplayModeId` in `onResume` only, and the manifest handles `screenSize|density` itself,
  so a resolution switch never re-applies it. Re-apply from a `DisplayManager.DisplayListener` and
  `onConfigurationChanged`. Add `preferredRefreshRate` / `Surface.setFrameRate` only if
  `120hz_frame_percentage` shows the app isn't getting 120.
- **7.2 Thermal guard.** Same file, after 7.1. At `THERMAL_STATUS_SEVERE` skip AutoMix analysis (plain
  crossfade) and stop the ambient clock (BitChord: back-to-back analyses held a phone at SEVERE "with
  every frame of the UI missing its vsync").
- **7.3 Fonts.** Bundle Caveat (`library_hero_artwork.dart:64`) and any italic or w300 face the
  default family actually uses (`settings_screen.dart:1430`, `app_font.dart:116`). Runtime fetching
  stays on: the font picker depends on it (`app_font.dart:11-13,40-50`).
- **7.4 Image decode sizes.** `search_grid_cards.dart:222`, `track_list_column.dart:48`: add
  `cacheWidth`.
- Dropped: touch resampling. Its default −38 ms offset adds latency on 120 Hz panels that already
  batch touch to the frame, which works against 1:1 tracking.

### Phase 8: One motion system

- **8.1 Tokens first (before Phases 1, 3 and 5).** Keep the existing names in
  `lib/design/tokens/motion.dart` (`fast 140`, `normal 220`, `emphasized 320`, `sheet 380`,
  `page 420`, `ambient 900`, `spring` k520/0.78, `springSoft` k340/0.85, `springSnappy`). Add only
  what is missing: `colour` (600 ms), `ambientFrame` (33 ms), `panelSpring` (k195, ζ 1.0, today's
  overlay value) and `pageExit` (300 ms). New code uses tokens.
- **8.2 Rules** (added to CONTEXT.md):
  - One transition is driven by one controller; its parts share one timing family (today's lyrics
    morph is 420 ms with a 200 ms panel fade and a 700 ms deck rise: unify, decision 4).
  - Never animate opacity above or around glass; reveal glass by transform.
  - Morphs animate `Transform`, never layout.
  - Gesture-driven surfaces use velocity-carrying springs; interrupting reverses from the current
    value.
  - Overshoot only on press release. State-change overshoots that break invariant 16:
    `settings_segmented.dart:58`, `liquid_switch.dart:118,124`, `accent_settings_card.dart:155`,
    `explore_top_pill.dart:230,327`, `glass_options_sheet.dart:949` (elasticOut), `:1024`,
    `account_screen.dart:165,356,380,399` (decision 4).
  - Frequency decides whether something animates (`remove-animations`).
  - Exits are shorter than entries and leave the way they came (`choreograph`).
  - Every animation states its reduced-motion behaviour; the token layer resolves to zero (or a short
    cross-fade for spatial moves) when `MediaQuery.disableAnimationsOf` is set. Only 32 files check it
    today.
  - Motion decorates state; with animations off every screen reaches the same end state.
  - A spring that starts on an expensive first frame waits for it.
- **8.3 Guard with a ratchet.** A test counts raw `Duration(milliseconds:` and `Curves.` literals in
  `lib/` outside `design/tokens/` and the lyric engine (285 and 166 today) and fails if the count
  rises. Files are migrated only when an earlier phase touches them; no bulk migration (it has the
  least frame benefit of anything here).
- **8.4 Cleanup.** Remove `flutter_animate` (declared, imported nowhere). Merge the two `StaggerIn`
  classes (`home_sections.dart:588`, `stagger_in.dart:7`) without changing approved values.
- **8.5 Haptics map (optional, decision 6).** 235 `HapticFeedback` calls in 68 files with no central
  toggle or event map (`motion-and-haptics` rules 5 and 8).

---

## 4. Rejected

- Lowering blur sigma or removing glass: changes the UI. Frosted mode is already a choice.
- Capping the app at 60 Hz: the opposite of the brief.
- Throttling the lyric sweep: undoes the motion work, and only runs where it is needed.
- More `RepaintBoundary`s as the fix: no raster cache on Impeller; Dart paint time only.
- Disabling Impeller, or the merged-thread opt-out (the flag is disabled in 3.47.1; the app would
  crash at launch).
- Shrinking the ExoPlayer buffer: more radio wake-ups, risks gapless.
- Pausing decorative loops during scrolls and route animations: those frames are drawn anyway.
- `SnapshotWidget` page snapshots and touch resampling (reasons above).

## 5. Tasks and waves

Lanes (one task at a time per file): L1 `music_provider.dart`; L2 `now_playing_screen.dart`; L3
`global_music_overlay.dart`; L4 `mini_player.dart`; L5 `MainActivity.java`; L6
`analysis_service.dart`; L7 `main.dart`; L8 `library_hero_artwork.dart`.

| ID | Task | Files | Test first |
|---|---|---|---|
| T0a | PerfTrace: > 16.6 ms count, quiet per-frame log | `lib/core/perf_trace.dart` | a 17 ms frame reports `over16=1` |
| T0b | Integration harness + local audio fixture | `pubspec.yaml`, `integration_test/`, `test_driver/` | smoke T3; summary has `frame_build_times` |
| T1 | Missing motion tokens + ratchet guard | `lib/design/tokens/motion.dart`, guard test | guard fails on an added literal |
| T2 | `AmbientClock` | `lib/design/motion/ambient_clock.dart` | FakeAsync: no subscribers no timer; phase held; ≤ 30 requests/s |
| T3 | Equalizer icons and vinyl on the clock | `animated_equalizer_icon.dart`, `collection_kit.dart`, `explore_vinyl.dart` | golden at fixed phase; frame counter |
| T4 | Orb viewport gate + pipeline warm-up | `library_hero_artwork.dart` | off-viewport orb requests no frames |
| T5 | Mini pill `distinct` | `mini_player.dart` | 5 events, same pixel → 1 build |
| T6 | Hidden listeners: lyrics `select`, tabs muted under search | `lyrics_screen.dart`, `main.dart` | `TickerMode` false under the overlay |
| T7 | Notify counter, then leading/trailing coalesce | `music_provider.dart` | counter records baseline; first notify sync; burst ≤ 5 |
| T8 | Lyric provider states to `ValueNotifier` | `music_provider.dart`, `lyric_providers_sheet.dart` | sheet updates; provider notifies only on lyric change |
| T9 | Delete `PlaybackController`; signature without snapshot | `music_provider.dart`, `playback_controller.dart`, `session_store.dart` | signature equals old string on fixtures |
| T10 | AutoMix PCM via temp file + worker | `analysis_service.dart`, Java side | output identical on a fixture |
| T11 | Defer prefetch (entries 2–4 only) | `music_provider.dart` | first upcoming resolves immediately; prefetch after 1.5 s |
| T12 | Glass page transitions (after route audit) | new builder, `lib/theme/glass_theme.dart` | no `FadeTransition` above a lens; Material You unchanged |
| T13 | Instant tab switch | `fade_indexed_stack.dart` | index changes same frame; state kept |
| T14 | StepAside + mini entry slide-only | `root_navigator.dart`, `mini_player.dart` | no `Opacity` above a lens mid-animation |
| T15 | Options sheet pre-baked backdrop | `glass_options_sheet.dart`, `blurred_backdrop.dart` | no blur filter in the sheet once baked |
| T16 | Detail top bar `child:` split | `detail_glass.dart` | capsule build count constant while scrolling |
| T17 | Library stagger first appearance only | `stagger_in.dart`, `library_screen.dart` | re-entering item doesn't replay |
| T18 | Shared hero image provider | `global_music_overlay.dart`, `now_playing_screen.dart` | cache key equals precache key |
| T19 | Lyrics morph with `Transform`, one decode | `now_playing_screen.dart` | layout counter constant; hero goldens |
| T20 | Deck hide/show with `Transform` | `now_playing_screen.dart` | layout counter constant |
| T21 | Dock lens fade + baked mask | `global_music_overlay.dart` | lens not under `Opacity` |
| T22 | Mix visuals on a ticker | `mix_overlays.dart`, `transition_engine.dart` | evenly spaced, monotonic steps at 120 Hz |
| T23 | Refresh-rate re-apply, then thermal guard | `MainActivity.java` | native; `dumpsys display` |
| T24 | Bundle Caveat and used faces | `pubspec.yaml`, `assets/` | font resolves with fetching blocked |
| T25 | Ambient backdrop alpha + shared bake | `ambient_backdrop.dart`, `blurred_backdrop.dart` | pixel parity with today |

Waves:
1. Parallel, no device needed: T0a, T0b, T1, T5, T10, T13, T16, T17, T24.
2. Parallel by lane: T2 → T3, T4, T6; T7 → T8, T9 → T11; T12, T14 (after T5), T15 (after T25 or with
   it).
3. After you run the Phase 0 baseline: T18 → T19 → T20, T21; T22; T23; measure-gated steps (2.4,
   2.7, 4.7, Phase 6, 5.2 if approved).
4. Whole-branch review and a before/after table from the Phase 0 harness.

## 6. How it gets built

Follows `.kiro/steering/workflow.md` and superpowers' `subagent-driven-development`.

- **Branch:** `perf/motion-120fps` in a git worktree off `master`. Nothing lands on `master` without
  you.
- **Ledger:** `.superpowers/sdd/motion-120fps/progress.md` records task state, commits and rulings.
- **Per task:** Opus writes a self-contained brief (files and lines, the change, what must not
  change, the failing test first, the gates, the invariants, the skills to read); a fresh Sonnet 5.5
  (xhigh) implementer does it test-first and commits; a fresh Sonnet 5.5 (xhigh) reviewer checks it
  against the brief; Opus reads the diff, runs the gates and records a ruling.
- **Device:** no phone is connected over adb now. Wave 1–2 tasks are proven by unit and widget tests;
  wave 3 waits for your Phase 0 baseline.

## 7. Decisions (made 2026-11-23, user delegated them)

1. **Loops at ~30 fps on the ambient timer** for equalizer bars, the Library orb's idle drift and the
   vinyl. They are small or slow, so 30 steps a second reads as continuous; each step at 120 Hz
   forces a whole-scene frame, which is the heat. Direct manipulation (dragging the orb) runs at
   display rate. Skeletons and the Explore mesh stay at display rate.
2. **Route transition: horizontal slide with parallax** (incoming from the right, outgoing to −25%,
   pop mirrors it, shorter). Transparent shell pages get the shell's baked ambient image painted
   behind them inside the route while it animates, so the page looks identical to rest and never
   shows the page underneath. Glass theme only.
3. **Tab switch: instant.**
4. **Approved:** one 600 ms track-change colour timing; state-change overshoots removed (the project's
   own invariant 16); the lyrics morph's panel fade folded into the morph's own controller via an
   `Interval`. The deck's slow idle hide (700 ms) is a different moment and stays.
5. **Translation unfold on a vsync ticker: approved**, with identical duration and curve (parity
   test). It changes how time is measured, not how it looks.
6. **Haptics map: later.** It does not affect smoothness.
7. **Phase 6 only after Phase 0 shows main-thread load.**
8. **Waves 1–2 start now.** Each step is a confirmed mechanism with a test; wave 3 waits for the
   device baseline.

## 7a. Original options (kept for the record)

1. Equalizer, orb and vinyl loops at ~30 fps on a timer (proposed; reverses the earlier "full rate"
   call), 40 fps (BitChord), or keep full rate. Skeletons and the Explore mesh stay at display rate.
2. Route transition: horizontal slide with parallax (proposed, iOS-like) or Material shared-axis.
3. Tab switch: instant (proposed) or a ≤ 150 ms content-only fade below the glass.
4. Small visible changes: one 600 ms track-change colour fade; removing state-change overshoots; one
   timing family for the lyrics morph. Approve or keep today's.
5. Translation unfold on a ticker (5.2): it touches the lyric engine.
6. Central haptics map and toggle (8.5): in this plan or later.
7. Phase 6 (audio proxy) only after Phase 0 shows main-thread load (proposed), or now.
8. Waves 1–2 may start before you run Phase 0 on your phone (proposed: yes; each step is a confirmed
   mechanism with its own test).
