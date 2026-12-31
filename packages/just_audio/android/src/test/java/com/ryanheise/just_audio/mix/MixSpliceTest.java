package com.ryanheise.just_audio.mix;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/** T6 at the unit level: the splice's lag search and crossfade (docs/PLAN-automix-v2.md section 4). */
public class MixSpliceTest {
    private static final int N = 4096;
    private static final int MAX_LAG = 1536;

    /** Music-like and aperiodic: a tone with noise on it, as a pure function of the frame index. */
    private static float song(long m) {
        long x = m * 0x9E3779B97F4A7C15L;
        x ^= x >>> 29;
        x *= 0xBF58476D1CE4E5B9L;
        x ^= x >>> 32;
        final double noise = ((x & 0xFFFFFF) / (double) 0x800000) - 1.0;
        return (float) (0.2 * Math.sin(2 * Math.PI * 523.0 * m / 48000.0) + 0.1 * noise);
    }

    private static float[] frames(long from, int n, float gain) {
        final float[] out = new float[2 * n];
        for (int i = 0; i < n; i++) {
            out[2 * i] = song(from + i) * gain;
            out[2 * i + 1] = song(from + i + 7) * gain; // the channels differ
        }
        return out;
    }

    @Test
    public void recoversEveryLagInRangeToOneSample() {
        final float[] r = frames(1000, MAX_LAG + N, 1f);
        for (int lag : new int[] {-1536, -960, -576, -480, -37, -1, 0, 1, 2, 37, 480, 576, 959, 960, 1536}) {
            // The player's copy: e[eStart + lag + j] is r[rStart + j].
            final float[] e = frames(1000 - lag, N + 2 * MAX_LAG, 0.9f);
            final MixSplice.Lag found = MixSplice.findLag(r, MAX_LAG, e, MAX_LAG, N, MAX_LAG);
            assertEquals("lag " + lag, lag, found.lag);
            assertTrue("correlation " + found.correlation, found.correlation > 0.99);
        }
    }

    @Test
    public void unrelatedAudioCorrelatesPoorly() {
        final float[] r = frames(1000, MAX_LAG + N, 1f);
        // Another song: a different tone and different noise.
        final float[] e = new float[2 * (N + 2 * MAX_LAG)];
        for (int i = 0; i < N + 2 * MAX_LAG; i++) {
            final long m = 900_000 + i;
            e[2 * i] = (float) (0.2 * Math.sin(2 * Math.PI * 1111.0 * m / 48000.0) + 0.1 * (song(m * 31 + 5) / 0.3));
            e[2 * i + 1] = e[2 * i];
        }
        final MixSplice.Lag found = MixSplice.findLag(r, MAX_LAG, e, MAX_LAG, N, MAX_LAG);
        assertTrue("correlation " + found.correlation, found.correlation < MixAudioSink.MIN_CORRELATION);
    }

    @Test
    public void silenceDoesNotBlowUp() {
        final float[] z = new float[2 * (N + 2 * MAX_LAG)];
        final MixSplice.Lag found = MixSplice.findLag(z, MAX_LAG, z, MAX_LAG, N, MAX_LAG);
        assertEquals(0, found.lag);
        assertTrue(Double.isFinite(found.correlation));
    }

    @Test
    public void aCoherentCrossfadeKeepsTheLevelAndAnEqualPowerOneKeepsThePower() {
        final int n = 480;
        final float[] a = new float[2 * n];
        final float[] b = new float[2 * n];
        java.util.Arrays.fill(a, 0.5f);
        java.util.Arrays.fill(b, 0.5f);
        final float[] out = new float[2 * n];
        MixSplice.crossfade(a, 0, b, 0, out, 0, n, true);
        for (int i = 0; i < 2 * n; i++) assertEquals(0.5f, out[i], 1e-6f);

        // Uncorrelated: powers add, so the result of two unit-power signals stays at unit power.
        final float[] x = new float[2 * n];
        final float[] y = new float[2 * n];
        java.util.Arrays.fill(x, 1f);
        java.util.Arrays.fill(y, 1f);
        MixSplice.crossfade(x, 0, y, 0, out, 0, n, false);
        // gains are cos and sin: for equal inputs the sum is cos+sin, the amplitude of the "power" blend of
        // correlated material, between 1 and sqrt(2): this is why coherent material crosses linearly.
        for (int i = 0; i < 2 * n; i++) assertTrue(out[i] >= 1f - 1e-6f && out[i] <= 1.4143f);
        // And the end points are the inputs.
        final float[] ramp = new float[2 * n];
        final float[] zero = new float[2 * n];
        java.util.Arrays.fill(ramp, 1f);
        MixSplice.crossfade(ramp, 0, zero, 0, out, 0, n, false);
        assertTrue(out[0] > 0.999f);
        assertTrue(out[2 * (n - 1)] < 0.01f);
    }

    @Test
    public void thePipelinesLagAndSpliceConstantsMatchThePlan() {
        assertEquals(4096, MixAudioSink.SPLICE_WINDOW_FRAMES_48K);
        assertEquals(1536, MixAudioSink.SPLICE_LAG_FRAMES_48K);
        assertEquals(10, MixAudioSink.SPLICE_CROSSFADE_MS);
        assertEquals(120, MixAudioSink.ABORT_RAMP_MS);
    }
}
