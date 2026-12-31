# BitChord: changes since snapshot 7d956f2 (2026-10-19) to the 2026-11-23 snapshot

Reference only. BitChord is GPL-3.0 (its web automix is AGPL). We copy behaviour and numbers, never
code. Method: old zip `BitChord-7d956f2…zip` vs the current `BitChord-main/`, diffed with git
(615 files, +79,685 / −7,285). No files were deleted or renamed. There is no CHANGELOG; the README
adds one feature line (README.md:77) and the only new doc is `web/docs/automix.md`.

Path prefixes: `APP/` = `app/src/main/java/com/music/bitchord/`, `SUI/` =
`sharedUi/src/jvmSharedMain/kotlin/com/music/bitchord/`, `SH/` = `shared/src/{commonMain|jvmSharedMain}/kotlin/com/music/bitchord/`.

Not read in detail: the web automix TypeScript source (its doc was used), the C++ USB transport,
most of `PlaybackService.kt` (+2,355 lines), most of `SettingsSheet.kt`, and the bodies of HomeScreen
and SearchScreen.

## 1. New features

### Automix "loop mix" (beat-matched DJ transition)
- The outgoing song loops an instrumental stretch of up to 4 bars near its end; the incoming song
  enters on its own instrumental loop with the bass cut, stretched to the outgoing tempo; one master
  tempo ramps between the BPMs; bass swaps; the outgoing loop drains through a rising high-pass
  (`SH/playback/smart/LoopMix.kt:26-43`).
- Numbers (`LoopMix.kt:46-103`): loops of 4, then 2, then 1 bars; enter 4 bars, exit 2, settle 2;
  tempo ramp ≤ 2.5 BPM per bar over 2–24 bars; a loop may be ≤ 3% sung, no sung run > 0.2 s, vocal
  mask must cover 80%; lyric guards 0.3 s before a loop, lines padded 0.15 s / 0.35 s; loop loudness
  ≥ 0.6× its surroundings, RMS < 0.01 is silence; search the last 60 s / first 45 s; 25 ms handovers,
  bass cut −18 dB, high-pass 20 → 1500 Hz.
- Gates (`SH/playback/smart/TransitionPolicy.kt`): beat-match needs grid confidence ≥ 0.55 (:48),
  DJ-assisted crossfade ≥ 0.2 (:54); BPM 40–220 (:57-58); incoming rate 0.9–1.25 (:60-70, slowing
  down smears); vocal threshold 0.25 on the open-unmix mask (:87-97).
- Renderer: native C++ (`native/loopmix/loop_mix_renderer.h`), two decks through Signalsmith Stretch
  following per-beat knots so tempo changes land on the beat and loop seams are sample-exact; runs
  inside the outgoing player's audio sink; RBJ biquads; 0.4 s pre-roll. Kotlin wiring:
  `APP/playback/loopmix/LoopMixSession.kt`, `APP/playback/CrossfadeController.kt:1210, 2499-3019`.
- Beat model: "Beat This!" (MIT) on ONNX Runtime (`SH/playback/smart/BeatTracker.kt:35-48`). Only
  MatMuls are int8; the old fully quantised model "found no beats at all" (:232-243). Custom ORT AAR
  with only needed ops (~25 MB smaller per ABI, `app/build.gradle.kts:436-442`). The 31 MB of models
  download from the GitHub release on first use, SHA-256 checked (`APP/playback/smart/AutomixModels.kt:22-81`).
- Fallback: two kicks at the join (low-band ≥ 0.5) get a bass handoff, otherwise a sweep; ECHO_RIDE is
  never chosen (`SH/playback/smart/TransitionPlanner.kt:289-317`).
- Visuals: Mix View popup with deck waveforms at 40 bins/s (`SUI/ui/player/MixViewPopup.kt`);
  artwork dissolve with an AGSL value-noise mask, 3 octaves, softness 0.20
  (`APP/ui/player/AndroidAutoMixReveal.kt:139-187`), 2.6 s window (0.8 s min), 0.6 s lag, 1.5 s lead,
  blur from 20 dp (`SH/playback/AutoMixVisualState.kt:5-58`).
- Web: same engine in `web/app/src/playback/automix/` with essentia.js + Beat This!, a 40 ms servo with
  ±3% rate nudges.

