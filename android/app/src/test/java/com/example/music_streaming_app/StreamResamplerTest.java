package com.example.music_streaming_app;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import java.util.Arrays;

import org.junit.Test;

/**
 * The resampler the beat network's input goes through. Sine waves have known answers: a tone below
 * the new Nyquist comes out at its own level and pitch, a tone above it is removed, not folded back.
 */
public class StreamResamplerTest {

    private static float[] resample(float[] in, int inRate, int outRate, int block) {
        final StreamResampler r = new StreamResampler(inRate, outRate);
        final float[][] acc = {new float[0]};
        final StreamResampler.Sink sink = (s, n) -> {
            final int at = acc[0].length;
            acc[0] = Arrays.copyOf(acc[0], at + n);
            System.arraycopy(s, 0, acc[0], at, n);
        };
        for (int i = 0; i < in.length; i += block) {
            r.push(Arrays.copyOfRange(in, i, Math.min(in.length, i + block)), Math.min(block, in.length - i), sink);
        }
        r.finish(sink);
        return acc[0];
    }

    private static float[] sine(double hz, int rate, double seconds, double amp) {
        final float[] x = new float[(int) (rate * seconds)];
        for (int i = 0; i < x.length; i++) x[i] = (float) (amp * Math.sin(2 * Math.PI * hz * i / rate));
        return x;
    }

    /** RMS of x[from, to) in dBFS relative to a full-scale sine (so a sine of amplitude 1 is 0 dB). */
    private static double db(float[] x, int from, int to) {
        double s = 0;
        for (int i = from; i < to; i++) s += x[i] * (double) x[i];
        final double rms = Math.sqrt(s / (to - from));
        return 20 * Math.log10(Math.max(rms * Math.sqrt(2), 1e-12));
    }

    @Test
    public void downsample48kTo22k_keepsATonePassband() {
        for (double hz : new double[] {100, 1000, 5000, 9000}) {
            final float[] out = resample(sine(hz, 48000, 4, 0.5), 48000, 22050, 4096);
            // 0.5 amplitude = -6.02 dB; the middle of the signal, clear of both ends.
            final double level = db(out, 22050, 22050 * 3);
            assertEquals("level of " + hz + " Hz", -6.02, level, 0.2);
        }
    }

    @Test
    public void downsample44k_keepsATonePassband() {
        final float[] out = resample(sine(3000, 44100, 3, 0.5), 44100, 22050, 1000);
        assertEquals(-6.02, db(out, 11025, 22050 * 2), 0.15);
    }

    @Test
    public void aToneAboveTheNewNyquistIsRemovedNotFolded() {
        // 14 kHz at 48 kHz would fold to 8.05 kHz at 22.05 kHz if it were not filtered out first.
        final float[] out = resample(sine(14000, 48000, 4, 0.5), 48000, 22050, 4096);
        assertTrue("alias at " + db(out, 22050, 22050 * 3) + " dB", db(out, 22050, 22050 * 3) < -60);
        // 13 kHz would be heard at 9.05 kHz.
        final float[] near = resample(sine(13000, 48000, 4, 0.5), 48000, 22050, 4096);
        assertTrue("13 kHz at " + db(near, 22050, 22050 * 3) + " dB", db(near, 22050, 22050 * 3) < -45);
    }

    @Test
    public void theOutputIsAsLongAsTheInputSays() {
        for (int[] rates : new int[][] {{48000, 22050}, {44100, 22050}, {32000, 22050}, {16000, 22050}, {22050, 22050}}) {
            final float[] in = sine(440, rates[0], 3.37, 0.3);
            final float[] out = resample(in, rates[0], rates[1], 3000);
            assertEquals("length " + rates[0] + " -> " + rates[1], in.length * (double) rates[1] / rates[0],
                    out.length, 1.0);
        }
    }

    @Test
    public void upsample16kTo22k_keepsTheToneAndItsPitch() {
        final float[] out = resample(sine(1000, 16000, 3, 0.5), 16000, 22050, 777);
        assertEquals(-6.02, db(out, 11025, 22050 * 2), 0.15);
        // The period: count zero crossings over one second.
        int crossings = 0;
        for (int i = 22050; i < 22050 * 2; i++) if (out[i - 1] < 0 && out[i] >= 0) crossings++;
        assertEquals(1000, crossings, 1);
    }

    @Test
    public void theSameSignalInOddBlocksGivesTheSameSamples() {
        final float[] in = sine(1234, 48000, 2, 0.4);
        final float[] a = resample(in, 48000, 22050, in.length);
        final float[] b = resample(in, 48000, 22050, 333);
        final float[] c = resample(in, 48000, 22050, 7919);
        assertEquals(a.length, b.length);
        assertEquals(a.length, c.length);
        for (int i = 0; i < a.length; i++) {
            assertEquals("sample " + i, a[i], b[i], 1e-5);
            assertEquals("sample " + i, a[i], c[i], 1e-5);
        }
    }

    @Test
    public void anImpulseKeepsItsPlaceToAFractionOfAFrame() {
        // A click at input sample 24000 (0.5 s at 48 kHz) lands at output sample 11025 (0.5 s at 22.05 kHz).
        final float[] in = new float[48000];
        in[24000] = 1f;
        final float[] out = resample(in, 48000, 22050, 4096);
        int peak = 0;
        for (int i = 0; i < out.length; i++) if (Math.abs(out[i]) > Math.abs(out[peak])) peak = i;
        assertEquals(11025, peak, 1);
    }
}
