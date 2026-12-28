# AutoMix v3 plan: from beat-aligned overlap to musical mixing

Status: plan only, nothing implemented. Branch `perf/motion-120fps`. Inputs: the user's device logs,
Gemini's review of three clips (ours, Apple Music on the same pair, an 8-bar DJ reference), the Apple
reference clip notes (docs/AUTOMIX-APPLE-REFERENCE.md), and BitChord's numbers (no code reuse, GPL).

## 1. Where we are (code facts)

| Area | Today | File |
|---|---|---|
| Overlap length | Whole bars: Quick 4, Balanced 8, Long 16, rails 6-10 / 12-24 / 20-40 s; a key clash or two vocals step down one | transition_settings.dart, transition_planner.dart `placeMix` |
| Overlap position | Ends on the bar line at/before A's last audible ms (contentEnd); starts at an 8/4/1-bar boundary that many bars earlier | `placeMix` |
| B's entry (cue) | B's first audible bar line, but never more than 8 s in (`maxSkippedLeadInMs = 8000`) | transition_planner.dart:129, :197 |
| Gains | Equal power, bent `u - sin(2πu)/2π`: A 0.89 at 40 %, meet at 0.5 | `MixPlanner` |
| EQ | One low shelf at 200 Hz per deck (bass swap at 0.55, one beat wide); F adds LPF on A and HPF on B | mix_renderer.cpp `LowShelf` (kShelfHz 200) |
| Tempo | Only B is stretched (±8 %), then glides to 1.0 after the overlap; A plays 1:1 (the renderer has no stretcher and no look-ahead on A) | AM4-B report |
| Loudness | Per-pair integrated-loudness match (attenuation only) + true-peak limiter −1 dBTP | level_plan.dart, mix_renderer.cpp |
| Exit | A's gain reaches 0 at the overlap end, then the sink splices to B | mix_renderer.cpp, MixAudioSink |
| UI | Title switches at 0.5; "Mixing" ends at the plan's end; art/colour dissolve over min(4 s, half the overlap) after the handoff, time-based | mix_overlays.dart, native_handoff.dart |

## 2. Your question: "analysis skips first, then AutoMix starts on a part that is already silent"

What happens, in order: the song is analysed 10 s in; the next song's head is fetched; the mix is
armed ~30 s before it starts (the `AUTOMIX arm` line); the `AUTOMIX pair` line is written when the mix
starts. So log lines arriving before and at the transition are expected.

What is wrong is WHERE the mix sits. It ends at A's last audible millisecond. For a song that fades
out or thins out (outro pad, sax tail, a one-instrument ending), the last 8 bars before that point are
already quiet. B then enters under near-silence: it sounds like A has already ended and B starts in an
empty room, which is exactly Gemini's "dead zone". Trailing silence itself is correctly skipped.

The right behaviour (P3 below): place the mix by musical landmarks, not by A's end.
- A leaves where its energy starts to fall or at a phrase end (not inside a solo or vocal line), and
  the mix is over by the time A is about −30 dB, not at its last audible sample.
- B enters early enough that its first vocal or drop lands just as A leaves.

## 3. Gemini's points, checked against the code

| # | Gemini says | True for our code? | Plan |
|---|---|---|---|
| 1 | A cuts out like a switch mid-sax note | Plausible, unverified: A's bent curve falls steeply in the last quarter, and the splice is at the overlap end. Which build made the 47 s clip is unknown (it may predate AM5-B's 16 s mixes). | P0 measures it, P1 fixes it |
| 2 | Only a volume crossfade, no 3-band EQ | Partly: we have a bass swap (low shelf) and F's LPF/HPF; no high or mid bands | P2 |
| 3 | Cue picked near B's start (0:04); Apple cued deeper (0:12) | True: B's cue is capped at 8 s and follows B's first audible bar, not its vocal or drop | P3 |
| 4 | B was sped up +7.5 % and pulled out of its groove | True by design: only B is stretched, up to ±8 % | P4 |
| 5 | A's loud chorus is 3-4 dB over B's quiet intro | True: level match uses whole-song loudness, not the two windows | P5 |
| 6 | "Mixing" ends on the cut; lyric line snaps | True: label and dissolve are plan- and time-based | P6 |