### Bit-perfect output (USB DAC, DAP exclusive, Android 14 mixer)
- Direct USB through libusb on the isochronous endpoint, Android's driver detached; volume through
  the DAC's Feature Unit from −40 dB (`APP/playback/audio/bitperfect/usb/UsbDirectTransport.kt:52-60`, `UsbVolume.kt:183`).
- AAudio exclusive for DAPs, pinned to wired output, ≤ 3 rate attempts (`ExclusiveTransport.kt:37-48,126`).
- Android 14 bit-perfect mixer, route re-checked every 250 ms (`MixerTransport.kt:25-38,136`).
- Own sink because Media3's converts 24/32-bit to float and fades the first 20 ms after start/seek,
  corrupting DoP (`BitPerfectAudioSink.kt:29-55`); device released after 30 s paused (:649).
- Conversion for DACs that can't take a track: windowed-sinc (64 zero crossings, cutoff 0.96, Kaiser
  β 10.06), TPDF dither, 0.891 headroom; never labelled bit-perfect (`DacFormatConverter.kt:22-33,232-243`).
- Volume slider linear in dB from −80 dB, 16 steps (`DacVolume.kt:27-41`); HUD hides after 1.5 s
  (`APP/ui/components/DacVolumeHud.kt:139`).

### Replay Year stories (`APP/ui/replay/year/*`)
- Animated 9:16 cards, each scored with the song's "best part" (`ReplayYearStories.kt:91-105`).
- Two private ExoPlayers alternate for preloading; never touch queue/history/scrobbles; fade 500 ms
  in / 420 ms out (`ReplayYearAudio.kt:23-48,217-220`).
- Card transitions rotate zoom/rise/sweep: 420 ms enter, 320 ms exit, zoom from 0.82 or 1.18; reduced
  motion 220/180 ms fades (`ReplayYearStories.kt:321-338`). Haptics on beats (`ReplayYearMotion.kt:78-81`).
- Best part from YouTube's "Most replayed" heatmap (`BestPart.kt:34-89`): skip first 5 s / last 30 s,
  songs < 60 s ignored, ≥ 10 markers, peak +8% over trend and +0.03 absolute, smoothing ±4.5 s, trend
  = median over ±45 s floored at 0.05; fallback 30% in but not before 20 s. Player gets a "Best Part"
  pill (`SUI/ui/player/PlayerControls.kt:558-561`).

### Google Drive backup and multi-device Replay
- Daily/weekly/monthly, Wi-Fi only by default (`APP/data/backup/DriveBackup.kt:40-75`); per-device
  partitions (`ReplaySync.kt:22-31`); peers' months merged only when read, never double-counted
  (`APP/data/stats/PeerListening.kt:10-25`).

### Home and browse
- Top Picks for You: 3:4 cards, queues fetched on tap (`SH/data/TopPicks.kt:25-42`, `SUI/ui/screens/TopPicksShelf.kt:125-145`).
- Mixes page: named mixes, My Mixes carousel, mood shelves (`SUI/ui/screens/MixesScreen.kt:64-73`).
- Replay Year button beside the wordmark (`SUI/ui/screens/HomeScreen.kt:156,485-487`).
- Toggles to hide Recents, videos, Top Picks and moods (`AppSettings.kt:516-525`).

### Music videos
- Picture from a silent second ExoPlayer slaved to the audio clock: seek if drift > 450 ms, ignore
  < 25 ms, else nudge rate ±10%; sync every 250 ms, 1.5 s cooldown after seek; 1080p, 480p metered
  (`APP/ui/player/MusicVideoPlayer.kt:60-95,493-523`). Landscape layout
  (`SUI/ui/player/MusicVideoLayout.kt`), "Prefer music-only version" (`APP/playback/MusicOnlyPlayback.kt`).

### Sources and streaming
- Direct Source Stream: a higher-ranked addon plays from the first note; read-ahead limited to the
  next track within 25 s of the transition (`APP/playback/DirectSourceGate.kt:24-42,62`).
- StreamLengthProbe catches 30 s previews served as full songs (`APP/data/sources/StreamLengthProbe.kt`).
- AddonAuth: hardware key attestation, opt-in per addon (`APP/data/sources/addon/AddonAuth.kt`).
- YouTube Premium audio (itag 774, ~256 kbps Opus) when the user has Premium (`AppSettings.kt:386-397`).

