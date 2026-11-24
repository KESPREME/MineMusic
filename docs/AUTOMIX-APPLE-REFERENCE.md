# Apple Music AutoMix: what the reference clip shows

Source: user-supplied screen recording `VID_20261123_204019_629.mp4` (iOS 26 Apple Music, 42.7 s,
Spanish UI, watermark @RATEMYRAVE). Transition: Black Eyed Peas "Rock That Body" (A) -> Calvin Harris
"Outside (feat. Ellie Goulding)" (B). Frames at 1 fps in `D:\Projects\am_ref\f_NNN.png`
(f_001 = 0 s); audio analysed with `D:\Projects\am_ref\analyze.py`.

## Correction (2026-11-24): the audio is not AutoMix output

A second review (Gemini, multimodal) pointed out, and the frames confirm, that the soundtrack is a
dubbed DJ mashup ("Rock That Body x Outside"), not what the phone played:
- At 0:11 the scrubber shows A with -0:10 left, so A's audio must end by about 0:21. A's vocals are
  heard until about 0:33.
- From 0:22 to 0:34 the scrubber shows B at 0:14-0:26, which is B's quiet first verse; the
  soundtrack plays B's chorus and drop there.
- A's vocals sit over B's chorus with none of A's drums or synths, which needs stem separation.
  AutoMix mixes full stereo tracks.

So the audio measurements of the first version of this note (127.8 BPM lock, constant RMS, single
low end, highs dip at 18-21 s) describe a DJ's mashup. They remain good DJ practice and stay as our
own targets, but they are not evidence of what Apple does. The filter dip in particular has no Apple
evidence; it ships only if it wins a listening test.

## What the UI shows (reliable; checked on frames)

| Clip time | Scrubber | Label under scrubber | Artwork |
|---|---|---|---|
| 0:00 (f_001) | A 4:07, -0:21 | "Mezclando" (Mixing) already on | A |
| 0:11 | A 4:18, -0:10 | Mixing | A |
| 0:12 (f_013) | **B 0:04**, -3:42; title/artist switch in one step | Mixing | A, starts dissolving |
| 0:12-0:16 | B | Mixing | A -> B cross-dissolve (~4 s), background tint follows |
| 0:18 | B 0:10 | Mixing | B |
| 0:19 (f_020) | B 0:11 | back to "Lossless" | B |

What follows from it:
1. **The mix window is long and starts early.** "Mixing" is on at least 21 s before A's end (it is
   already on when the clip starts, so the true start is earlier or equal) and lasts at least 19 s
   in total (>= 12 s before the title switch, 7 s after). At 128 BPM that is >= 40 beats.
2. **The mix ends when A runs out.** At the switch A had about 9 s left; "Mixing" ends 7 s later,
   so A plays (under B) to about its end. Apple does not cut A short in this pair.
3. **The title switches inside the mix, not at its edges**, when B is at 0:04. Either B entered
   about 4 s before the switch or B's first 4 s were skipped; the UI can't tell which. B's audible
   overlap is therefore 7-11 s (15-24 beats), and the switch sits at 0.36-0.5 of it.
4. **"Mixing" replaces the audio-quality tag in place** (same slot, same style), so nothing shifts.
5. **Art and colour cross-dissolve over ~4 s right after the title switch.** Transport controls
   never move or flash.
6. Apple's support pages and public descriptions add: AutoMix uses beat matching and time
   stretching, decides per pair (beat-matched blend, trim silence, or a plain crossfade), is off for
   albums played in order, and can be toggled from the Up Next queue as well as Settings.

## Targets for Mine Music

1. **Place the mix early**: start at a mix-out cue (outro or fade start, phrase-snapped) and run to
   about the outgoing's last audible ms, so the incoming arrives well before the end (AM2).
2. **Phrase-length overlaps on one tempo** (16-32 beats), the stretch held for the whole overlap,
   glide back after the outgoing is inaudible (P1b has it; P2 grid quality sets how often).
3. **Constant loudness** (P1b T5 +-0.52 LU, hard gate) and **one low end at a time** (bass swap on a
   bar line). DJ practice, kept as our bar.
4. **Title switch inside the mix** (handoffAt 0.5 of the audible overlap), then a ~4 s art/colour
   dissolve; a "Mixing" label in the existing tag slot under the scrubber (AM2).
5. **AutoMix toggle in the queue** sheet, bound to the same setting (AM2).
6. Gapless for album-order playback (planner G already does this).
7. Apple publishes no numbers; these are readings of one transition, not Apple's rules.
