# Principles

Status: DRAFT, mined from decisions already made in this repo (CONTEXT.md
invariants, the motion ledger, what the owner asked for). Awaiting the owner's
sign-off. Order is priority: when two conflict, the higher one wins.

## P1 — The song never stops for the screen

**Rule:** When a visual effect and uninterrupted playback conflict, playback wins.
**Because:** a skipped beat is noticed at once and a missing effect is not.
**Trades:** richness of the UI vs. work on the platform/UI thread, which the audio path shares.
**Example:** we would reject decoding a page's JSON on the UI isolate because it is "only 30 ms".

## P2 — A frame is spent only on what moves

**Rule:** When an effect costs GPU or UI-thread time on frames where nothing about it changes, we use the cheaper look.
**Because:** heat and jank come from the standing cost, not the peak.
**Trades:** real material (live blur) vs. a painted copy of it.
**Example:** we would reject a live glass lens inside a scrolling page (CONTEXT invariant 26).

## P3 — Nothing pops

**Rule:** When content arrives late, it eases into the place already kept for it; it never jumps, resizes the page under the finger, or changes colour in one frame.
**Because:** a jump is what reads as jank, even at full frame rate. We accept showing it a few frames later.
**Trades:** showing data the instant it lands vs. visual continuity.
**Example:** we would reject swapping skeleton rows for real ones in the middle of the page slide.

## P4 — One motion language

**Rule:** When a screen needs a movement, it uses a `Motion.*` token and transform or paint only; it settles without overshoot for a state change.
**Because:** the app should feel like one thing. We give up bespoke curves per screen.
**Trades:** a showpiece on one page vs. the app feeling like one thing.
**Example:** we would reject a bouncing sort animation on the album page only.

## P5 — The latest intent wins

**Rule:** When an answer arrives for something the listener has since left or changed, it is dropped.
**Because:** a wrong screen is worse than a slow one.
**Trades:** using every result we paid for vs. correctness under overlap.
**Example:** we would reject a page reading its album from a field on the provider that another page can overwrite.

## P6 — Measured, or not claimed

**Rule:** When we say something is faster, there is a before and an after from the same command on the same device.
**Because:** plausible optimisations have cost frames here before. We accept slower progress for it.
**Trades:** shipping a plausible optimisation vs. proving it.
**Example:** we would reject adding a RepaintBoundary "for performance" without a number.

## P7 — Fewer, clearer things

**Rule:** When a surface adds choices the owner did not ask for, we remove it.
**Because:** each one competes with the music.
**Trades:** feature count vs. focus.
**Example:** we would reject a browse/genre grid on the Search start page (removed 2026-12-30).

## Changelog

- 2026-12-30: first draft, from existing invariants and rulings.
