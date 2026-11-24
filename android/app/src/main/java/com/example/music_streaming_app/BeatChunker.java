package com.example.music_streaming_app;

import java.util.Arrays;

/**
 * Runs the Beat This! network over a piece longer than it can take at once, and puts the answers
 * back together.
 *
 * <p>A port of the chunking in CPJKU/beat_this, beat_this/inference.py (MIT, Copyright (c) 2024
 * Institute of Computational Perception, JKU Linz, Austria; the notice is in THIRD_PARTY/NOTICE):
 * {@code split_piece}, {@code aggregate_prediction} and {@code split_predict_aggregate}, with the
 * values {@code Spect2Frames} uses: chunks of 1500 frames, a border of 6, overlap mode
 * "keep_first".
 *
 * <ul>
 *   <li>The network was not trained on the edge frames of an excerpt, so every chunk is cut with
 *       {@link #BORDER} frames of context on either side and those frames' answers are thrown
 *       away. Chunks therefore start {@code CHUNK - 2 * BORDER} frames apart.
 *   <li>The first chunk starts at -6 (zero padding in front), the last is moved left so that it
 *       ends exactly at the end of the piece (it overlaps the one before it by more than the
 *       border), and where two chunks overlap the EARLIER one wins.
 * </ul>
 *
 * <p>Pure Java and no ONNX: the network is a {@link Model}, so the JVM tests check the geometry
 * with a stand-in whose answer is the frame number, and compare the chunk starts with what the
 * reference gives (tool/beat_this/gen_fixtures.py).
 */
final class BeatChunker {
    static final int CHUNK = 1500;
    static final int BORDER = 6;
    /** Mel bands per frame. */
    static final int BANDS = 128;
    /** The value of a frame no chunk covers (never seen by a valid piece). */
    static final float UNSET = -1000f;

    private BeatChunker() {}

    /** Beat and downbeat logits of one chunk, one value per frame of the chunk. */
    static final class Logits {
        final float[] beat;
        final float[] downbeat;

        Logits(float[] beat, float[] downbeat) {
            this.beat = beat;
            this.downbeat = downbeat;
        }
    }

    /** The network: [frames] x {@link #BANDS} log-mel values (row major) in, a logit per frame out. */
    interface Model {
        Logits run(float[] mel, int frames) throws Exception;
    }

    /** Called before each chunk; throwing stops the run. */
    interface Progress {
        void beforeChunk(int index, int count) throws Exception;
    }

    /** {@code split_piece}'s chunk start frames for a piece of [frames] frames. */
    static int[] starts(int frames) {
        if (frames <= 0) return new int[0];
        final int stride = CHUNK - 2 * BORDER;
        // np.arange(-border, frames - border, stride)
        final int count = (frames + stride - 1) / stride;
        final int[] s = new int[count];
        for (int k = 0; k < count; k++) s[k] = -BORDER + k * stride;
        if (frames > stride) s[count - 1] = frames - (CHUNK - BORDER);
        return s;
    }

    /** The mel rows [start, start + CHUNK) of the piece, clipped to it and zero padded as the reference does. */
    static float[] cut(float[] mel, int frames, int start) {
        final int from = Math.max(start, 0);
        final int to = Math.min(start + CHUNK, frames);
        final int left = Math.max(0, -start);
        final int right = Math.max(0, Math.min(BORDER, start + CHUNK - frames));
        final int rows = left + (to - from) + right;
        final float[] c = new float[rows * BANDS];
        System.arraycopy(mel, from * BANDS, c, left * BANDS, (to - from) * BANDS);
        return c;
    }

    /**
     * Beat and downbeat logits for the whole piece: [mel] is [frames] x 128, row major. Returns
     * {beat, downbeat}, each [frames] long.
     */
    static Logits run(float[] mel, int frames, Model model, Progress progress) throws Exception {
        final int[] starts = starts(frames);
        final Logits[] preds = new Logits[starts.length];
        for (int i = 0; i < starts.length; i++) {
            if (progress != null) progress.beforeChunk(i, starts.length);
            final float[] chunk = cut(mel, frames, starts[i]);
            preds[i] = model.run(chunk, chunk.length / BANDS);
        }
        return aggregate(preds, starts, frames);
    }

    /** {@code aggregate_prediction} with overlap mode "keep_first". */
    static Logits aggregate(Logits[] preds, int[] starts, int frames) {
        final float[] beat = new float[frames];
        final float[] down = new float[frames];
        Arrays.fill(beat, UNSET);
        Arrays.fill(down, UNSET);
        // Reverse order, so what an earlier chunk says overwrites what a later one did.
        for (int i = preds.length - 1; i >= 0; i--) {
            final int len = preds[i].beat.length;
            // Drop the border on both sides of the chunk's answer.
            final int inner = len - 2 * BORDER;
            final int at = starts[i] + BORDER;
            for (int k = 0; k < inner; k++) {
                final int dst = at + k;
                if (dst < 0 || dst >= frames) continue;
                beat[dst] = preds[i].beat[BORDER + k];
                down[dst] = preds[i].downbeat[BORDER + k];
            }
        }
        return new Logits(beat, down);
    }
}
