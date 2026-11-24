#!/usr/bin/env python3
"""Writes the reference fixtures for the Beat This! ports (Dart postprocess, Java chunking).

NOT a build step and NOT a dependency of the app: run it by hand when the ports change
(`python tool/beat_this/gen_fixtures.py`), commit what it writes. Needs only numpy.

It re-implements, line for line, two pieces of CPJKU/beat_this (MIT, Copyright (c) 2024
Institute of Computational Perception, JKU Linz, Austria; see THIRD_PARTY/NOTICE):

  * beat_this/model/postprocessor.py  Postprocessor.postp_minimal (+ deduplicate_peaks)
  * beat_this/inference.py            split_piece (chunk starts) and aggregate_prediction

torch's max_pool1d(x, 7, 1, 3) pads with -inf, which is `np.pad(..., -inf)` + a sliding max here.

Writes
  test/fixtures/beat_this_postprocess.json   logits in, beats/downbeats (seconds) out
  android/app/src/test/resources/beat_this_chunks.txt   chunk starts per piece length
"""
import json
import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
FPS = 50


def max_pool_7(x):
    p = np.pad(x, 3, constant_values=-np.inf)
    return np.max(np.stack([p[i : i + len(x)] for i in range(7)]), axis=0)


def deduplicate_peaks(peaks, width=1):
    result = []
    peaks = map(int, peaks)
    try:
        p = next(peaks)
    except StopIteration:
        return np.array(result)
    c = 1
    for p2 in peaks:
        if p2 - p <= width:
            c += 1
            p += (p2 - p) / c
        else:
            result.append(p)
            p = p2
            c = 1
    result.append(p)
    return np.array(result)


def postp_minimal(beat, downbeat):
    """The reference "minimal" postprocessor for one unpadded piece (float32 logits)."""
    out = []
    for logits in (beat, downbeat):
        l = np.asarray(logits, dtype=np.float32)
        peaks = np.where(l != max_pool_7(l), np.float32(-1000), l)
        frames = np.nonzero(peaks > 0)[0]
        out.append(deduplicate_peaks(frames, width=1))
    beat_frame, downbeat_frame = out
    beat_time = beat_frame / FPS
    downbeat_time = downbeat_frame / FPS
    if len(beat_time) > 0:
        for i, d_time in enumerate(downbeat_time):
            downbeat_time[i] = beat_time[np.argmin(np.abs(beat_time - d_time))]
    downbeat_time = np.unique(downbeat_time)
    return beat_time, downbeat_time


def q(x):
    """Quantise to 1/16 so every logit is exact in float32 AND float64 (Dart reads doubles)."""
    return np.round(np.asarray(x, dtype=np.float64) * 16) / 16


def steady(frames, beat_every, bar_beats, first=10):
    """A clean logit track: +6 at each beat frame (with soft shoulders), -6 elsewhere."""
    beat = np.full(frames, -6.0)
    down = np.full(frames, -6.0)
    for k, f in enumerate(range(first, frames - 3, beat_every)):
        beat[f] = 6.0
        beat[f - 1] = max(beat[f - 1], -1.0)
        beat[f + 1] = max(beat[f + 1], -2.0)
        if k % bar_beats == 0:
            down[f] = 5.0
            down[f + 1] = max(down[f + 1], -1.5)
    return beat, down


def cases():
    out = []

    b, d = steady(600, 25, 4)
    out.append(("steady_120bpm_4_4", b, d))

    # Two equal adjacent frames (a plateau) -> one peak at the half frame.
    b, d = steady(300, 25, 4)
    b[60] = b[61] = 4.0
    d[60] = d[61] = 3.0
    out.append(("plateau_merges_to_half_frame", b, d))

    # Two maxima 2 frames apart: only the higher survives the +-3 frame max pool.
    # 4 and 7 apart are outside the window, so both of those pairs survive.
    b = np.full(200, -6.0)
    b[50], b[52] = 5.0, 3.0
    b[80], b[84] = 5.0, 3.0
    b[120], b[127] = 2.0, 4.0
    d = np.full(200, -6.0)
    out.append(("max_pool_suppresses_close_peaks", b, d))

    # Logit exactly 0 is not a beat (strictly > 0); a downbeat between beats snaps to the nearest.
    b = np.full(260, -6.0)
    for f in (20, 45, 70, 95, 120, 145):
        b[f] = 5.0
    b[170] = 0.0
    d = np.full(260, -6.0)
    d[22], d[48], d[147] = 4.0, 3.0, 4.0
    out.append(("zero_logit_and_downbeat_snap", b, d))

    # Two downbeats that land on the same beat collapse to one.
    b = np.full(160, -6.0)
    for f in (30, 60, 90):
        b[f] = 5.0
    d = np.full(160, -6.0)
    d[28], d[33] = 4.0, 3.5  # both nearest to beat 30 -- 5 apart, so both are maxima (> 3)
    d[88] = 4.0
    out.append(("duplicate_downbeats_collapse", b, d))

    # Peaks on the first and last frame (pool padding is -inf, not zero).
    b = np.full(50, -6.0)
    b[0], b[49] = 3.0, 2.0
    d = np.full(50, -6.0)
    d[0] = 1.0
    out.append(("edge_frames", b, d))

    # Nothing above zero: no beats, no downbeats, no crash.
    out.append(("silence", np.full(120, -8.0), np.full(120, -8.0)))

    # A downbeat with no beats at all stays out (no beat to snap to; downbeat time is kept).
    b = np.full(100, -6.0)
    d = np.full(100, -6.0)
    d[40] = 3.0
    out.append(("downbeat_without_beats", b, d))

    # Seeded noise around a steady pulse.
    rng = np.random.default_rng(1234)
    b, d = steady(1500, 24, 4)
    b = b + rng.normal(0, 1.5, len(b))
    d = d + rng.normal(0, 1.5, len(d))
    out.append(("noisy_pulse_1500_frames", b, d))
    return out


def split_piece_starts(n, chunk_size=1500, border_size=6, avoid_short_end=True):
    starts = np.arange(-border_size, n - border_size, chunk_size - 2 * border_size)
    if avoid_short_end and n > chunk_size - 2 * border_size:
        starts[-1] = n - (chunk_size - border_size)
    return [int(s) for s in starts]


def main():
    fixtures = []
    for name, b, d in cases():
        b, d = q(b), q(d)
        beats, downbeats = postp_minimal(b.astype(np.float32), d.astype(np.float32))
        fixtures.append(
            {
                "name": name,
                "beat": b.tolist(),
                "downbeat": d.tolist(),
                "beats": [float(x) for x in beats],
                "downbeats": [float(x) for x in downbeats],
            }
        )
    path = os.path.join(ROOT, "test", "fixtures", "beat_this_postprocess.json")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump({"fps": FPS, "cases": fixtures}, f)
    print("wrote", path, len(fixtures), "cases")

    lines = []
    for n in (1, 7, 100, 1487, 1488, 1489, 1500, 1501, 2134, 2976, 2977, 5000, 12000):
        starts = split_piece_starts(n)
        lines.append(f"{n} " + " ".join(str(s) for s in starts))
    path = os.path.join(ROOT, "android", "app", "src", "test", "resources", "beat_this_chunks.txt")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", newline="\n") as f:
        f.write("# piece_frames chunk_starts... (CPJKU split_piece, chunk 1500, border 6, avoid_short_end)\n")
        f.write("\n".join(lines) + "\n")
    print("wrote", path)


if __name__ == "__main__":
    main()