### Smaller additions
Lyrics share video at 30 fps; offline playlists; playlist sync and Liked auto-download via
WorkManager; Quick Settings tile; neon and monochrome launcher icons; Vazirmatn for Persian/Arabic
lyrics; full Korean translation; sleep-timer fade-out; TV AMOLED player style; backend presence counts
"browser". Wear OS module unchanged.

## 2. Improvements to existing features
- Player backdrop: `PlayerTheme` enum (DEFAULT mesh, LEGACY blobs, SIMPLE blurred cover) replaces a boolean (`SH/data/settings/PlayerEnums.kt:31-40`).
- Mesh: palettes in an 8-entry LRU, quantised off the main thread; blobs fade on smootherstep with 16 stops because linear "showed as a ring" (`SUI/ui/player/MeshGradient.kt`).
- Lyrics: steeper falloff alpha `1, 0.74, 0.6, 0.48, 0.4, 0.34` (`SUI/ui/player/PlayerLyrics.kt:383-391`); single-line strip with a fixed 20 sp line box, each line fades over 28% of its length clamped 160–700 ms, next slides up 340 ms by 35% of its height (:2805-2811, 2942-2957); lyric clock handles pause/resume/seek glides (`SUI/ui/player/LyricClock.kt:104-205`).
- Player sheet: tapping the mini mid-close reverses from the current position; touches pass through while closing (`APP/ui/player/PlayerSheetMotion.kt:170-185,233-252`).
- Queue: swipe commits at 45% width (`SUI/ui/player/QueueSwipeRow.kt:243`); multi-select; undo.
- Search filter tabs became `PillSegmentedControl`. Nav bar: search folds into the pill when expanded; tapping the active tab scrolls to top over 550 ms; 16:9 accessory art for videos.
- Cache safety: partial addon files dropped; a Tidal DASH manifest is never mistaken for audio; YouTube bytes only finished by YouTube (`APP/playback/AudioCache.kt:535-572,1065-1127`).
- Images: maxres/sd thumbnails fall back to hqdefault on 404, remembered per process (`APP/data/YouTubeThumbnailFallback.kt`); hardware bitmaps off on emulated GPUs.
- "Stop on task removed" defaults to true; release logging silenced for Media3, JUL and SLF4J.

## 3. Motion and performance (most relevant to `PLAN-motion-120fps.md`)

### Frame pacing
- Compose's per-frame refresh-rate votes disabled (`APP/BitChordApplication.kt:95-101`): on API 35+
  they re-voted every frame; Samsung logged ~8,000 lines in 2 min and the votes reset the app's own
  request.
- Decorative loops capped with `MOTION_FRAME_GAP_MS = 25L` (`SUI/ui/components/Common.kt:698-708`):
  "a 14dp glyph alone kept a 120Hz phone redrawing the screen without pause until it ran hot and
  throttled", because the glass bars re-blur what they sample.
- AutoMix reveal driven per display frame, extrapolating audio progress by ≤ 0.12 s, never backwards
  (`SUI/ui/player/AutoMixRevealClock.kt:13-49`).
- Springs wait out expensive first frames: the menu waits two frames plus ≤ 150 ms for its snapshot
  (`APP/ui/components/IosMenu.kt:236,459-475`).
- Skip glyph: front part 210 ms so consecutive frames change less at every refresh rate, tested at
  60/90/120 Hz (`SUI/ui/player/PlayerSkipMotion.kt:50-53`).

