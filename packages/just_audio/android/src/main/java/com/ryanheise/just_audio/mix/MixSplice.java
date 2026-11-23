package com.ryanheise.just_audio.mix;

/**
 * The maths of the RESUME splice (docs/PLAN-automix-v2.md section 3.3): where ExoPlayer's incoming
 * song really lines up with what the renderer already played, and a short crossfade onto it. Pure
 * functions over interleaved stereo float arrays, so they run in a JVM test.
 *
 * <p>Why a search at all: the renderer decoded the incoming song with MediaCodec and the player
 * decodes it again with its own trimming (encoder delay, gapless info, clip granularity), so the
 * two copies of "the song at resumeMs" differ by a few to a few tens of ms. Cross-correlating the
 * renderer's frames after the mix against the player's first frames recovers that offset to one
 * sample, and the splice no longer depends on any of those details.
 */
final class MixSplice {
    private MixSplice() {}

    /** Result of {@link #findLag}. */
    static final class Lag {
        /** Positive: the player's copy is that many frames behind (it must be read ahead). */
        final int lag;
        /** Normalized correlation at {@link #lag}, -1..1. */
        final double correlation;

        Lag(int lag, double correlation) {
            this.lag = lag;
            this.correlation = correlation;
        }
    }

    /**
     * Finds the lag L in [-maxLag, maxLag] that maximizes the normalized correlation between
     * {@code r[rStart .. rStart+n)} (what the renderer played) and {@code e[eStart+L .. eStart+L+n)}
     * (what the player delivers): at the best L, {@code e[eStart+L+j]} is the same audio as
     * {@code r[rStart+j]}. Arrays are interleaved stereo; both channels count. Needs
     * {@code eStart - maxLag >= 0} and {@code eStart + n + maxLag <= e.length / 2}.
     */
    static Lag findLag(float[] r, int rStart, float[] e, int eStart, int n, int maxLag) {
        final double[] rm = new double[n];
        double er = 0;
        for (int j = 0; j < n; j++) {
            final int i = 2 * (rStart + j);
            rm[j] = r[i] + r[i + 1];
            er += rm[j] * rm[j];
        }
        final int span = n + 2 * maxLag;
        final double[] em = new double[span];
        for (int k = 0; k < span; k++) {
            final int i = 2 * (eStart - maxLag + k);
            em[k] = e[i] + e[i + 1];
        }
        // Energy of em[k .. k+n) by a sliding sum.
        double ee = 0;
        for (int j = 0; j < n; j++) ee += em[j] * em[j];

        int best = 0;
        double bestCorr = -2;
        for (int lag = -maxLag; lag <= maxLag; lag++) {
            final int base = lag + maxLag;
            if (lag > -maxLag) {
                final double out = em[base - 1];
                final double in = em[base + n - 1];
                ee += in * in - out * out;
            }
            double dot = 0;
            // Four accumulators: the JIT keeps them in registers and overlaps the multiplies.
            double d0 = 0, d1 = 0, d2 = 0, d3 = 0;
            int j = 0;
            for (; j + 3 < n; j += 4) {
                d0 += rm[j] * em[base + j];
                d1 += rm[j + 1] * em[base + j + 1];
                d2 += rm[j + 2] * em[base + j + 2];
                d3 += rm[j + 3] * em[base + j + 3];
            }
            for (; j < n; j++) d0 += rm[j] * em[base + j];
            dot = d0 + d1 + d2 + d3;
            final double denom = Math.sqrt(Math.max(er, 1e-30) * Math.max(ee, 1e-30));
            final double c = dot / denom;
            // Ties go to the lag nearest zero: the least change when nothing is certain.
            if (c > bestCorr + 1e-12 || (Math.abs(c - bestCorr) <= 1e-12 && Math.abs(lag) < Math.abs(best))) {
                bestCorr = c;
                best = lag;
            }
        }
        return new Lag(best, bestCorr);
    }

    /**
     * Crossfades {@code frames} frames from {@code a} (fading out) to {@code b} (fading in) into
     * {@code out}. {@code coherent} signals (the same audio, aligned) cross linearly, which keeps
     * their sum at unity; unrelated signals cross with equal-power gains.
     */
    static void crossfade(float[] a, int aFrame, float[] b, int bFrame, float[] out, int outFrame, int frames,
                          boolean coherent) {
        for (int k = 0; k < frames; k++) {
            final double u = (k + 0.5) / frames;
            final float gb;
            final float ga;
            if (coherent) {
                ga = (float) (1.0 - u);
                gb = (float) u;
            } else {
                ga = (float) Math.cos(u * Math.PI / 2);
                gb = (float) Math.sin(u * Math.PI / 2);
            }
            final int ia = 2 * (aFrame + k), ib = 2 * (bFrame + k), io = 2 * (outFrame + k);
            out[io] = a[ia] * ga + b[ib] * gb;
            out[io + 1] = a[ia + 1] * ga + b[ib + 1] * gb;
        }
    }
}
