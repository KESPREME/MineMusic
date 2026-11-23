# PLAN: AutoMix v2 ("Apple Music level or better, DJ-like")

Status: COMPLETE research draft v1 (no code changed). Spikes S1-S4 in §4 must pass before P1 feature work.

## §0 Findings: what exists today (read from code, not assumed)

Paths relative to repo root. All numbers are from code unless tagged [assume].

**Planner** [transition_planner.dart](/d:/Projects/music_streaming_app/lib/services/transition/transition_planner.dart)
- Tiers: none / crossfade / smart / beatmatched. Fade length: outro length clamped 3-10 s (`smartMinFadeMs`/`smartMaxFadeMs`, transition_planner.dart:113-114), else the user's 1-12 s; max 1/3 of song (:101).
- Start = `contentEnd - fade` (content end from RMS silence scan). Incoming cue = first audible frame (max 8 s skipped) or its first downbeat after that. No phrase concept; no structure (intro/drop/breakdown) analysis; no key.
- Beat-match gate (`_alignOnBars`, :238-): both beat confidence ≥ 0.55, both have downbeats, tempo ratio after octave fold within **±4 %** (`maxTempoDeviation`), overlap = round(fade / bar) bars (so 1..4 bars at 120 BPM; typical 2-5 bars), start = latest outgoing downbeat ≤ `contentEnd - overlap` (rejects if > 1.5 bars early). Without "match tempo" setting only ±1 % pairs are bar-aligned.
- Everything else (BPM gap > 4 %, low confidence, no analysis yet) = plain equal-power crossfade of 3-10 s (smart) or user length.

