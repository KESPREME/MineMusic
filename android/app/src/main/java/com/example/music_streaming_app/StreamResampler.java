package com.example.music_streaming_app;

import java.util.Arrays;

/**
 * Sample-rate conversion of a mono float signal, one block at a time: a Kaiser-windowed sinc, with
 * the low-pass at 95 % of the lower of the two Nyquist rates.
 *
 * <p>The beat network reads 22 050 Hz, and a phone decodes 44 100 or 48 000 Hz. The averaging
 * resampler of {@link AudioDecoder#decodeToPcm16} is good enough for tempo and loudness; here the
 * input of a trained network should look like what it was trained on, so what is above the new
 * Nyquist is removed instead of folded back into the band.
 *
 * <p>Polyphase: the fractional position of an output sample takes one of P values (P = the reduced
 * output rate over the gcd of the two rates, e.g. 147 for 48 000 to 22 050; 1 for 44 100), and the
 * filter for each is computed once. A rate pair whose P is over {@value #MAX_PHASES} uses the
 * nearest of {@value #MAX_PHASES} phases instead (a timing error under a thousandth of a sample).
 *
 * <p>Pure Java, no Android classes: the JVM tests run it on a PC against sine waves. Not
 * thread-safe; one instance per signal.
 */
final class StreamResampler {
    /** Sink for the output samples. */
    interface Sink {
        void accept(float[] samples, int count);
    }

    /** Zero-crossings of the cutoff sinc on each side of the centre. */
    private static final int LOBES = 16;
    private static final double KAISER_BETA = 8.0;
    private static final double CUTOFF = 0.95;
    private static final int MAX_PHASES = 1024;

    private final double step;      // input samples per output sample
    private final double halfWidth; // kernel half width, input samples
    private final int phases;
    private final int taps;         // 2 * reach
    private final int reach;        // taps on each side of the position
    private final float[][] table;  // table[j][i]: weight of input floor(p) - reach + 1 + i at fraction j / phases

    private float[] buf = new float[0];
    private int bufLen;
    private long bufStart;          // absolute input index of buf[0]
    private double nextPos;         // absolute input position of the next output sample
    private long consumed;          // input samples pushed so far
    private long produced;

    private final float[] out = new float[8192];

    StreamResampler(int inRate, int outRate) {
        if (inRate <= 0 || outRate <= 0) throw new IllegalArgumentException("rate");
        this.step = (double) inRate / outRate;
        // Low-pass at CUTOFF x the lower Nyquist, in cycles per input sample.
        final double fc = 0.5 * Math.min(1.0, (double) outRate / inRate) * CUTOFF;
        this.halfWidth = LOBES / (2 * fc);
        this.reach = (int) Math.ceil(halfWidth);
        this.taps = 2 * reach;
        final int g = gcd(inRate, outRate);
        final int exact = outRate / g;
        this.phases = exact <= MAX_PHASES ? exact : MAX_PHASES;
        this.table = new float[phases][taps];
        final double i0Beta = besselI0(KAISER_BETA);
        for (int j = 0; j < phases; j++) {
            final double frac = (double) j / phases;
            for (int i = 0; i < taps; i++) {
                final double d = Math.abs((i - reach + 1) - frac);
                final double x = 2 * fc * d;
                final double sinc = x == 0 ? 1.0 : Math.sin(Math.PI * x) / (Math.PI * x);
                final double r = d / halfWidth;
                final double w = r >= 1 ? 0 : besselI0(KAISER_BETA * Math.sqrt(1 - r * r)) / i0Beta;
                table[j][i] = (float) (2 * fc * sinc * w);
            }
        }
    }

    /** Output samples produced so far. */
    long produced() {
        return produced;
    }

    /** Feeds [len] input samples; output goes to [sink] as it becomes computable. */
    void push(float[] in, int len, Sink sink) {
        if (len <= 0) return;
        append(in, len);
        consumed += len;
        drain(sink, Long.MAX_VALUE);
    }

    /** Flushes the tail, as if the signal went on in silence, so the output is as long as the input says. */
    void finish(Sink sink) {
        final long wanted = (long) Math.floor(consumed / step);
        // Zero-pad past the end by the kernel's reach, then stop at [wanted] samples.
        final int pad = reach + 2;
        append(new float[pad], pad);
        drain(sink, wanted);
    }

    private void append(float[] in, int len) {
        if (bufLen + len > buf.length) {
            buf = Arrays.copyOf(buf, Math.max(bufLen + len, buf.length * 2));
        }
        System.arraycopy(in, 0, buf, bufLen, len);
        bufLen += len;
    }

    private void drain(Sink sink, long maxOutput) {
        int n = 0;
        // An output at position p reads input floor(p) - reach + 1 .. floor(p) + reach.
        while (produced < maxOutput) {
            long base = (long) Math.floor(nextPos);
            int j = (int) Math.round((nextPos - base) * phases);
            if (j == phases) {
                j = 0;
                base++;
            }
            if (base + reach >= bufStart + bufLen) break; // the future is not here yet
            final float[] w = table[j];
            final long first = base - reach + 1 - bufStart;
            double acc = 0;
            if (first >= 0) {
                final int f = (int) first;
                for (int i = 0; i < taps; i++) acc += buf[f + i] * w[i];
            } else {
                // Before the start of the signal there is silence.
                for (int i = 0; i < taps; i++) {
                    final long idx = first + i;
                    if (idx >= 0) acc += buf[(int) idx] * w[i];
                }
            }
            out[n++] = (float) acc;
            produced++;
            nextPos += step;
            if (n == out.length) {
                sink.accept(out, n);
                n = 0;
            }
        }
        if (n > 0) sink.accept(out, n);
        // Keep only what the next output can still reach.
        final long keepFrom = (long) Math.floor(nextPos) - reach;
        final long drop = Math.min(bufLen, Math.max(0, keepFrom - bufStart));
        if (drop > 0) {
            System.arraycopy(buf, (int) drop, buf, 0, (int) (bufLen - drop));
            bufLen -= (int) drop;
            bufStart += drop;
        }
    }

    private static int gcd(int a, int b) {
        return b == 0 ? a : gcd(b, a % b);
    }

    /** Modified Bessel function of the first kind, order 0 (power series). */
    private static double besselI0(double x) {
        double sum = 1.0;
        double term = 1.0;
        final double q = x * x / 4.0;
        for (int k = 1; k < 60; k++) {
            term *= q / ((double) k * k);
            sum += term;
            if (term < 1e-14 * sum) break;
        }
        return sum;
    }
}