### Animation specs
| Element | Spec | Source |
|---|---|---|
| Mini play/pause morph | spring(LowBouncy, StiffnessLow) | `SUI/ui/player/PlayerPlayPauseMotion.kt:55-57,118` |
| ↳ pinch dip | to 0.12, spring(1.0, 2500), returns within 0.03 | :61-63,130 |
| ↳ return | spring(0.68, 322), ~0.35 s, peak ~1.05 | :64-66,141 |
| Expanded play/pause | spring(0.68, 170), scale 0.35–1.08, blur 16% of slot, press 0.90 over 100 ms | `SUI/ui/player/ExpandedPlayPauseMotion.kt:33-50,104-108,141-179` |
| Skip conveyor | 600 ms Hermite (start slope ≤ 2); press disc 1.7× at 0.08 alpha, 45/125/100 ms | `PlayerSkipMotion.kt:45-131` |
| Menu open / close | spring(NoBouncy, 600) / 170 ms FastOutSlowIn; reduced 120/100 ms | `IosMenu.kt:476-486,592-593` |
| Switch | thumb spring(0.78, 700); press stretch 1.18 spring(0.7, 900) | `APP/ui/components/IosSwitch.kt:73-82` |
| Segmented pill | spring(0.8, MediumLow) | `SUI/ui/components/PillSegmentedControl.kt:106,218` |
| Volume HUD | spring(0.82, 520); stretch 1.07 over 90 ms then spring(0.42, 380) | `DacVolumeHud.kt:182-214` |
| Queue swipe / rows | 180 ms out, 160 ms arrival, 220 ms return / 160 in, 140 out | `QueueSwipeRow.kt:130-166`, `PlayerQueue.kt:311-313` |
| Mix View popup | fade 180 ms + scale from 0.92 over 220 ms | `MixViewPopup.kt:191-192` |
| Mesh colour fade | 900 ms | `ArtworkMeshBackdrop.kt:737` |

All respect "reduce animation" and snap state changes made while the app is hidden.

### Blur and glass
- Player mesh blur baked into a 32-texel texture with 3 box passes: "The old backdrop paid a 60Hz blur permanently" (`SUI/ui/player/ArtworkMeshBackdrop.kt:391-401,715-725`).
- Snapshot backdrops instead of live blur for menus and drawers; live blur re-rendered the source every frame and "made the panels stutter" (`APP/ui/components/backdrop/backdrops/SnapshotBackdrop.kt:31-46`); menu snapshot at 0.25 scale; released 400 ms after close.
- Live blur over a playing Canvas sampled at 1/10; top fade blur at 1/3 (full resolution cost ~5 ms of GPU per frame against 8.3 ms).
- Glass goes flat during an AutoMix; settings `glassPerformance`, `progressiveBlur` (off by default, "it costs frames"), `disableBlendEffects`.

### Drawing less
- The page under a fully open player skips drawing but keeps composing (`MainActivity.kt:631-633,2953-2967`).
- Artwork and playing-bar loops pause when Now Playing is up, in the background, and while scrolling; loops resume where they stopped (`TopPicksShelf.kt:600-693`).
- One video decoder per row: the most visible card wins; mount 400 ms after settle, release after 1 s.
- Top Picks images wait for Home's feed (cold start was ~1/3 s slower to Recents otherwise).

### Thermal
- No new analysis at `THERMAL_STATUS_SEVERE`: back-to-back analyses "held a phone at SEVERE with every frame of the UI missing its vsync" (`APP/playback/smart/TrackAnalyzer.kt:107-136`).
- Blocking player releases moved off animated frames.

## 4. Removed
`legacyMeshGradient` (→ `PlayerTheme`), `homeRecentsViewType`, Quality/DownloadQuality/AutomixPerformance
sheets, Hero shelf (→ Top Picks), equalizer `PresetSheet`, song-info dialog pages, player tint
locals, random filter variants and echo exit, the broken int8 model, models inside the APK, the old
USB probe (moved into `bitperfect/`), the top-bar readability scrim.

## 5. Worth porting to Mine Music
1. Stop drawing what nobody sees: decorative loops at ~25 ms gaps, paused under the player, while scrolling and in the background, resuming from the same phase. (In `PLAN-motion-120fps.md` Phase 1.)
2. Snapshot-and-blur-once for menus and sheets instead of live blur. (Phase 3.4.)
3. Bake player backgrounds once per song. (Already done for the wash; Phase 5.4 shares it.)
4. Drive progress-coupled visuals from the display frame, extrapolating ≤ 120 ms. (Phase 5.1.)
5. Play/pause and skip motion numbers above.
6. Menu choreography: wait two frames, spring(1.0, 600), close 170 ms, rows in their own layer.
7. Thermal SEVERE guard for analysis. (Phase 7.5.)
8. Best part from the "Most replayed" heatmap.
9. Smootherstep fades, fading edges on overflowing titles.
10. YouTube thumbnail 404 fallback to hqdefault.
11. Loop-mix rules, if beat tracking is ever added.