**Rendering / control** [transition_engine.dart](/d:/Projects/music_streaming_app/lib/services/transition/transition_engine.dart), [audio_service.dart:981-1013](/d:/Projects/music_streaming_app/lib/services/audio_service.dart:981), [decks.dart](/d:/Projects/music_streaming_app/lib/services/playback/decks.dart)
- Two just_audio `AudioPlayer`s (ExoPlayer). Standby is `prepareStandby` (cue + rate) ~4 s before start (`armLeadMs` :312), `playStandby()` when the active player's *reported* position ≥ `startAt - 20 ms` (:`_tickArming`). Start jitter = timer tick (arm tick 40 ms) + platform channel + AudioTrack start: tens of ms, differs per mix.
- Volume = **Dart timer, `fadeTickMs = 30`** (:315) -> `AudioService._applyGains` -> two `setVolume` method-channel calls per tick, "single flight, latest wins" (audio_service.dart:990-1015). Gain curve is equal-power sin/cos with `1/sqrt(in+out)` headroom trim ([fade_curves.dart](/d:/Projects/music_streaming_app/lib/services/transition/fade_curves.dart)). Volume steps are heard as ~30 ms-wide stair-steps whenever the UI isolate is busy (the engine records `maxTickGapMs` for exactly this).
- Progress `p = max(pOut, pIn)` from *player positions*, monotonic (`_lastP`).
- Handoff (session moves to incoming) at p = 0.5 via `swapDecks`; role swap, no seek.
- Tempo match = `AudioPlayer.setSpeed` on incoming (ExoPlayer Sonic time-stretch, pitch preserved), then `_easeRateBack` timer walks it back to 1.0 after the mix. Pitch is never touched.
- [PhaseLock](/d:/Projects/music_streaming_app/lib/services/transition/phase_lock.dart): after start, reads both positions every 100 ms, median of 3, deadband 8 ms, ≤ ±3 % speed trim, step 0.25 %, gives up above 250 ms error. It exists because the start is imprecise; it corrects by *speed*, so a 40 ms start error takes ~1.5 s (horizon) of drift to remove = audible flam for the first 1-2 s of the mix.
- **No EQ, no filters, no bass swap, no echo/reverb, no limiter.** The only existing DSP is the user EQ (`AndroidEqualizer`, [audio_service.dart:260](/d:/Projects/music_streaming_app/lib/services/audio_service.dart:260)) which sits per player and is global.
- Loudness: [level_plan.dart](/d:/Projects/music_streaming_app/lib/services/transition/level_plan.dart): BS.1770 per-second LUFS of both songs over the middle half of the overlap; |Δ| < 1.5 LU ignored, clamp 12 LU; attenuation only (volume ≤ 1): louder incoming starts attenuated and is released over 8 s (`defaultReleaseMs`), quieter incoming = outgoing pulled down by Δ over first 35 % of fade. Not used outside transitions (no steady-state normalisation).
- Analysis: [analysis_service.dart](/d:/Projects/music_streaming_app/lib/services/transition/analysis_service.dart) -> platform channel `mine_music/audio_decode` `decodeToFile` ([AudioDecoder.java](/d:/Projects/music_streaming_app/android/app/src/main/java/com/example/music_streaming_app/AudioDecoder.java): MediaExtractor+MediaCodec, box-filter resample to **11 025 Hz stereo 16-bit**, PCM to temp file) -> `Isolate.run(analyzePcmFile)` ([audio_analyzer.dart](/d:/Projects/music_streaming_app/lib/services/transition/audio_analyzer.dart)). One song at a time, waits `analysisDelay = 10 s` into the playing song; Wi-Fi only unless allowed; ThermalService gate; cooldown 10 min after failure; SQLite cache `track_analysis_v1.db`, 1000 rows, ~3 KB each; `TrackAnalysis.currentVersion = 2`.
- Beat tracking: pure Dart. Spectral flux (FFT 1024, hop 256 @ 11 025 Hz = **23.2 ms frames**), kick-band-weighted envelope, autocorrelation with harmonic scoring (60-200 BPM), comb search over period ±4 % in 0.25 % steps and phase in 0.5-frame steps, downbeat = best of 4 offsets by kick energy, **one constant tempo per song (no tempo-change handling)**, confidence = segment agreement × contrast. Beat position quantisation 23.2 ms/2 -> **±12 ms best case** grid error before any drift; real songs with swing/live drift more.
- Not analysed: key, per-bar energy / sections (intro, drop, breakdown, outro structure beyond one decay scan), vocal presence, spectral bass energy, transient density.
- Offline harness: none for the mix itself. Planner/level plan are pure-function tests. `level_plan.dart:20` mentions a mix lab, but `tool/` holds only `icon/ perf/ release/ regen_banner.ps1` (checked): `tool/mix_lab.dart` does not exist.
- Build facts: no NDK/CMake in `android/app/build.gradle.kts` (checked: no `externalNativeBuild`, no `ndk`); Java/Kotlin only (`AudioDecoder.java`, `EqualizerChannel.java`, `AppChannel.java`, `MainActivity.java`). `compileSdk/targetSdk 36`, `minSdk = flutter.minSdkVersion`. `dependency_overrides: {}` (pubspec.yaml:54).
- Playback stack facts: just_audio **0.10.5** bundles its Android side (Media3 **1.4.1**, `just_audio-0.10.5/android/build.gradle:51`). The ExoPlayer is built in `AudioPlayer.java:777-806`; it wraps `new DefaultRenderersFactory(context)` at :780 (no hook for an `AudioSink`). Offload is **on** today (`audio_service.dart:296-298`: `AndroidAudioOffloadMode.enabled`, gapless required). Offload sends compressed data to the DSP, so no PCM processor can see it. `useLazyPreparation: true`, `maxBufferDuration 15 min`, `maxSkipsOnError: 2`.
- Licences (checked): our [LICENSE](/d:/Projects/music_streaming_app/LICENSE) and README:218-228 = **GPL-3.0**. BitChord = GPL-3.0 (`BitChord-main/LICENSE`), but `BeatTracker.kt` header says "Ported from Orchard ... AGPL-3.0 or later", and `web/docs/automix.md` says its web engine is AutoMix by David Finnegan (AGPL-3.0). Rule used below: behaviour and numbers only, no code from BitChord (lead's instruction), even though GPL-3 to GPL-3 would be legally compatible for the non-AGPL files.

**Audible weaknesses today (derived):**
1. Start jitter + position-estimate error -> flam for first 1-2 s; lock only fixes via speed.
2. No bass management: two kicks + two basslines overlap = muddy/boomy low end at the mid-point (+3 to +6 dB of 40-120 Hz at p = 0.5 even with equal-power; correlated bass sums coherently).
3. 30 ms Dart volume stairs; UI jank = zipper noise / uneven fade.
4. Sonic time-stretch on whole incoming song for the duration of the mix, then rate ramp-back; Sonic is a low-complexity WSOLA-style stretcher: adequate ±4 %, smeared transients beyond ~10 %. We cap at ±4 %, so most real pairs (e.g. 100 vs 124 BPM) never beat-match and fall to a plain 3-10 s crossfade.
5. Fade placed at "content end": no phrase alignment (an overlap that starts on a bar line but not on a phrase boundary: bars 1..4 may cut a vocal line mid-phrase).
6. Constant-tempo grid at 23 ms resolution; no downbeat model: wrong downbeat (beat 3 on beat 1) not detectable.
7. Loudness balancing is attenuation-only; no true-peak limiter on the sum: headroom trim only, so two loud masters can still clip at > 0 dBFS (1.19 peak bound is for ≤ 1.0 inputs with no EQ boost).

**BitChord (reference only; GPL-3 / AGPL, do not copy code)**
- Sources: [BITCHORD-DIFF-2026-11.md §1.1](/d:/Projects/music_streaming_app/docs/BITCHORD-DIFF-2026-11.md), `BitChord-main/shared/src/commonMain/.../playback/smart/{TransitionPolicy,TransitionPlanner,LoopMix}.kt`, `jvmSharedMain/.../{BeatTracker,TrackFeatures,VocalTracker}.kt`, `app/.../playback/{CrossfadeController,TransitionFilterProcessor}.kt`, `app/.../playback/smart/{TrackAnalyzer,AutomixModels}.kt`, `native/loopmix/loop_mix_renderer.h`, `web/docs/automix.md`.
- Tiers (TransitionPolicy.kt): beat-match needs grid conf ≥ 0.55 (:48), DJ-assisted blend ≥ 0.2 (:54), BPM 40-220 (:57-58), incoming rate window **0.90 - 1.25** (asymmetric: slowing smears) (:60-70), vocal mask threshold 0.25 (:87), max discarded music 12 s.
- Styles (TransitionPlanner.kt:134-146): `EQUAL_POWER`, `GAPLESS` (same album), `DJ_BLEND` (beat-aligned + bass swap), `DJ_FILTER` (tempo-far: complementary LPF/HPF). Gestures for DJ_FILTER: SWEEP (12 beats), BASS_HANDOFF (8), ECHO_RIDE (8, never chosen). Chosen deterministically per pair (no random).
- Overlap: 8 beats default, 16 beats if tempo off > 7 % or key distance > 4 (Camelot) and no vocal conflict; clamp 4-12 s (calm material 16 s); min 6 s when ≥ 140 BPM (:1280-1340). Phrase mode: 8 or 16 bars fixed (`phraseBarPlan`, :519-), both edges on outgoing downbeat grid, ≤ 64 s. Mix window: last 30 s of outgoing / first 30 s of incoming. Min song 45 s. Spoken/live titles refused (regex).
- Mix-out candidates (analysis): `energy_cliff`/`interior_mix_out` 0.95, `outro_start` 0.9, `content_end` 0.75. Mix-in candidates: `main_drop` 0.5, `intro_drop` 0.4, `pickup` 0.15, `phrase` 0.1.
- Bass swap at fraction 0.7 of overlap by default, max 0.85, hold ≤ 6 s absolute; EQ constants (CrossfadeController.kt:4082-4371): filter entry 7 kHz, floor 300 Hz, `BASS_SWAP_HZ = 200`, swap width 0.10; blend entry HPF 520 Hz, exit LPF 2.2 kHz, clash variants 950 Hz / 1.1 kHz; vocal-separation HPF 700 Hz, floor 1.6 kHz. Web: bass swap over one bar at midpoint, -12 dB (long) / -6 dB (short), high-shelf cross over whole blend, rate glide back over 24 s.
- Filter = 24 dB/oct Butterworth SVF as Media3 `BaseAudioProcessor` per player. Known pitfall they found: output buffer ahead of the speaker is ~**4 s on a float route**, so a filter cutoff set "now" is heard seconds later while `setVolume` is heard at once; they aim the filter at where the audio will be *played* (`leadUs`). Any DSP we add per player has the same lag.
- Control loop is also timer-driven in Kotlin: `FADE_STEP_MS = 30`, `ARM_STEP_MS = 40`, `ARM_LEAD_MS = 4000`, lock deadband 8 ms, lock start 300 ms, max nudge 1500 ms (CrossfadeController.kt:4152-4412). So BitChord's *crossfade* has the same 30 ms-tick class of weakness; their sample-exact path is only the loop mix.
- Loop mix (Automix "DJ" gesture): C++ renderer **inside the outgoing player's audio sink**, two decks of decoded float PCM, Signalsmith Stretch, loops 4/2/1 bars, enter 4 bars, exit 2, settle 2, tempo ramp ≤ 2.5 BPM/bar over 2-24 bars, bass cut -18 dB, HPF 20 -> 1500 Hz, 25 ms handovers, 0.4 s pre-roll, RBJ biquads, per-beat "knots" (time, track position) so tempo changes land on the beat, loops sample-exact. Needs instrumental 4-bar loops (≤ 3 % sung, no sung run > 0.2 s, loop loudness ≥ 0.6x surroundings), searched in last 60 s / first 45 s. Web measured: handover within 5-8 ms of beat; Beat This! decks locked within 5 ms, loop seams within 2 ms.
- Beat model: Beat This! (MIT, final0) ONNX, **only MatMuls int8** (fully int8 "finds no beats"): 23 MB; vocal model open-unmix; 31 MB total downloaded on first use from a GitHub release, size + SHA-256 verified (AutomixModels.kt:22-81); custom ORT AAR with required ops only (~25 MB smaller per ABI). Analyzer returns beats, downbeats, bpm, confidence, key (Camelot), energy curve, low-band energy curve, vocal mask, mix-out/in candidates.
- BitChord's own admission (web doc): grid confidence 0.0-0.07 on rubato/tempo-change songs -> fallback 12 s equal-power; confidence 0.25-0.75 on mainstream pop. So even with a model, ~half of a pop library is not beat-matchable at ≥ 0.55; the fallback quality matters as much as the DJ mode.

## §1 Today vs BitChord vs Apple

Apple publishes no numbers. "n/d" = not documented; I do not guess Apple internals. Apple sources: [Apple newsroom 2025-06](https://www.apple.com/newsroom/2025/06/apple-services-deliver-powerful-features-and-intelligent-updates-to-users-this-fall/) (via [9to5Mac](https://9to5mac.com/2025/06/16/automix-apple-music-ios-26/) and [MacRumors](https://www.macrumors.com/2025/06/12/ios-26-automix-apple-music/): audio analysis, time stretching, beat matching, "like a DJ"); press summary of silence trimming and crossfade fallback: [peepstune](https://www.peepstune.com/what-is-apple-music-automix-in-ios-26-and-how-does-it-work/); catalogue-only and no hi-res lossless: [Apple Support 105067](https://support.apple.com/nl-nl/105067), as cited in [PLAN-transitions-automix.md](/d:/Projects/music_streaming_app/docs/PLAN-transitions-automix.md) §1.

| # | Dimension | Today (Mine Music) | BitChord 2026-11 (reference) | Apple Music iOS 26 | v2 target |
|---|---|---|---|---|---|
| 1 | Who renders the overlap | Dart timer 30 ms -> 2x `setVolume` channel calls (transition_engine.dart:315, audio_service.dart:987-1013) | Crossfade: Kotlin timer 30 ms (`CrossfadeController.kt:4405`). Loop mix only: C++ renderer inside outgoing sink (`loop_mix_renderer.h`) | n/d | Native renderer in the ExoPlayer audio sink, sample clock, no ticks |
| 2 | Start / phase error | Start jitter tens of ms; PhaseLock fixes by speed trim ±3 %, 8 ms deadband (phase_lock.dart:58-61) | Crossfade: 8 ms deadband, lock after 300 ms. Loop mix: handover "aligned" <= 1.5 ms (`LoopMixSession.kt` ALIGNED_SECONDS); web measured 5-8 ms from beat | n/d | <= 2 ms renderer error by construction (offline-tested); real error = grid error |
| 3 | Beat/downbeat tracker | Dart spectral flux, 23.2 ms frames, constant tempo, +-12 ms grid best case, confidence = agreement x contrast | Beat This! ONNX (MIT), MatMul-int8, 23 MB, 50 fps logits; conf 0.25-0.75 on pop, 0.00-0.07 on rubato/tempo change | n/d | Beat This! on-device (P2); keep Dart tracker as fallback |
| 4 | Beat-match gate | conf >= 0.55 both, tempo +-4 % after octave fold (transition_planner.dart:119-120) | conf >= 0.55; DJ-assisted >= 0.2; incoming rate 0.90-1.25 (`TransitionPolicy.kt:48-70`) | "beat matching" (n/d) | conf >= 0.55; rate 0.92-1.12 (P1), tempo ramp for larger gaps (P3) |
| 5 | Time-stretch | ExoPlayer Sonic (`setSpeed`) on the whole incoming song, then timer rate walk-back | Signalsmith Stretch in loop mix; Media3 Sonic in crossfade path | "time stretching" (n/d) | Signalsmith Stretch (MIT) in the renderer, per-block rate automation |
| 6 | Phrase alignment | None: start = content end - fade, snapped to a bar | 8 or 16 bars (`phraseBarPlan`), mix-out candidates `energy_cliff` 0.95 / `outro_start` 0.9 / `content_end` 0.75 | n/d | Start on outgoing 8/4-bar phrase boundary, incoming enters on its downbeat (P2) |
| 7 | Bass management | None | Bass swap at 0.7 of overlap (max 0.85), 200 Hz, width 0.10; -12/-6 dB (web) | n/d | Low shelf swap on a bar line, 1 beat wide (P1) |
| 8 | Filters / FX | None | LPF/HPF sweeps (24 dB/oct SVF), echo (never chosen) | n/d | Filter sweep (P3), echo-out (P3, optional) |
| 9 | Key awareness | None | Camelot key; overlap 16 beats if key distance > 4 | n/d | Camelot distance picks overlap length and style (P2) |
| 10 | Fallback | Equal-power 3-10 s | Equal-power 12 s | Falls back to crossfade (press) | Equal-power 3-10 s **plus** bass shelf, limiter, sample-exact gains |
| 11 | Silence / tails | RMS content end, first audible <= 8 s | <= 12 s discarded | Shortens silence (press) | Keep |
| 12 | Loudness | Per-pair BS.1770, attenuation only, release 8 s (level_plan.dart); no limiter | `loudnessGainMb` from YouTube metadata; `inLevel` on incoming deck | n/d | Per-pair gain + true-peak limiter in renderer |
| 13 | Local / offline files | Yes | Yes | Catalogue only (Apple Support) | Yes |
| 14 | Offline audio tests | None | Web: headless Chromium click-track measurements (`automix.md`) | n/a | Synthetic click-track render tests in CI (§4) |
| 15 | Analysis cost | Pure Dart Isolate, 11 025 Hz, ~3 KB/row, 1000 rows | 12-18 s per track on web; 31 MB models downloaded | n/d (server-side catalogue) | Native + ORT; <= ~6 MB APK delta for Beat This! int8 (§3) |

## §2 Target experience per transition type

Choice order per pair (deterministic, no randomness, as BitChord): **G -> B -> F -> X**, E is a variant of X/F. Numbers marked (BC) are BitChord's measured or chosen constants, used as starting values; (DJ) are from DJ practice; all are tunables, to be re-fitted on a listening set. Never mix: song < 45 s, spoken/podcast, repeat-one, casting, user skip/seek (those use a 100 ms declick, not a transition).

DJ technique sources: transitions start and resolve on a phrase boundary of 8/16/32 beats ([EDM Ghost Production](https://edm-ghost-production.com/dj-knowledge-base/beginner-dj-transitions)); swap bass on the first beat of a new phrase, since two kicks plus two basslines sound muddy ([Bax Shop](https://www.bax-shop.co.uk/blog/dj-gear/the-5-dj-transitions-every-beginner-should-know/)); start B on the phrase with its bass reduced ([edjing](https://edjing.com/guides/dj-mixing-basics)); fade/cut/bass swap first, then filter fade, echo out, loop ([Digital DJ Pool](https://digitaldjpool.com/blog/dj-transitions-for-beginners/)); filters: LPF closes the top, HPF eats the low end ([EDM Ghost Production](https://edm-ghost-production.com/dj-knowledge-base/using-filters-when-mixing)); compatible keys on the Camelot wheel = same code, +-1 number, or same number other letter ([DJ.Studio](https://dj.studio/blog/camelot-wheel), [Digital DJ Pool](https://digitaldjpool.com/blog/harmonic-mixing-camelot-wheel/)).

| Type | Chosen when | Placement and length | Gains / EQ | Tempo | Listener hears |
|---|---|---|---|---|---|
| **G Gapless** | Same album, next track number; or "continuous" pair: outgoing last 250 ms RMS >= -24 dBFS (no tail) and incoming first 250 ms RMS >= -24 dBFS | Overlap 0. Seam = 0 samples gap, 0 samples overlap | None. No level change (album gain) | none | The record plays on. No gap, no click |
| **B Beat-matched blend** | Both grid confidence >= 0.55 (0.45 after Beat This!, to be measured), octave-folded tempo ratio r in **0.92-1.12** (P1; today 0.96-1.04), vocals not clashing (P3) | Start = latest outgoing **8-bar** phrase boundary <= `contentEnd - overlap`; else 4-bar, else bar line. Incoming enters on its first downbeat (P2: on its `main_drop`/phrase start). Overlap **16 beats** default (7.7 s @124, 9.6 s @100, 5.3 s @180); 8 beats if key distance >= 4 or abs(r-1) > 7 % (BC: it uses 16 there; ours shortens, [unmeasured]); 32 beats only if both outro/intro are instrumental and key distance <= 1. Clamp 4-16 s (BC 4-12 s, 16 calm; >= 6 s at >= 140 BPM) | Equal-power sin/cos over the overlap. **Bass swap** at the bar line nearest 0.65 of the overlap (BC 0.7, max 0.85), 1 beat wide: incoming low shelf (<= 200 Hz) -18 dB -> 0, outgoing 0 -> -18 dB (BC loop mix -18 dB, web -12/-6 dB). Incoming enters with the same -18 dB shelf. Limiter -1 dBTP | Incoming stretched by r from sample 0 (Signalsmith), then glides to 1.0 at **<= 0.75 %/beat** (BC `TEMPO_STEP_PER_BEAT`) after the outgoing is below -10 dB. Glide may run past the outgoing's end (renderer extra frames, <= 8 s, §3) | Two songs locked on the kick, one bassline at a time, new song takes the groove on a bar line. Beat error <= 5 ms (test) |
| **F Filter blend** | Not B-eligible: tempo gap > 12 %, or grid conf < 0.55 but outgoing has a usable end | 12 beats if outgoing grid conf >= 0.2 (BC DJ-assisted gate) else 8 s. Clamp 6-12 s | Outgoing LPF sweeps 7 kHz -> 300 Hz (24 dB/oct, exponential, slow start, BC `FILTER_ENTRY_HZ`/`FLOOR_HZ`). Incoming HPF 1.2 kHz -> off over the first 60 % (BC `ENTRY_HIGH_PASS_HZ`). Bass swap at 0.5 (BC `FILTER_BASS_SWAP_AT`). Vocal clash (P3): incoming HPF 700 Hz until outgoing vocal ends (BC 700 Hz / 1.6 kHz) | none | Outgoing gets darker while the new song opens up; rhythms never fight because only one has bass and highs at a time |
| **X Smart crossfade** (fallback, expected for a large share of a pop library: BC measured grid conf 0.00-0.07 on rubato/tempo-change songs) | Anything else, or analysis not ready in time | Length = clamp(outro decay length, 3, 10 s); user slider 1-12 s; <= 1/3 of the shorter song. Start snapped to the outgoing bar line if conf >= 0.3 (no stretch), else `contentEnd - fade`. Incoming enters at first audible frame (<= 8 s skipped) or its first downbeat if conf >= 0.3 | Equal-power. Bass swap at 0.6 of the fade, width = 1 beat if tempo known else 500 ms, -12 dB shelf at 200 Hz. Limiter -1 dBTP. Loudness trim: per-pair gain so both sit within 1 LU at the midpoint | none | A clean, level fade with no low-end bloom |
| **E Echo-out** (variant, P3, optional) | Outgoing ends in a hard stop (RMS drops > 20 dB in 100 ms at content end, no fade) | Echo tail <= 4 beats (BC `ECHO_KILL_BEATS`); incoming enters on its downbeat right after the last outgoing beat | Delay 1 beat (500 ms if unknown), feedback 0.4, wet 0.5 (BC `ECHO_DECAY`/`ECHO_LEVEL`), wet HPF 300 Hz (low end in feedback muds the mix, [Prosonic](https://www.prosonic-studios.com/songcraft/articles/depth-and-space-troubleshooting-reverb-delay-pre-delay-and-early-reflections)) | none | The last note rings out into the next song's first hit. BC never selects its own ECHO_RIDE; ship only if it wins a listening test |

**Cross-type guarantees (all pass in offline tests, §4):**
- Peak of the mix <= -1.0 dBTP; no sample step > 0.3 FS between adjacent samples that the inputs do not already contain.
- Momentary loudness (400 ms) over the mix within +-1.5 LU of the mean of the two songs' own loudness (inputs normalised to -14 LUFS in tests).
- Gain and EQ changes ramp >= 5 ms; takeover and handoff splices crossfade 5-25 ms (BC uses 25 ms handovers).
- Pause, seek-abort and skip behave inherently: the renderer runs inside the sink pull path, so a pause freezes the mix at the exact sample, and an abort ramps the renderer out over 120 ms.
- Start-of-next-song latency: none added in G; in B/F/X the incoming is already audible when the outgoing ends.

## §3 Architecture for Flutter/Android (one recommendation)

### 3.1 Options considered

| Option | Verdict |
|---|---|
| A. Keep two players; move gain/EQ into a per-player Media3 processor (BitChord crossfade path) | Rejected. Start of the second player still jitters; a filter set "now" is heard ~4 s later because the AudioTrack buffer is ahead (BitChord measured ~4 s on float routes, `CrossfadeController.kt` `leadUs`) |
| B. Two players, each with a sink hook; align the incoming by measuring both sink clocks and shifting frames (BitChord loop mix: `LoopMixPort.kt`, `LoopMixSession.kt`, aligned <= 1.5 ms) | Works but needs clock measurement, a start-silent-then-shift protocol and two hooked sinks. BitChord needs 216 KB of `CrossfadeController.kt` around it |
| C. **One ExoPlayer; a native renderer inside its audio sink replaces the outgoing song's tail with the mix; the next playlist item continues gaplessly at the exact splice** | **Chosen.** No second player in the overlap, so no start jitter, no phase lock, no clock measurement |
| D. Own Oboe/AAudio mixer stream, ExoPlayers muted ([AAudio](https://developer.android.com/ndk/guides/audio/aaudio/aaudio), [latency guide](https://source.android.com/docs/core/audio/latency/design)) | Rejected. ExoPlayer's position is a smoothed estimate (tens of ms), so the splice from ExoPlayer's output to the Oboe stream is not sample-exact; two streams also mean two output latencies on Bluetooth |
| E. Pre-render the mix to a WAV and play it as a playlist item between A and B | Rejected. A sample-rate change between items re-creates the AudioTrack (`DefaultAudioSink.configure` "configures (or reconfigures) the sink", [docs](https://developer.android.com/reference/kotlin/androidx/media3/exoplayer/audio/DefaultAudioSink)); clip edges land on codec frames (~20-23 ms); a clipped item start is not seamless by default (below) |
| F. Replace just_audio with a custom native engine | Out of scope: re-does caching, windowing, retry, media session |

### 3.2 Data flow

```
Dart (UI isolate)                                   Android (Kotlin/Java + C++)
 TransitionPlanner --MixPlan (<= 4 KB, once)--> NativeMixer -- MethodChannel mine_music/mixer -->
 (pure, tested)                                   MixChannel.arm(plan)  [worker thread]
                                                    RegionDecoder: MediaExtractor+MediaCodec -> float32 @ device rate
                                                    native resolves resumeMs (integral of the rate envelope)
 <-- ready{resumeMs, mixMs, handoffMs} ----------   returns in <= 1.5 s (budget)
 AudioService: replace next item with
   ClippingAudioSource(B, start: resumeMs)       ExoPlayer (ONE player): A ... | B(clipped) ...
 <-- events: started / handoff / done / aborted --  MixAudioSink (ForwardingAudioSink) around DefaultAudioSink
 UI handoff (MediaItem swap) on `handoff`            PASS -> ARMED -> RENDER -> RESUME -> PASS
 No Dart timers, no setVolume calls in a mix        libminemix.so: resampler, Signalsmith Stretch, RBJ biquads, delay, limiter
```

- **Hook point.** Media3 **1.4.1** (`just_audio-0.10.5/android/build.gradle:51`). `DefaultRenderersFactory.buildAudioSink(Context, boolean, boolean)` is overridable (checked in the 1.4.1 classes). `AudioPlayer.java:780` builds `new DefaultRenderersFactory(context)` with no extension point. Vendor just_audio to `packages/just_audio/` (MIT) and set `dependency_overrides: just_audio: {path: packages/just_audio}` (pubspec.yaml:54). Patch <= 40 lines, listed in `packages/just_audio/PATCHES.md`: (1) :780 use a `MixRenderersFactory` whose `buildAudioSink` returns `MixAudioSink(super.buildAudioSink(...))`; (2) :670 use the 6-arg `ClippingMediaSource(child, start, end, enableInitialDiscontinuity=false, false, false)`. Reason for (2): with the default 3-arg constructor the start of a clipped item is reported as a discontinuity, and Media3 documents that "the playback transition into the clip may not be seamless" unless the start is a key frame ([MediaItem.ClippingConfiguration](https://developer.android.com/reference/androidx/media3/common/MediaItem.ClippingConfiguration.Builder), `setStartsAtKeyFrame`). Every audio frame is a key frame, so `false` is safe for audio. **[assume]: spike S2 proves the A -> B(clipped) boundary is seamless.**
- **Dart handle.** The sink registers by audio session id (`AudioSink.setAudioSessionId`); Dart reads `AudioPlayer.androidAudioSessionId` (just_audio.dart:633).
- **Fixed output format.** In AutoMix mode `MixAudioSink` presents one format to `DefaultAudioSink`: stereo, device output rate (`AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE`, usually 48 000), Float32 when `enableFloatOutput` is true, else PCM16 with TPDF dither. It converts and resamples the decoder's PCM itself (polyphase Kaiser sinc, ~100 dB), so the AudioTrack is never re-created between songs of different rates. The wrapper also answers `getFormatOffloadSupport` with "unsupported" and ignores `setOffloadMode`, so offload cannot engage. Mono, >2 channels, passthrough: the wrapper stays in PASS and AutoMix falls back (§3.6).
- **Offload costs battery.** Today offload is on (audio_service.dart:296-298); offloaded audio is compressed and never reaches a PCM sink. PCM decode on the CPU costs power during screen-off playback. **Unmeasured**; S3 measures it. Mitigation: offload is dropped only while AutoMix is enabled; AutoMix off keeps today's path byte for byte.

### 3.3 The sink state machine and sample accuracy

- **PASS**: forward buffers (convert only). Cost target <= 0.2 ms per buffer.
- **ARMED**: plan is ready; B's float region is in memory (<= ~11 MB: 28 s x 48 kHz x 2 ch x 4 B); renderer pre-rolled (Signalsmith `inputLatency()`/`outputLatency()` compensated, 0.4 s pre-roll like BitChord). Waits for the first A frame at or after `takeoverUs` (frame-counted from the buffer PTS: sample-exact in the stream's own clock).
- **RENDER**: output frame n = f(A live frame n, B region at the plan's rate integral). A is never decoded for the mix (only for calibration), so there is no second copy of A to be misaligned against. Gains, shelves, filters and limiter run per sample from piecewise-linear envelopes in mix time. Pause freezes the mix at the exact sample (the sink is pulled by the player).
- **RESUME**: once the rate is 1.0 and the outgoing is silent, the sink holds ExoPlayer's first B buffer (backpressure: `handleBuffer` returns false) while the renderer plays out extra frames (<= 8 s) so a tempo glide can finish after A ends. When B's first buffer arrives, the sink cross-correlates the renderer's last 4096 frames against B's first 4096 (+-960 lags, as BitChord's `spliceLag`), shifts to the best lag, crossfades 10 ms, and returns to PASS. This makes the splice independent of codec priming, `edts`/LAME delay trimming and clip granularity.
- **ABORT** (flush from skip/seek/stop, decode failure, underrun): drop to PASS; if audio is still flowing, ramp the renderer out over 120 ms.
- **Timeline calibration.** Analysis beats are in the analysis decoder's timeline; A plays in ExoPlayer's trimmed timeline. Before takeover, `MixChannel` decodes 1.5 s of A and cross-correlates it with the live A frames (8192 frames, +-960 lags). The best lag is added to A's beat grid. |lag| > 960 or correlation < 0.9: downgrade B to X (no beat alignment). Today's engine has the same offset and never measured it; S4 measures it.
- **Why sample-exact**: the renderer lives in the same frame-counted pipe as the song it replaces. Start of the mix, gain, filter and splice are sample indices, not wall-clock events.

### 3.4 What Dart sends (`MixPlan`, once, ~2-4 KB)

`{id, type: G|B|F|X|E, outId, inId, inFile, takeoverMs (A position), outEndMs (A clip end or null), cueMs (B position at mix t=0), levelDb, limiterCeilingDb: -1.0, handoffMs, env: {outGain, inGain, outLowDb, inLowDb, outLpHz, outHpHz, inHpHz, inRate}, echo?}`. Every envelope is <= 64 points `[tMs, value, curve]` in mix time (curve: linear | exp). Dart computes it from the planner; native returns `resumeMs = cueMs + integral(inRate)` and Dart builds `ClippingAudioSource(B, start: resumeMs)`. Because the window uses `useLazyPreparation: true` (audio_service.dart:303), B is not yet prepared when the item is replaced at T-30 s. `MixPlan` is pure data: the planner is unit-testable and the same plan feeds the offline renderer (§4).

### 3.5 Where the existing code goes

| Today | Native mode (Android, AutoMix on, renderer available) | Fallback |
|---|---|---|
| `TransitionEngine` 30 ms ticks, `_applyGains`, `PhaseLock`, `_easeRateBack` | Not used. Engine arms, aborts, listens for events | Unchanged, runs on iOS/desktop/web and when native refuses |
| Standby deck | Idle | Used by the legacy path |
| `TransitionPlanner` tiers none/crossfade/smart/beatmatched | Extended to emit `MixPlan` types G/B/F/X/E; `level_plan.dart` BS.1770 gain becomes `levelDb` | Same pure functions feed the legacy `Plan` |
| Analysis service (Isolate + temp PCM + SQLite `track_analysis_v1.db`) | Same. Runs off the UI thread; ThermalService gate, Wi-Fi gate, 10 s delay, 10-min cooldown stay | - |
| `AudioDecoder.java` (11 025 Hz stereo box filter) | Analysis keeps it. New `RegionDecoder` decodes <= 30 s regions at device rate for the renderer (not the box filter) | - |

### 3.6 Fallbacks, guarantees, budgets

| Condition | Result |
|---|---|
| `libminemix.so` missing or fails to load; not Android; AutoMix off | Legacy two-deck engine (today's behaviour) |
| Sink not PCM stereo, or offload/passthrough forced | PASS; legacy engine |
| B not fully cached (streaming-only) or no analysis at T-30 s | Legacy engine (it handles streamed standby) or plain gapless |
| Region decode > 2 s or fails; calibration lag > 20 ms | G (gapless) or X without beat alignment |
| Render underrun (block time > 80 % of its duration, 3 times) | Flip to PASS with 25 ms ramp; never silence |
| Thermal >= moderate (ThermalService) or battery saver | Do not arm; gapless |
| User skip/seek during the mix | ABORT; incoming ramps in over 120 ms if it was audible |

- **Gapless guarantee.** No plan, or any failure -> ExoPlayer's own gapless boundary, as now. A mix never adds a gap: the sink only substitutes frames, and RESUME is a splice, not a restart.
- **Start-latency guarantee.** Tap-to-sound path is unchanged: the sink is PASS, arming starts >= 15 s into a song and <= 35 s before the boundary, never while the current song is still buffering. Gate: `tool/perf` start time unchanged (+-20 ms); product claim is sub-500 ms start (product rules).
- **CPU.** Budget: renderer <= 25 % of one core on a mid-range big core in the worst block (stretch + 2 shelves + limiter); decode/arm runs at `THREAD_PRIORITY_BACKGROUND`; no allocation in the render path.
- **Memory.** <= 11 MB peak per mix (float32 B region), freed at PASS.
- **APK.** P1 adds C++ for the renderer: [assume] 0.3-0.6 MB per ABI stripped (Signalsmith Stretch is header-only, MIT, [GitHub](https://github.com/Signalsmith-Audio/signalsmith-stretch)). Release already ships an arm64 APK (about a third of the ~100 MB universal one, `release.yml:125-138`). P2 adds ONNX Runtime: the Maven Central AAR is **59.3 MB for four ABIs** ([onnxruntime-android 1.32.0](https://repo1.maven.org/maven2/com/microsoft/onnxruntime/onnxruntime-android/1.32.0/)); that is roughly 15 MB per ABI [derived, unmeasured]; BitChord cuts ~25 MB per ABI with a custom operator-reduced AAR (`app/build.gradle.kts:436-442`, uncompressed). Models, from [the official model card](https://huggingface.co/nilsbc/beat-this-onnx/blob/main/README.md): final0 83.2 MB, small0 10.6 MB (float); `logmel.onnx` 4.5 MB (22 050 Hz mono in, 128 mel at 50 fps out); BitChord's final0 with int8 MatMul = 23 MB. **Budget: P2 <= +20 MB on the arm64 APK; model downloaded on first use with size + SHA-256 check (BitChord pattern), never bundled.** (The old plan's "4.3 MB int8" figure does not match any of these and is dropped.)
- **Analysis off the UI thread.** Unchanged: native decode thread -> temp PCM file -> `Isolate.run`. P2 adds ORT inference on a native worker (2 threads, background priority), never during a render, ThermalService gate, one song at a time.
- **Cache.** `track_analysis_v2`: beats/downbeats as Int16 millisecond deltas (~1 KB per 4 min), key, bpm, confidence, section energy; <= 8 KB per row, 1000 rows <= 8 MB; version bump re-queues old rows lazily (current `TrackAnalysis.currentVersion = 2`).

## §4 Phased plan

Rules for every phase: one implementer (fresh subagent, brief self-contained), then one reviewer. Gates from the workflow: `flutter analyze --no-pub` <= current count (CI budget 190, ci.yml), `flutter test` green, `flutter build apk --debug --no-pub` builds, new behaviour has a test that failed before. Each phase ships alone and leaves AutoMix working if the next never lands. Spike gate S1-S4 runs first inside P1 (days, not a phase); if S2 fails, switch to option B of §3.1 and re-estimate before building anything else.

### Spikes (inside P1, before any feature code)

| ID | Question | Pass condition | If it fails |
|---|---|---|---|
| S1 | Does a PASS-mode `MixAudioSink` (vendored just_audio) change playback? | On 3 devices (Pixel, Samsung, a low-end 2-3 GB device): gapless album unchanged, start latency within +-20 ms, no extra underruns in 1 h | Stay on the legacy engine; re-plan |
| S2 | Is A -> `ClippingAudioSource(B, start != 0)` with `enableInitialDiscontinuity=false` seamless, across AAC->AAC, AAC->Opus (44.1->48 kHz), MP3->AAC, FLAC->AAC, with up to 8 s of extra sink frames at the boundary? | Dumped PCM equals reference concatenation within 1 LSB after the splice; no `onPositionDiscontinuity` glitch; ExoPlayer position/index events sane | Option B (two players with sink alignment) |
| S3 | Battery cost of offload off | 30 min screen-off, same track list, offload on vs off: report mAh and % per hour | Offer "Battery saver: crossfade only on charger/screen on" or keep offload and accept legacy engine |
| S4 | Offset between analysis timeline and playback timeline per codec | Cross-correlation over 20 files: report ms per codec (AAC, MP3, Opus, FLAC) | None: calibration (§3.3) absorbs it; the number tells how large the legacy error is today |

### P1. Native mixer core (biggest audible change): sample-exact start, bass swap, no zipper, wider stretch

Result: every smart/beat-matched transition is rendered on the sample clock, bass-managed, limited at -1 dBTP; beat-match window widens from +-4 % to 0.92-1.12 on better stretch. Still uses the current analysis, so beat error is bounded by today's grid (+-12 ms best case).

- Files (new): `packages/just_audio/` (vendored + `PATCHES.md`), `.../just_audio/mix/{MixAudioSink,MixChannel,RegionDecoder,MixNative}.java`, `.../android/src/main/cpp/{CMakeLists.txt,mix_renderer.cpp,resampler.cpp,jni.cpp}` + `third_party/signalsmith-stretch/`, `lib/services/transition/{mix_plan.dart,native_mixer.dart}`, `tool/mix_render/` (host CMake CLI: plan JSON + two WAVs in, WAV out), `test/transition/mix_plan_test.dart`.
- Files (edit): `pubspec.yaml:54` (override), `android/app/build.gradle.kts` (pin `ndkVersion`, `abiFilters` follow Flutter), `lib/services/audio_service.dart` (arm/replace next item with `ClippingAudioSource`, `androidAudioSessionId`, native-mode flag), `lib/services/transition/transition_engine.dart` (native branch: arm, abort, events; legacy branch untouched), `transition_planner.dart` (emit `MixPlan` for G/B/X), `level_plan.dart` (`levelDb`), `.github/workflows/ci.yml` (host render-test job).
- Does not touch: UI files (global_music_overlay.dart, player_dock.dart, mini_player.dart, now_playing_screen.dart). The engine keeps its progress/handoff stream so `MixProgressBuilder` consumers see no change.
- **Offline render tests** (host build of the same C++; synthetic signals; run in CI on every push; each test fails on the current code because no host renderer exists, and each is a regression guard afterwards):

| # | Signal | Assertion |
|---|---|---|
| T1 beat alignment | A: click track 120 BPM (50 ms decaying 60 Hz kick + 1 ms click), B: 126 BPM (r = 0.952); type B, 16 beats | Detect clicks by matched filter; in the overlap every A/B click pair within **3 ms** (max), **1.5 ms** (median); after the glide B is on its own grid within 1 ms of its source (rate 1.0 reached) |
| T2 bass | A: 55 Hz sine + clicks, B: 62 Hz sine + clicks | 40-120 Hz RMS in any 100 ms window <= max(A, B alone) + 2 dB; low band never carries both at once except inside the 1-beat swap |
| T3 clipping | A, B: pink noise + sines at -0.1 dBFS peak, all types | 4x-oversampled true peak <= -1.0 dBTP; zero samples at or above 0 dBFS |
| T4 no clicks | A: 440 Hz sine, B: 660 Hz sine, type X; also G | Max \|x[n] - 2x[n-1] + x[n-2]\| <= 1.2 x the same statistic of the inputs; no 10-20 kHz burst > -70 dBFS in any 5 ms hop |
| T5 loudness | A pink noise -14 LUFS, B -20 LUFS, plan `levelDb` from `level_plan` | BS.1770-4 momentary (400 ms, gated) over the mix within **+-1.5 LU** of the louder song's own level |
| T6 splice | G: continuous sine across A -> B; RESUME with B delayed/advanced by +-12 ms (codec lag simulation) | G output equals concatenation (max diff <= 1e-6); RESUME correlation recovers the lag to 1 sample; T4 statistic holds at the splice |
| T7 envelope | Plan with 64-point envelopes, exp and linear curves | Gain/shelf/filter values at 5 checkpoints within 0.1 dB / 2 % |
| T8 speed | 30 s mix, host release build | >= 20x real time (CPU proxy); no allocation in render loop (counted by a test allocator hook) |
| T9 plan | 20 fixture pairs (pure Dart) | Planner output golden (type, start, overlap, envelopes); G chosen for album pairs; never B when conf < 0.55 |

- **On-device checks:** (1) debug `dumpPcm` (post-render, pre-delegate) of 20 real pairs, run T1-T4 scripts on the dumps; (2) listening set of 20 pairs on 3 devices + Bluetooth earbuds: no flam in the first 2 s (today's `PhaseLock` symptom), no zipper under UI jank, bass swap audible and clean; (3) start latency and album gapless with AutoMix off/on; (4) skip/seek/pause/resume during a mix, 50 trials, no hang or artefact; (5) CPU: worst-block time < 25 % of block duration on the low-end device; (6) S3 power numbers recorded in the doc.
- Not in P1: new analysis, phrases, key, filters, echo.

### P2. Analysis v2: beats you can trust, phrases, key

Result: more pairs reach B (today's tracker is one constant tempo, +-12 ms grid, no meter); mixes start on phrases; key picks overlap length.

- Decision gate first (1-2 days): run Beat This! final0-int8 (23 MB), small0-int8 (est. ~3 MB, unmeasured) and the current Dart tracker on 50 dev-library songs. Pick by (a) share with confidence >= 0.55 (target +20 points), (b) beat error vs the PyTorch reference (>= 99 % of beats within 20 ms, as BitChord measured for its int8), (c) on-device time (<= 20 s per 4-min track on mid-range, 2 threads, background priority), (d) APK delta (<= +20 MB arm64).
- Files (new): `android/.../analysis/BeatThisAnalyzer.kt` (ORT Java API `ai.onnxruntime`; 22 050 Hz mono -> log-mel 128 bands at 50 fps -> logits -> peak pick + parabolic refinement; clean-room from the MIT model card and paper, not from BitChord's `BeatTracker.kt` which is AGPL-derived), `.../analysis/KeyChroma.kt` (chroma + Krumhansl profiles -> Camelot), `lib/services/transition/track_analysis.dart` (v3: beats/downbeats Int16 ms deltas, key, sections), model downloader with size + SHA-256 (BitChord pattern, `AutomixModels.kt:22-81`).
- Files (edit): `AudioDecoder.java` (second profile: 22 050 Hz; same ~44 KB/s as today's 11 025 Hz stereo if mono), `analysis_service.dart` (native path, Dart tracker as fallback), `transition_planner.dart` (phrase-aligned start, overlap by key distance, B gate 0.55 -> measured value), `android/app/build.gradle.kts` (ORT dependency; arm64 reduced build if budget requires).
- Tests: (host/JVM) synthetic 128 BPM 4/4 click track with accent on beat 1 at 3 offsets: beats within **10 ms**, downbeat phase exact; tempo-change track 120 -> 128 at bar 9: beats within 20 ms after the change; swing 62 %: beats on the model's grid, confidence reported; key: synthetic A-minor chord loop -> 8A (as BitChord's `__automixSelfTest`); planner goldens (phrase start on 8-bar boundary; 8-beat overlap when key distance >= 4); regression: v2 cache rows still read.
- On-device: golden beats JSON of 30 dev songs from the PyTorch reference; on-device >= 99 % within 20 ms; analysis never overlaps a render; thermal and battery logged for 20 consecutive analyses; model download resumes and verifies hash.

### P3. DJ styles: filter blend, echo-out, tempo glide for larger gaps, vocal clash

Result: pairs that cannot be beat-matched get a deliberate transition instead of a plain fade.

- Files (edit): `mix_renderer.cpp` (24 dB/oct HPF/LPF, delay line with HPF in the feedback), `mix_plan.dart` (types F/E, envelope builders), `transition_planner.dart` (F when tempo gap > 12 % or conf < 0.55 with a usable outgoing end; E on hard stop; vocal-clash rule), `audio_analyzer.dart` or native (cheap vocal presence heuristic: 300-3400 Hz energy and its modulation; no neural vocal model, see §5).
- Tests: LPF/HPF sweep magnitude at 3 checkpoints within +-1 dB of design; echo decay: feedback 0.4 -> each repeat -8 dB (+-1 dB), tail dead after 4 beats; F output: only one song has energy < 300 Hz at any 100 ms window after the swap; T3/T4/T5 repeated for F/E; fixture goldens for style choice.
- On-device: blind A/B listening on 20 mismatched pairs, F vs X: F preferred or equal in >= 70 % by two listeners, else keep X as default and ship F behind a setting. E ships only if it wins its own listening test (BitChord never selects its echo).

### P4 (optional). Steady-state loudness and retire the legacy engine on Android

- Per-song gain from BS.1770 (already in analysis) applied in the sink at all times, limiter on; removes the volume jump between songs outside transitions. Remove the Android two-deck path after two releases with no `native_fallback` events above 2 %. Files: `audio_service.dart`, `transition_engine.dart` cleanup, tests deleted or ported. Do this only if P1-P3 telemetry (local counters: fallback reason, underruns, abort rate) is clean.

## §5 Risks, licences, unknowns

### Licences (our project is **GPL-3.0**: [LICENSE](/d:/Projects/music_streaming_app/LICENSE), README.md:218-228)

| Component | Licence | Use | Verdict |
|---|---|---|---|
| Signalsmith Stretch | MIT ([repo](https://github.com/Signalsmith-Audio/signalsmith-stretch)) | Time-stretch in renderer (P1) | Use. Depends on Signalsmith Linear (FFT); the Signalsmith org describes its libraries as MIT; confirm the `LICENSE` file when vendoring [assume] |
| Rubber Band | GPL v2+ or commercial ([Breakfast Quay](https://breakfastquay.com/rubberband/license.html)) | Alternative stretcher | Legally combinable with GPL-3, but ties us to GPL-only forever and adds weight. Not chosen: Signalsmith (MIT) is enough at <= +-12 % |
| SoundTouch | LGPL-2.1 | Alternative stretcher | Not chosen (lower quality than both; ExoPlayer already has Sonic, Apache-2.0) |
| Beat This! (code and weights) | MIT ([CPJKU/beat_this](https://github.com/CPJKU/beat_this), [model card](https://huggingface.co/nilsbc/beat-this-onnx/blob/main/README.md)) | Beats/downbeats (P2) | Use. Caveat from the model card: some training data is copyrighted or limited-CC and the weights are distributed as research artifacts. Low-moderate legal risk; BitChord ships it. Needs a human decision before the first release that includes it |
| ONNX Runtime | MIT | Run Beat This! | Use |
| aubio | GPL ([aubio.org](https://aubio.org/)) | Beat tracking alternative | Combinable with GPL-3 (version of GPL unverified); weaker tracker. Not chosen |
| Essentia | AGPL-3 ([paper](https://www.justinsalamon.com/uploads/4/3/9/4/4394963/bogdanov_essentia_ismir13.pdf)); BitChord notes most MIR weights incl. Essentia's are CC BY-NC-SA | Analysis alternative | Not chosen: AGPL network clause, non-commercial weights |
| Open-Unmix vocal weights | Mixed reports: umxhq weights MIT per a derived model card, umxl non-commercial, training data MUSDB18 is research-oriented ([card](https://huggingface.co/teamup-tech/Open-Unmix-weights)) | Vocal mask (BitChord uses it) | Not used. Unresolved; P3 uses a heuristic |
| BitChord | GPL-3.0 (`BitChord-main/LICENSE`); `BeatTracker.kt` is AGPL-derived (Orchard); web engine AGPL (AutoMix) | Reference | Behaviour and numbers only, no code, per the brief. GPL-3 to GPL-3 would be legal for the non-AGPL files; that is a separate decision for the owner |
| just_audio (vendored) | MIT | Hook patch | Keep upstream LICENSE and a `PATCHES.md` |
| Media3 | Apache-2.0 | Sink wrapper | Use. `ForwardingAudioSink` and `buildAudioSink` are `@UnstableApi`: pinned at 1.4.1 by the vendored just_audio, upgrades are manual |

### Risks

| # | Risk | Likelihood / impact | Mitigation |
|---|---|---|---|
| R1 | Sink hook regresses normal playback (start latency, gapless, BT) | Medium / High | PASS mode is a forwarder; S1 on 3 devices; kill switch (setting off = stock path); legacy engine remains |
| R2 | Offload off costs battery on screen-off playback | High / Medium | S3 measurement; offload only dropped while AutoMix is on; report number to the owner before P1 ships |
| R3 | A -> clipped B is not seamless in ExoPlayer, or extra frames upset the position clock | Medium / High | S2 gate; the sink resync does not rely on clip accuracy; fall back to option B |
| R4 | Analysis-vs-playback timeline offset (codec delay trimming) | High / Medium | Correlation calibration at arm time (§3.3), downgrade to X when it fails; S4 measures it |
| R5 | Only about half of a pop library reaches B (BitChord: conf 0.25-0.75 on mainstream pop, 0.00-0.07 on rubato/tempo-change songs) | High / Medium | X must be excellent (bass swap, limiter, bar-snapped start); P2 raises the share; measure the share before and after |
| R6 | Time-stretch artefacts at 8-12 % on percussive or solo-vocal material | Medium / Medium | Window 0.92-1.12 only; glide <= 0.75 %/beat; listening test; widen only if it passes |
| R7 | CPU/thermal during a mix (decode + stretch + inference) | Medium / Medium | ThermalService gate, background priorities, inference never during a render, block-time guard with PASS flip |
| R8 | NDK/CMake in a Java-only module: CI image, build time, 16 KB page alignment on Android 16 devices (targetSdk 36) | Medium / Medium | Pin `ndkVersion`; use a current NDK for 16 KB alignment; check the chosen ORT version ships 16 KB-aligned libs ([onnxruntime#26228](https://github.com/microsoft/onnxruntime/issues/26228) reported the problem; fixed version unverified) |
| R9 | APK growth: arm64 APK is about a third of ~100 MB; ORT is ~15 MB per ABI [derived] | High / Low-Medium | P2 only; reduced-ops build if over +20 MB; model downloaded, not bundled |
| R10 | Concurrent UI work around the mix visuals | Medium / Low | Engine keeps its public progress/handoff stream; no UI file in P1-P3 |
| R11 | Streaming-only (uncached) next song cannot be rendered natively | High / Low | Legacy engine handles it; same prerequisite as analysis today (complete file) |
| R12 | Plan sent once cannot react to a late change (user reorders queue 10 s before the mix) | Medium / Low | Queue change before takeover = abort and re-arm (<= 1.5 s budget), else gapless |

### Unknowns, and who settles them

| # | Unknown | Settled by |
|---|---|---|
| U1 | PASS-mode overhead and regressions | S1 |
| U2 | Seamless clipped boundary, extra-frame tolerance | S2 |
| U3 | Offload-off battery delta | S3 |
| U4 | Analysis/playback timeline offset per codec | S4 |
| U5 | Beat This! time per 4-min track on a mid-range phone; int8 small0 vs final0 accuracy | P2 decision gate |
| U6 | Share of the real library reaching B before/after P2 | P2 decision gate |
| U7 | Signalsmith CPU at 48 kHz stereo on a low-end core (Cortex-A55) | P1 on-device check 5 |
| U8 | What Apple actually does beyond the announcement (no published curves, lengths, or limits) | Cannot be settled. Claims of "Apple level" mean the same feature class (analysis, beat match, time stretch, silence trim, crossfade fallback), not matching internals |
| U9 | Is sample-exact worth it audibly versus today's +-12 ms grid? The renderer removes start jitter and flam; the grid error remains until P2 | P1 listening set vs P2 listening set |

### Decisions needed from the owner before P1

1. Accept vendoring just_audio 0.10.5 under `packages/` (MIT, <= 40-line patch) and a native module in the build (NDK in CI).
2. Accept "AutoMix on = offload off" (S3 number first).
3. Beat This! legal comfort (training-data caveat) and model delivery by download, before P2.
4. Whether GPL-3 BitChord files may be reused as code; this plan assumes no.