## 4. The "extended vocal overlay" (A's vocals riding over B's chorus)

Facts: this is a DJ mashup, made with a separated vocal stem (acapella). Apple's AutoMix does not do
it; the clip's audio was dubbed (see the reference doc). Doing it needs on-device source separation.
- Models with permissive code: Spleeter (Deezer, 2-stem vocals/accompaniment, MIT) and Demucs
  (MIT code). Weight licences and on-device speed must be checked before any choice; Spleeter's paper
  notes it needs buffering, so it is an offline pass, not real time.
  ([Spleeter](https://github.com/deezer/spleeter), [Demucs](https://github.com/adefossez/demucs))
- Musically it only works when the pair is beat-locked (type B), keys within 1 Camelot step, and B's
  section under it has no lead vocal. Otherwise two voices clash, which is worse than no ride.
- Plan: P7, last, opt-in ("Vocal ride", experimental), offline separation of A's last ~30 s before the
  mix, ride at most 8 bars after A's music has gone, A's vocal HPF 150 Hz and ducked −6 dB under B's
  vocal. Ships only if it wins a blind listening test against P1-P6. Model downloaded, never bundled.

## 5. Phases

Rules for every phase: behind `AUTOMIX_NATIVE`; Crossfade style, gapless (G) and the legacy engine
keep today's behaviour; each change has a test that fails before it; existing goldens change only
with a written reason; renderer gates stay hard (loudness ±1 LU through the overlap, true peak
≤ −1 dBTP, beat error ≤ 5 ms, no click); one constant reverts each gesture.

### P0. Measure first (no sound change)
- On-device dump (`--dart-define=AUTOMIX_DUMP=true`) of two pairs, including In Your Eyes → I Feel It
  Coming; the same pair rendered on the PC by `tool/mix_render` from the cached files (pulled by adb).
- A "mix lab" output per render: WAV plus a PNG of the curves (A/B gain, low/mid/high per deck, tempo),
  like the 4-curve reference video, and numbers: A's gain at the splice, short-term loudness over the
  overlap, low-band overlap, where B's vocal starts.
- Log fields: `exitDb` (A's level at the splice), `anchorB`, `cueB`, `exitReason`.
- Done when the cliff's cause is known from data (curve shape, early splice, or the song itself).

### P1. Exit and gain curves (largest audible win)
- A never spliced until its gain is ≤ −60 dB (0.001); assert it in the renderer.
- Gains: B rises steadily from bar 1; A holds near 0 dB to ~0.6, then an S-curve to −60 dB over the
  last ~40 % (Gemini's asymmetric shape). Loudness held by the ±1 LU gate (P5 trims what remains).
- Exit gesture when A is mid-phrase at the exit (energy or vocal still high in A's last 2 bars):
  A LPF 20 kHz → 700 Hz over those 2 bars, and a tempo-synced 1/4-note echo tail of 2-4 beats
  (feedback 0.35, wet 25 %, wet HPF 600 Hz). The echo-out of plan v2 row E, now targeted.
- "Mixing" stays until A plus its tail is under −55 dB (the sink reports it).

### P2. Three-band EQ per deck
- Per deck: low shelf 200 Hz (exists), broad mid peak ~1 kHz (covers 250 Hz-3.5 kHz), high shelf
  3.5 kHz. Biquads, coefficients re-derived every 16 frames as the low shelf already is; cost measured
  on the phone (P0 tool) before default-on.
- Curves for B type (8 bars):
  - B highs in by bar 2-4, so the new groove is heard early;
  - A upper-mids dip −4 to −6 dB over bars 2-7;
  - bass swap at bar 5's downbeat over 2 beats (today 0.55, 1 beat);
  - B lows at −18 dB until then.
  F keeps its sweeps; X gets the bass swap and the mid dip only.
- Test: the summed low band never holds two full-level kicks (low-band energy ≤ +1 dB over the
  louder song, any 1-beat window).

### P3. Landmark cue planner (fixes the dead zone and the shallow cue)
- B's anchor: the first vocal onset or energy step-up (drop) in B's first 60 s (the head fetch is
  65 s). Uses the vocal curve (exists, heuristic) and per-second loudness. Anchor confidence is
  logged; low confidence keeps today's cue.
- B's cue = max(B's first audible ms, anchor − overlap), snapped to a 4-bar downbeat; the 8 s cap
  becomes min(25 % of B, 30 s) for AutoMix only (BitChord uses 25 %). The handoff stays at 0.5; B's
  vocal lands at the overlap's end, as A leaves (Apple's pair: title at B 0:12, vocal 0:19-20).
- A's exit: score bar-aligned candidates in A's last 60 s:
  - prefer a phrase end (8-bar boundary) where energy is already falling;
  - prefer the start of a fade-out, so the mix covers the fade (§2);
  - penalise an exit inside a vocal line or a loud solo.
  The mix must end before A drops under −30 dB; it no longer ends at A's last audible ms.
- Tension and release: when choosing among candidates, prefer B windows whose energy rises across
  the overlap under an A window whose energy falls.
- Never skip more than min(35 %, 45 s) of A (unchanged); never start A's exit before 30 % of A.

### P4. Tempo: protect B's groove
- Spike first (host renderer test + JVM sink test). The A path gets the same Signalsmith stretcher B
  has, and the sink reads A's input at a different rate from its output (it already back-pressures
  ExoPlayer). The player's position is mapped through the rate integral, so the scrubber and the
  handoff stay exact.
- Then: A glides toward B's tempo over the 4 bars before and into the overlap; B plays at 1.0 from
  its first sample. For gaps over ±4 %, split the difference (A carries most of it, B at most
  ±3.5 %), and B is at 1.0 by the handoff.
- If the spike fails (position drift, underrun), keep B-only stretch but cap it at ±4 %; pairs
  further apart get F. Until P4 ships, today's ±8 % stays (no regression in B count).

### P5. Windowed loudness
- Short-term loudness of A's exit window and B's entry window (per-second LUFS exists), makeup trim
  of up to ±3 dB on B during the mix, relaxed to 0 dB over 4 bars after it. The −1 dBTP limiter
  stays on the summed output.

### P6. UI follows the audio
- "Mixing" bound to the sink's events: on at the takeover, off when A is under −55 dB (P1).
- Art and colour dissolve driven by the mix's progress (cubic ease), starting at the handoff and done
  when A leaves, instead of a fixed 4 s.
- Lyrics: A's current line stays until A's vocal has faded (vocal curve), then B's lyrics take over.
  The lyric engine itself is not changed; only which song's lyrics are shown during the mix.

### P7. Vocal ride (experimental, opt-in) - see §4.

## 6. Verification
- P0 mix lab on 20 real pairs from the phone cache, before and after each phase: curves, numbers,
  WAVs. You listen to old vs new for each phase; a phase becomes the default only if it wins.
- Phone run after P1-P3: 10 transitions without seeking, 10 with seeks; log pull.
- Gates every phase: analyzer ≤ 173, full Dart suite, JVM tests, host renderer tests, debug and
  profile builds.

## 7. Unknown or unverified
- Which build produced the 47 s clip, and its real curves (P0 answers it).
- The vocal-onset heuristic's accuracy on real songs (it cannot tell a voice from another mid-band
  instrument).
- CPU and heat of 3-band EQ on both decks plus two stretchers on a phone.
- Whether the sink can run A at a different rate without position drift (P4 spike).
- Separation model licence, size and phone speed (P7).
- Apple publishes no internals; "Apple level" is judged by ear on the same pairs.
