# AutoMix v4: musical mixing, without the 36 MB beat model

Supersedes docs/PLAN-automix-v3.md (its phases are folded in here; its facts were re-checked in code).

## What v3 got wrong
- "Loudness is matched on the whole song": false. `_levelDb` already compares the middle half of the
  two overlap windows. What is wrong is the +6 dB boost of a quiet intro that is then pulled back down
  while the song builds. Cap the boost at +3 dB.
- "Our gain curve cuts A like a switch": not at 16 s; the shaped curve is at -17 dB at 75 %. On a ~10 s
  mix that is 2.5 s from full to gone, which is the cliff. Fix: EQ makes the room, not the fader.
- P4 "glide A to B's tempo before the mix": unnecessary. One shared tempo curve, below.
- P7 needed a separation model. The centre channel plus the EQ gives most of it for free.

## Design
1. **One tempo curve.** Both songs follow T(t), which holds A's tempo for the first 20 % of the overlap,
   glides linearly to B's over the middle, and holds B's for the last 20 %. A runs at T/Ta (starts at
   1.0), B at T/Tb (ends at 1.0): each song is at its own speed while it is the one you hear, and at
   the crossing each carries half the gap. No glide after the mix. Accepted ratio 0.86-1.16.
2. **EQ, not faders.** A holds full level to the middle, B is at full level from just after it; bass,
   mids and highs change hands separately (bass on the middle bar line). The renderer holds the
   loudness of the sum from a spectral model.
3. **Musical landmarks.** B is cued so its first vocal or drop lands as A leaves; A leaves on a phrase
   end, scored on energy, vocals and how much of the song is skipped.
4. **Exit with a tail.** If A is still playing at its exit, its last beats go into a tempo-synced echo.
5. **Vocal ride.** A singing at the exit, B not yet, keys close: A loses its bass, top and stereo sides
   at the swap and its voice rides over B to the end of the phrase.
6. **Tempos that cannot lock (F).** A's kick leaves before B's arrives (high-pass wash + echo), so two
   unsynced drum kits are never heard together.
7. **TinyBeat replaces Beat This! + ONNX Runtime.** A small temporal convolution network (tens of KB of
   weights, pure Dart, every platform, no download) gives beat, downbeat and vocal activity.

## Sound (later pass; replaces the numbers above where they differ)
- **Confidence.** A grid under 0.30 on either side: a short X, nothing snapped, no echo. Under 0.55,
  F only with music measured on both sides. The ride needs both curves to cover its window. An unknown
  key: nothing above 16 s.
- **Entry.** No anchor and a first 2 s more than 15 LU under the song: enter at one of the next four
  bar lines (8 s at most) that is 6 LU stronger and within 10 LU of the song. Never past a voice.
- **Voices.** Exits are chosen on seconds of two voices, the middle 60 % double; at most 1 s of them
  comes first. Otherwise no ride, no echo, and the mids cross 0/-12 dB over 500 ms on the swap.
- **Length.** No outro and no intro 8 s, one of them 12 s at most, both up to 32 s; 8 s for a grid
  under 0.55 or a clash. Two bars (4 s or more) when nothing longer suits.
- **Bass.** The shelves cross on cos/sin over the 80 ms before the swap bar line.
- **Echo.** Only over a measured exit still playing, a trusted incoming tempo and no voice around the
  exit: send 0.18, feedback 0.28, four beats. F's high-pass ends at 1200 Hz.

## Rules
Behind AUTOMIX_NATIVE. Crossfade style, gapless and the legacy engine keep their behaviour. A plan that
uses none of the new fields renders bit-identically to before. Loudness +-1 LU over the overlap, true
peak <= -1 dBTP, beat error <= 5 ms on known grids, no clicks, no allocation on the audio thread.
