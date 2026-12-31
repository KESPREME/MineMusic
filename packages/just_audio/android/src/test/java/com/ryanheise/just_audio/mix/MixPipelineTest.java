package com.ryanheise.just_audio.mix;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.exoplayer.audio.AudioSink;
import java.io.ByteArrayOutputStream;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;

/**
 * The AutoMix sink state machine (PASS -> ARMED -> RENDER -> RESUME -> PASS) against a fake
 * delegate and a fake renderer, with signals whose every sample is known: A is a 440 Hz sine, B a
 * 660 Hz tone with noise, and the fake renderer cross-fades between them with a delay line of the real
 * limiter's length. See docs/PLAN-automix-v2.md sections 3.3 and 4 (T4, T6).
 *
 * <p>Output position n (the n-th frame written to the delegate) always carries A's frame n: the
 * 87-frame FIFO is what makes that true across the takeover.
 */
public class MixPipelineTest {
    private static final int RATE = 48000;
    private static final int L = 87;
    private static final long OFFSET_A = 1_000_000_000_000L;
    private static final long OFFSET_B = OFFSET_A + 7_000_000L;

    static float a(long n) {
        return (float) (0.4 * Math.sin(2 * Math.PI * 440.0 * n / RATE));
    }

    /** Deterministic noise in [-1, 1): a pure tone would match itself at every period, and music does not. */
    private static double hash(long m) {
        long x = m * 0x9E3779B97F4A7C15L;
        x ^= x >>> 29;
        x *= 0xBF58476D1CE4E5B9L;
        x ^= x >>> 32;
        return ((x & 0xFFFFFF) / (double) 0x800000) - 1.0;
    }

    /** B: a 660 Hz tone with lightly smoothed noise on it, so that its alignment is unique. */
    static float bFull(long m) {
        return (float) (0.2 * Math.sin(2 * Math.PI * 660.0 * m / RATE + 0.3) + 0.075 * (hash(m) + hash(m - 1)));
    }

    // ---- the delegate ----------------------------------------------------------------------------

    /** Records what reaches the "AudioTrack"; can accept a few bytes at a time (backpressure). */
    private final class Delegate {
        final List<Format> configured = new ArrayList<>();
        final ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        final List<Long> ptsOfFirstCall = new ArrayList<>();
        int acceptPerCall = Integer.MAX_VALUE;
        /** An AudioTrack of a real size: bytes free in it; unbounded unless a test plays it out. */
        long room = Long.MAX_VALUE;
        int handleCalls;
        boolean ended;
        int flushes;
        Object lastBuffer;

        // DefaultAudioSink's own timestamp bookkeeping (media3 1.x handleBuffer): the first buffer
        // after a flush sets the media clock; every later one is checked against "where the frames
        // submitted so far end", and a jump over 200 ms is an UnexpectedDiscontinuityException unless
        // handleDiscontinuity() asked for a re-sync since the last buffer.
        boolean keepBytes = true;
        boolean needsInit = true;
        boolean needsSync;
        long startMediaUs;
        long submittedFrames;
        int discontinuityErrors;
        int resyncs;
        long worstDriftUs;

        final AudioSink sink = (AudioSink) Proxy.newProxyInstance(
                AudioSink.class.getClassLoader(), new Class<?>[] {AudioSink.class}, new InvocationHandler() {
                    @Override
                    public Object invoke(Object proxy, java.lang.reflect.Method m, Object[] args) {
                        switch (m.getName()) {
                            case "configure":
                                configured.add((Format) args[0]);
                                return null;
                            case "handleDiscontinuity":
                                needsSync = true;
                                return null;
                            case "handleBuffer": {
                                final ByteBuffer b = (ByteBuffer) args[0];
                                handleCalls++;
                                lastBuffer = b;
                                if (room <= 0) return false;
                                if (b.position() == 0) {
                                    final long pts = (Long) args[1];
                                    ptsOfFirstCall.add(pts);
                                    final long frameBytes = floatPcm ? 8 : 4;
                                    if (needsInit) {
                                        startMediaUs = Math.max(0, pts);
                                        needsInit = false;
                                    }
                                    final long expected = startMediaUs + submittedFrames * 1_000_000L / RATE;
                                    worstDriftUs = Math.max(worstDriftUs, Math.abs(expected - pts));
                                    if (!needsSync && Math.abs(expected - pts) > 200_000) {
                                        discontinuityErrors++;
                                        needsSync = true;
                                    }
                                    if (needsSync) {
                                        startMediaUs += pts - expected;
                                        needsSync = false;
                                        resyncs++;
                                    }
                                    submittedFrames += b.remaining() / frameBytes;
                                }
                                final int n = (int) Math.min(Math.min(b.remaining(), acceptPerCall), room);
                                if (room != Long.MAX_VALUE) room -= n;
                                if (keepBytes) {
                                    final byte[] chunk = new byte[n];
                                    b.get(chunk);
                                    bytes.write(chunk, 0, n);
                                } else {
                                    b.position(b.position() + n);
                                }
                                return !b.hasRemaining();
                            }
                            case "flush":
                                flushes++;
                                bytes.reset();
                                needsInit = true;
                                needsSync = false;
                                submittedFrames = 0;
                                return null;
                            case "isEnded":
                                return ended;
                            default:
                                break;
                        }
                        final Class<?> r = m.getReturnType();
                        if (r == boolean.class) return false;
                        if (r == int.class) return 0;
                        if (r == long.class) return 0L;
                        return null;
                    }
                });

        /** What was written, as floats (the format is float). */
        float[] floats() {
            final byte[] raw = bytes.toByteArray();
            final ByteBuffer bb = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN);
            final float[] out = new float[raw.length / 4];
            for (int i = 0; i < out.length; i++) out[i] = bb.getFloat(4 * i);
            return out;
        }

        short[] shorts() {
            final byte[] raw = bytes.toByteArray();
            final ByteBuffer bb = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN);
            final short[] out = new short[raw.length / 2];
            for (int i = 0; i < out.length; i++) out[i] = bb.getShort(2 * i);
            return out;
        }
    }

    // ---- the renderer ----------------------------------------------------------------------------

    /**
     * mix(f) = (1-u) A(f) + u B(f) with u = f/M until M, then B alone; the output is delayed by L
     * frames like the real limiter's. B(f) = bFull(cueIdx + f). The renderer reads A from the buffer
     * it is given (null = silence), so what the sink feeds it is what the test sees.
     */
    private static final class FakeRenderer implements MixRenderer {
        @Override
        public int runwayFrames() {
            return runway;
        }

        final int mixFrames;
        final long cueIdx;
        final double[] delay = new double[2 * L];
        long q;
        boolean closed;
        boolean fail;
        int runway;
        long fedFrames;
        long nullFrames;

        FakeRenderer(int mixFrames, long cueIdx) {
            this.mixFrames = mixFrames;
            this.cueIdx = cueIdx;
        }

        @Override
        public int latencyFrames() {
            return L;
        }

        @Override
        public int mixFrames() {
            return mixFrames;
        }

        @Override
        public boolean process(ByteBuffer aBuf, ByteBuffer out, int frames) {
            if (fail) return false;
            for (int i = 0; i < frames; i++, q++) {
                final double av = aBuf == null ? 0 : aBuf.getFloat(8 * i);
                if (aBuf == null) nullFrames++;
                final long f = q;
                final double u = f >= mixFrames ? 1.0 : (double) f / mixFrames;
                final double ga = f >= mixFrames ? 0.0 : 1.0 - u;
                final double v = ga * av + u * bFull(cueIdx + f);
                final int slot = (int) (q % L);
                final double outV = q < L ? 0.0 : delay[slot];
                delay[slot] = v;
                out.putFloat(8 * i, (float) outV);
                out.putFloat(8 * i + 4, (float) outV);
            }
            fedFrames += frames;
            return true;
        }

        @Override
        public double deepestGainDb() {
            return -1.5;
        }

        @Override
        public boolean regionExhausted() {
            return false;
        }

        @Override
        public void close() {
            closed = true;
        }
    }

    /**
     * The same mix with A at its own speed (the plan's outRate): output frame f takes A(round(f * rate)),
     * and nothing comes out until {@link #PRIME} frames more than that are in, like the real stretcher.
     */
    private static final class LiveRenderer implements MixRenderer {
        static final int PRIME = 7200;
        final int mixFrames;
        final long cueIdx;
        final double rate;
        final float[] in = new float[1 << 19];
        final double[] delay = new double[L];
        int pushed;
        int q;
        int nullFrames;
        boolean closed;

        LiveRenderer(int mixFrames, long cueIdx, double rate) {
            this.mixFrames = mixFrames;
            this.cueIdx = cueIdx;
            this.rate = rate;
        }

        @Override
        public int latencyFrames() {
            return L;
        }

        @Override
        public int mixFrames() {
            return mixFrames;
        }

        @Override
        public boolean process(ByteBuffer a, ByteBuffer out, int frames) {
            throw new AssertionError("a variable-rate renderer is pushed and pulled");
        }

        @Override
        public boolean variableRate() {
            return true;
        }

        @Override
        public long neededInput(long outFrames) {
            return Math.round((q + outFrames) * rate) + PRIME;
        }

        @Override
        public boolean push(ByteBuffer a, int frames) {
            for (int i = 0; i < frames; i++) {
                if (a == null) nullFrames++;
                in[pushed++] = a == null ? 0f : a.getFloat(8 * i);
            }
            return true;
        }

        @Override
        public int pull(ByteBuffer out, int maxFrames) {
            int done = 0;
            while (done < maxFrames) {
                final int n = Math.min(256, maxFrames - done);
                if (pushed < neededInput(n)) break;
                for (int i = 0; i < n; i++, q++, done++) {
                    final double u = q >= mixFrames ? 1.0 : (double) q / mixFrames;
                    final double v = (q >= mixFrames ? 0.0 : (1.0 - u) * in[(int) Math.round(q * rate)]) + u * bFull(cueIdx + q);
                    final float outV = (float) (q < L ? 0.0 : delay[q % L]);
                    delay[q % L] = v;
                    out.putFloat(8 * done, outV);
                    out.putFloat(8 * done + 4, outV);
                }
            }
            return done;
        }

        @Override
        public double deepestGainDb() {
            return 0;
        }

        @Override
        public boolean regionExhausted() {
            return false;
        }

        @Override
        public void close() {
            closed = true;
        }
    }

    // ---- the harness -------------------------------------------------------------------------------

    private Delegate delegate;
    private MixAudioSink sink;
    private final List<MixEvent> events = new ArrayList<>();
    private boolean floatPcm = true;

    @Before
    public void setUp() {
        MixControl.setAutoMixMode(true);
        MixControl.setDump(false);
        MixControl.setEventListener(events::add);
        delegate = new Delegate();
    }

    @After
    public void tearDown() {
        MixControl.setAutoMixMode(false);
        MixControl.setEventListener(null);
        if (sink != null) sink.release();
    }

    private Format format(int rate, boolean floatEnc) {
        return new Format.Builder()
                .setSampleMimeType(MimeTypes.AUDIO_RAW)
                .setSampleRate(rate)
                .setChannelCount(2)
                .setPcmEncoding(floatEnc ? C.ENCODING_PCM_FLOAT : C.ENCODING_PCM_16BIT)
                .build();
    }

    private void open(boolean floatEnc) throws Exception {
        floatPcm = floatEnc;
        sink = new MixAudioSink(delegate.sink, null, RATE, null);
        sink.setAudioSessionId(77);
        sink.configure(format(RATE, floatEnc), 0, null);
        sink.setOutputStreamOffsetUs(OFFSET_A);
    }

    /** Frames [from, to) of {@code gen} as one buffer, offered until the sink takes it. */
    private void feed(java.util.function.LongToDoubleFunction gen, long from, long to, long offsetUs, long firstFrameOfStream)
            throws Exception {
        final int chunk = 1000;
        for (long s = from; s < to; s += chunk) {
            final int n = (int) Math.min(chunk, to - s);
            final ByteBuffer b = ByteBuffer.allocate(n * (floatPcm ? 8 : 4)).order(ByteOrder.LITTLE_ENDIAN);
            for (int i = 0; i < n; i++) {
                final double v = gen.applyAsDouble(s + i);
                if (floatPcm) {
                    b.putFloat((float) v);
                    b.putFloat((float) v);
                } else {
                    final short q = (short) Math.round(v * 32768.0);
                    b.putShort(q);
                    b.putShort(q);
                }
            }
            b.flip();
            final long pts = offsetUs + (s - firstFrameOfStream) * 1_000_000L / RATE;
            int guard = 0;
            while (!sink.handleBuffer(b, pts, 1)) {
                assertTrue("sink never took the buffer", ++guard < 100000);
            }
        }
    }

    private void feedA(long from, long to) throws Exception {
        feed(n -> a(n), from, to, OFFSET_A, 0);
    }

    /** Arms a mix at {@code takeoverMs}; the sink must accept. */
    private FakeRenderer arm(int mixFrames, long cueIdx, long takeoverMs) {
        final FakeRenderer r = new FakeRenderer(mixFrames, cueIdx);
        final MixArm arm = new MixArm("A->B", "X", takeoverMs, 100, RATE, r, 0);
        assertTrue("arm accepted", MixControl.arm(77, arm));
        return r;
    }

    private LiveRenderer armLive(int mixFrames, long cueIdx, long takeoverMs, long handoffMs, double rate) {
        final LiveRenderer r = new LiveRenderer(mixFrames, cueIdx, rate);
        assertTrue("arm accepted", MixControl.arm(77, new MixArm("A->B", "B", takeoverMs, handoffMs, RATE, r, 0)));
        return r;
    }

    private MixEvent event(String type) {
        for (MixEvent e : events) if (e.type.equals(type)) return e;
        return null;
    }

    private static long takeoverIdx(long ms) {
        return (long) Math.ceil(ms * RATE / 1000.0);
    }

    // ================================================================================================

    @Test
    public void fifoLengthIsTheLimiterLookahead() {
        assertEquals(87, MixAudioSink.fifoFramesFor(48000));
        assertEquals(81, MixAudioSink.fifoFramesFor(44100));
        assertEquals(159, MixAudioSink.fifoFramesFor(96000));
    }

    @Test
    public void pass_isBitExactAndDelaysByTheFifoUntilTheStreamEnds() throws Exception {
        for (boolean fl : new boolean[] {true, false}) {
            delegate = new Delegate();
            open(fl);
            feedA(0, 10000);
            final int bytesPerFrame = fl ? 8 : 4;
            // The FIFO holds 87 frames back while the stream runs.
            assertEquals((10000 - L) * bytesPerFrame, delegate.bytes.size());
            assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
            sink.playToEndOfStream();
            assertEquals("the end of the stream releases the FIFO", 10000 * bytesPerFrame, delegate.bytes.size());
            if (fl) {
                final float[] out = delegate.floats();
                for (int n = 0; n < 10000; n++) {
                    assertEquals(a(n), out[2 * n], 0f);
                    assertEquals(a(n), out[2 * n + 1], 0f);
                }
            } else {
                final short[] out = delegate.shorts();
                for (int n = 0; n < 10000; n++) {
                    assertEquals(Math.round(a(n) * 32768.0), out[2 * n]);
                }
            }
            sink.release();
        }
    }

    @Test
    public void format_isConfiguredOnceAtTheDeviceRate_andMonoStaysAForwarder() throws Exception {
        open(true);
        assertEquals(1, delegate.configured.size());
        assertEquals(RATE, delegate.configured.get(0).sampleRate);

        delegate = new Delegate();
        sink.release();
        sink = new MixAudioSink(delegate.sink, null, RATE, null);
        sink.setAudioSessionId(77);
        final Format mono = new Format.Builder().setSampleMimeType(MimeTypes.AUDIO_RAW).setSampleRate(RATE)
                .setChannelCount(1).setPcmEncoding(C.ENCODING_PCM_16BIT).build();
        sink.configure(mono, 0, null);
        assertSame("a format the pipeline cannot take reaches the delegate untouched", mono, delegate.configured.get(0));
        final ByteBuffer buf = ByteBuffer.allocate(64);
        sink.handleBuffer(buf, 5L, 1);
        assertSame(buf, delegate.lastBuffer);
        assertFalse("and it cannot be armed", MixControl.arm(77, new MixArm("x", "X", 0, 0, RATE, new FakeRenderer(10, 0), 0)));
    }

    @Test
    public void aStreamAtAnotherRateWithoutAConverter_isNotMixed() throws Exception {
        sink = new MixAudioSink(delegate.sink, null, RATE, null);
        sink.setAudioSessionId(77);
        final Format f44 = format(44100, true);
        sink.configure(f44, 0, null);
        assertSame(f44, delegate.configured.get(0));
        assertFalse(MixControl.arm(77, new MixArm("x", "X", 0, 0, RATE, new FakeRenderer(10, 0), 0)));
    }

    @Test
    public void isMixBusy_isTrueFromTheArmToTheEndOfTheMix_andWhileArming() throws Exception {
        open(true);
        assertFalse("a sink passing audio through is not busy", MixControl.isMixBusy());
        final long takeoverMs = 500;
        final long t = takeoverIdx(takeoverMs);
        arm(200_000, 100_000, takeoverMs);
        assertTrue("armed: the beat analysis keeps out", MixControl.isMixBusy());
        feedA(0, t + 3000);
        assertEquals(MixAudioSink.State.RENDER, sink.stateForTest());
        assertTrue("rendering", MixControl.isMixBusy());
        MixControl.abort(77, "user");
        feedA(t + 3000, t + 3000 + 12000);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertFalse("and free again once the sink is back to passing", MixControl.isMixBusy());

        // While a mix is being prepared (region decode, renderer open) there is no sink state yet.
        MixControl.armingStarted();
        assertTrue(MixControl.isMixBusy());
        MixControl.armingDone();
        assertFalse(MixControl.isMixBusy());
    }

    @Test
    public void armed_waitsForTheExactTakeoverFrame_thenRenders() throws Exception {
        open(true);
        final long takeoverMs = 500;
        final long t = takeoverIdx(takeoverMs); // 24000
        final int m = 6000;
        final FakeRenderer r = arm(m, 100_000, takeoverMs);
        feedA(0, t - 1);
        assertEquals(MixAudioSink.State.ARMED, sink.stateForTest());
        assertEquals(0, events.size());
        feedA(t - 1, t);
        assertEquals("the frame before the takeover is still dry", MixAudioSink.State.ARMED, sink.stateForTest());
        feedA(t, t + 1);
        assertEquals(MixAudioSink.State.RENDER, sink.stateForTest());
        final MixEvent started = event("started");
        assertNotNull(started);
        assertEquals((int) t, ((Number) started.info.get("takeoverFrame")).intValue());

        feedA(t + 1, t + 3000);
        final float[] out = delegate.floats();
        // Output n carries A(n) for n < takeover: the FIFO bridged the renderer's startup delay...
        for (int n = 0; n < t; n++) assertEquals("dry frame " + n, a(n), out[2 * n], 0f);
        // ...and from the takeover frame on it is mix frame n - t, exactly the fake renderer's formula.
        for (int f = 0; f < 2900 - L; f++) {
            final double u = (double) f / m;
            final float want = (float) ((1 - u) * a(t + f) + u * bFull(100_000 + f));
            assertEquals("mix frame " + f, want, out[2 * (int) (t + f)], 1e-6f);
        }
    }

    /** Runs a whole mix and the splice; returns the output. */
    private float[] wholeMix(int deltaFrames, boolean aEndsEarly) throws Exception {
        return wholeMix(deltaFrames, aEndsEarly, true);
    }

    private float[] wholeMix(int deltaFrames, boolean aEndsEarly, boolean fl) throws Exception {
        open(fl);
        final long takeoverMs = 500;
        final long t = takeoverIdx(takeoverMs);
        final int m = 6000;
        final long cueIdx = 200_000;
        final FakeRenderer r = arm(m, cueIdx, takeoverMs);
        final long resumeIdx = cueIdx + m;
        final int extNeeded = 4096 + 1536; // the sink's splice window + lag at 48 kHz
        final long needA = L + m + extNeeded; // A frames the renderer wants after the takeover
        final long aTotal = aEndsEarly ? t + 2500 : t + needA + 4000;
        feedA(0, aTotal);

        // The next item: a new stream offset, a discontinuity, then the player's copy of B, which is
        // `delta` frames off the renderer's.
        sink.setOutputStreamOffsetUs(OFFSET_B);
        sink.handleDiscontinuity();
        feed(k -> bFull(resumeIdx + k + deltaFrames), 0, 12000, OFFSET_B, 0);
        sink.playToEndOfStream();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue("the renderer was released", r.closed);
        if (fl) return delegate.floats();
        final short[] s = delegate.shorts();
        final float[] f = new float[s.length];
        for (int i = 0; i < s.length; i++) f[i] = s[i] / 32768f;
        return f;
    }

    @Test
    public void wholeMix_recoversAPlus12msLag_andSplicesWithoutAClick() throws Exception {
        final int delta = 576; // +12 ms at 48 kHz: the player's copy is that many frames ahead
        final float[] out = wholeMix(delta, false);
        final MixEvent done = event("done");
        assertNotNull("done event", done);
        assertEquals("the lag, to one sample", -delta, ((Number) done.info.get("lagFrames")).intValue());
        assertTrue(((Number) done.info.get("correlation")).doubleValue() > 0.99);
        assertEquals(true, done.info.get("spliced"));
        checkContinuousB(out);
    }

    @Test
    public void wholeMix_recoversAMinus12msLag() throws Exception {
        final int delta = -576;
        final float[] out = wholeMix(delta, false);
        final MixEvent done = event("done");
        assertNotNull(done);
        assertEquals(-delta, ((Number) done.info.get("lagFrames")).intValue());
        checkContinuousB(out);
    }

    @Test
    public void wholeMix_withNoLag() throws Exception {
        final float[] out = wholeMix(0, false);
        assertEquals(0, ((Number) event("done").info.get("lagFrames")).intValue());
        checkContinuousB(out);
    }

    @Test
    public void wholeMix_whenAEndsBeforeTheRendererIsDone_theRendererRunsOnAlone() throws Exception {
        final int delta = 240;
        final float[] out = wholeMix(delta, true);
        assertEquals(-delta, ((Number) event("done").info.get("lagFrames")).intValue());
        checkContinuousB(out);
    }

    /** After the mix the output is B's sine, sample for sample, and the splice has no click. */
    private void checkContinuousB(float[] out) {
        checkContinuousB(out, 6000);
    }

    private void checkContinuousB(float[] out, int m) {
        checkContinuousB(out, m, 200_000);
    }

    private void checkContinuousB(float[] out, int m, long cueIdx) {
        final long t = takeoverIdx(500);
        final long mixEnd = t + m;
        final long resumeIdx = cueIdx + m;
        final int from = (int) mixEnd;
        final int to = out.length / 2;
        assertTrue("there is B to check: " + to, to - from > 8000);
        double worst = 0;
        double worstSecondDiff = 0;
        for (int n = from; n < to - L - 1; n++) {
            worst = Math.max(worst, Math.abs(out[2 * n] - bFull(resumeIdx + (n - from))));
            if (n >= from + 2) {
                final double d2 = Math.abs(out[2 * n] - 2 * out[2 * (n - 1)] + out[2 * (n - 2)]);
                worstSecondDiff = Math.max(worstSecondDiff, d2);
            }
        }
        assertTrue("the output is B's own waveform after the mix, off by at most " + worst, worst < 2e-6);
        // T4: the largest second difference of a clean sine of this frequency and level.
        double ref = 0;
        for (int n = 2; n < 4000; n++) {
            ref = Math.max(ref, Math.abs(bFull(n) - 2 * bFull(n - 1) + bFull(n - 2)));
        }
        assertTrue("splice click statistic " + worstSecondDiff + " vs the sine's own " + ref,
                worstSecondDiff <= 1.2 * ref);
        // Nothing from A's silent tail or from before the mix was lost or doubled: the frames before the mix are A.
        for (int n = 0; n < t; n++) assertEquals(a(n), out[2 * n], 0f);
    }

    /**
     * The phone's case: an AudioTrack of 320 ms that plays all the time, a player that comes with the next
     * song 1.5 s after the mix has ended, and then decodes it at eight times its speed.
     */
    private int silentTicksAfterAMix(int runwayFrames) throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final int m = 6000;
        final long cueIdx = 200_000;
        final FakeRenderer r = arm(m, cueIdx, 500);
        r.runway = runwayFrames;
        final long rendered = t + L + m + 4096 + 1536;
        feedA(0, rendered - 100);
        // From here on the track has room for 320 ms and plays 10 ms a tick.
        final long capacity = 15360 * 8;
        final long tick = 480 * 8;
        delegate.room = capacity;
        feedA(rendered - 100, rendered + 4000); // the rest of A, which is not played
        int silent = 0;
        long fed = 0;
        for (int i = 0; i < 400 && sink.stateForTest() != MixAudioSink.State.PASS; i++) {
            sink.getCurrentPositionUs(false);
            if (i == 150) {
                sink.setOutputStreamOffsetUs(OFFSET_B);
                sink.handleDiscontinuity();
            }
            if (i >= 150) {
                for (int k = 0; k < 4; k++) {
                    final ByteBuffer b = ByteBuffer.allocate(960 * 8).order(ByteOrder.LITTLE_ENDIAN);
                    for (int j = 0; j < 960; j++) {
                        final float v = bFull(cueIdx + m + fed + j);
                        b.putFloat(v);
                        b.putFloat(v);
                    }
                    b.flip();
                    if (!sink.handleBuffer(b, OFFSET_B + fed * 1_000_000L / RATE, 1)) break;
                    fed += 960;
                }
            }
            if (delegate.room >= capacity) silent++;
            delegate.room = Math.min(capacity, delegate.room + tick);
        }
        assertEquals("the splice was made", MixAudioSink.State.PASS, sink.stateForTest());
        assertEquals(true, event("done").info.get("spliced"));
        delegate.room = Long.MAX_VALUE;
        feed(k -> bFull(cueIdx + m + k), fed, fed + 12000, OFFSET_B, 0);
        sink.playToEndOfStream();
        return silent;
    }

    @Test
    public void theRunwayCoversAPlayerThatIsLateWithTheNextSong() throws Exception {
        assertEquals("ticks with nothing to play", 0, silentTicksAfterAMix(4 * RATE));
        // One song from the mix to the end, whatever part of it came from whom.
        checkContinuousB(delegate.floats());
        assertEquals(0, delegate.discontinuityErrors);
    }

    @Test
    public void withoutARunwayTheSongStopsAfterItsMix() throws Exception {
        assertTrue(silentTicksAfterAMix(0) > 100);
        checkContinuousB(delegate.floats());
    }

    // ---- A at a variable speed (outRate) -----------------------------------------------------------

    @Test
    public void liveRate_emitsNothingWhilePriming_thenHandsOffAndSplicesInOutputFrames() throws Exception {
        for (final double rate : new double[] {1.08, 0.93}) {
            delegate = new Delegate();
            events.clear();
            if (sink != null) sink.release();
            open(true);
            final long t = takeoverIdx(500);
            final int m = 12000;
            final long cueIdx = 200_000;
            final LiveRenderer r = armLive(m, cueIdx, 500, 100, rate); // handoff at output frame 4800
            final long prime = LiveRenderer.PRIME;

            feedA(0, t + prime - 1);
            assertEquals("priming: only the dry song and the FIFO are out", t, delegate.bytes.size() / 8);
            assertEquals(MixAudioSink.State.RENDER, sink.stateForTest());
            feedA(t + prime - 1, t + prime + 3000);
            assertTrue("the handoff waits for 4800 OUTPUT frames", event("handoff") == null);
            feedA(t + prime + 3000, t + prime + 8000);
            assertNotNull(event("handoff"));

            final long extNeeded = 4096 + 1536;
            final long wanted = Math.round((L + m + extNeeded) * rate) + prime;
            feedA(t + prime + 8000, t + wanted + 4000);
            assertEquals("the renderer got exactly the A frames it asked for", wanted, r.pushed);
            assertEquals(MixAudioSink.State.DROP, sink.stateForTest());

            sink.setOutputStreamOffsetUs(OFFSET_B);
            sink.handleDiscontinuity();
            feed(k -> bFull(cueIdx + m + k + 240), 0, 12000, OFFSET_B, 0);
            sink.playToEndOfStream();
            assertTrue(r.closed);
            final MixEvent done = event("done");
            assertNotNull(done);
            assertEquals(-240, ((Number) done.info.get("lagFrames")).intValue());
            assertEquals((long) m, ((Number) done.info.get("emittedFrames")).longValue());
            final float[] out = delegate.floats();
            for (int f = 0; f < m; f++) {
                final double u = (double) f / m;
                final float want = (float) ((1 - u) * a(t + Math.round(f * rate)) + u * bFull(cueIdx + f));
                assertEquals("mix frame " + f + " at rate " + rate, want, out[2 * (int) (t + f)], 1e-6f);
            }
            checkContinuousB(out, m);
        }
    }

    @Test
    public void liveRate_whenAEndsDuringPriming_theRendererIsFedSilenceAndTheSpliceHolds() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final int m = 6000;
        final long cueIdx = 200_000;
        final LiveRenderer r = armLive(m, cueIdx, 500, 0, 0.93);
        feedA(0, t + 2500); // A ends before a single mix frame is out
        sink.setOutputStreamOffsetUs(OFFSET_B);
        sink.handleDiscontinuity();
        feed(k -> bFull(cueIdx + m + k), 0, 12000, OFFSET_B, 0);
        sink.playToEndOfStream();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        assertTrue("silence for what A did not have: " + r.nullFrames, r.nullFrames > 9000);
        assertEquals(Boolean.TRUE, event("done").info.get("spliced"));
        final float[] out = delegate.floats();
        assertEquals("mix frame 0 is A", a(t), out[2 * (int) t], 1e-6f);
        checkContinuousB(out, m);
    }

    @Test
    public void liveRate_abortMidMix_rampsOutAndGoesBackToTheDrySong() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        // 0.93, not above 1: the fake resamples by nearest neighbour, which above 1 skips samples (a step of
        // two) by construction and would hide or fake a click of the sink's.
        final LiveRenderer r = armLive(200_000, 100_000, 500, 0, 0.93);
        feedA(0, t + 12000);
        final int writtenAtAbort = delegate.bytes.size() / 8;
        assertTrue("mixing", writtenAtAbort > t);
        MixControl.abort(77, "user");
        feedA(t + 12000, t + 36000);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        assertEquals("user", event("aborted").reason);
        final float[] out = delegate.floats();
        final int end = writtenAtAbort + 5760; // 120 ms
        double step = 0, silent = 0, after = 0;
        for (int n = writtenAtAbort + 1; n < end + 800; n++) step = Math.max(step, Math.abs(out[2 * n] - out[2 * (n - 1)]));
        for (int n = end; n < end + 80; n++) silent = Math.max(silent, Math.abs(out[2 * n]));
        for (int n = end + 1000; n < end + 3000; n++) after = Math.max(after, Math.abs(out[2 * n]));
        assertTrue("no step: " + step, step < 0.04);
        assertTrue("silent at the end of the ramp: " + silent, silent < 1e-3);
        assertTrue("the dry song plays again", after > 0.2);
    }

    @Test
    public void liveRate_flushWhilePriming_releasesTheRendererAndThePassthroughResumes() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final LiveRenderer r = armLive(20000, 100_000, 500, 0, 0.93);
        feedA(0, t + 1000);
        assertEquals(MixAudioSink.State.RENDER, sink.stateForTest());
        sink.flush();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        assertEquals("flush", event("aborted").reason);
        final int written = delegate.bytes.size();
        feed(n -> a(n + 5000), 0, 4000, OFFSET_A, 0);
        sink.playToEndOfStream();
        final float[] out = delegate.floats();
        assertEquals(4000, out.length / 2 - written / 8);
        for (int n = 0; n < 4000; n++) assertEquals(a(n + 5000), out[2 * n], 0f);
    }

    @Test
    public void liveRate_slowPullsCountAsUnderruns() throws Exception {
        open(true);
        final long[] t0 = {0};
        sink.setClockForTest(new MixAudioSink.NanoClock() {
            boolean first = true;

            @Override
            public long nanos() {
                t0[0] += first ? 0 : 400_000_000L; // every pull takes 400 ms, for at most 2048 frames
                first = !first;
                return t0[0];
            }
        });
        final long t = takeoverIdx(500);
        final LiveRenderer r = armLive(200_000, 100_000, 500, 0, 1.0);
        feedA(0, t + 40000);
        assertTrue(r.closed);
        assertEquals("underrun", event("aborted").reason);
    }

    @Test
    public void backpressure_holdsTheIncomingSongsFirstBufferWhileTheRendererRunsOn() throws Exception {
        open(true);
        final long takeoverMs = 500;
        final long t = takeoverIdx(takeoverMs);
        final int m = 20000;
        final FakeRenderer r = arm(m, 100_000, takeoverMs);
        feedA(0, t + 2000); // A then ends, 18000+ frames of mix short of what the renderer wants
        sink.setOutputStreamOffsetUs(OFFSET_B);
        sink.handleDiscontinuity();

        // The delegate takes one small piece per call: the sink has to hold B's buffer back.
        delegate.acceptPerCall = 4000;
        final ByteBuffer b0 = ByteBuffer.allocate(8 * 1000).order(ByteOrder.LITTLE_ENDIAN);
        for (int i = 0; i < 2000; i++) b0.putFloat(bFull(120_000 + i));
        b0.flip();
        final int before = b0.position();
        int falses = 0;
        boolean taken = false;
        for (int i = 0; i < 100000 && !taken; i++) {
            taken = sink.handleBuffer(b0, OFFSET_B, 1);
            if (!taken) {
                falses++;
                assertEquals("a held buffer is not touched", before, b0.position());
                assertEquals("the renderer is still mixing", MixAudioSink.State.DROP == sink.stateForTest()
                        || MixAudioSink.State.TAIL == sink.stateForTest(), true);
            }
        }
        assertTrue("held back at least once: " + falses, falses > 5);
        assertTrue(taken);
        assertTrue("the renderer was fed silence for the frames A did not have", r.nullFrames > 10000);
    }

    @Test
    public void abort_rampsTheMixOutOver120ms_andTheDryStreamFadesBackIn() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final FakeRenderer r = arm(200_000, 100_000, 500);
        feedA(0, t + 3000);
        assertEquals(MixAudioSink.State.RENDER, sink.stateForTest());
        final int writtenAtAbort = delegate.bytes.size() / 8;
        MixControl.abort(77, "user");
        feedA(t + 3000, t + 3000 + 12000);
        final float[] out = delegate.floats();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        final MixEvent ab = event("aborted");
        assertNotNull(ab);
        assertEquals("user", ab.reason);

        final int rampLen = 5760; // 120 ms at 48 kHz
        final int start = writtenAtAbort;
        // The ramp starts from the mix as it was and reaches silence at 120 ms.
        double prev = Double.NaN;
        double maxStep = 0;
        for (int n = start; n < start + rampLen + 200 && n < out.length / 2; n++) {
            final double v = out[2 * n];
            if (!Double.isNaN(prev)) maxStep = Math.max(maxStep, Math.abs(v - prev));
            prev = v;
        }
        assertTrue("no step in the ramp: " + maxStep, maxStep < 0.04);
        double tailPeak = 0;
        for (int n = start + rampLen; n < start + rampLen + 200; n++) tailPeak = Math.max(tailPeak, Math.abs(out[2 * n]));
        assertTrue("silent at the end of the ramp, peak " + tailPeak, tailPeak < 1e-6);
        double midPeakEarly = 0, midPeakLate = 0;
        for (int n = start; n < start + 500; n++) midPeakEarly = Math.max(midPeakEarly, Math.abs(out[2 * n]));
        for (int n = start + rampLen / 2; n < start + rampLen / 2 + 500; n++) midPeakLate = Math.max(midPeakLate, Math.abs(out[2 * n]));
        assertTrue("it fades: " + midPeakEarly + " -> " + midPeakLate, midPeakLate < midPeakEarly * 0.75);
        // Then the dry stream is back, from silence (no step at its first frame).
        double afterPeak = 0;
        for (int n = start + rampLen + 1000; n < start + rampLen + 3000 && n < out.length / 2; n++) {
            afterPeak = Math.max(afterPeak, Math.abs(out[2 * n]));
        }
        assertTrue("the dry stream plays again", afterPeak > 0.2);
        double stepAtReturn = 0;
        for (int n = start + rampLen + 1; n < start + rampLen + 800 && n < out.length / 2; n++) {
            stepAtReturn = Math.max(stepAtReturn, Math.abs(out[2 * n] - out[2 * (n - 1)]));
        }
        assertTrue("fade-in is smooth: " + stepAtReturn, stepAtReturn < 0.04);
    }

    @Test
    public void flushMidRender_returnsToPass_andDropsEverythingInFlight() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final FakeRenderer r = arm(20000, 100_000, 500);
        feedA(0, t + 3000);
        assertEquals(MixAudioSink.State.RENDER, sink.stateForTest());
        sink.flush();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue("the renderer is released", r.closed);
        final MixEvent ab = event("aborted");
        assertNotNull(ab);
        assertEquals("flush", ab.reason);
        assertEquals(1, delegate.flushes);

        // After the seek the stream starts again and passes through untouched.
        final int written = delegate.bytes.size();
        feed(n -> a(n + 5000), 0, 4000, OFFSET_A, 0);
        sink.playToEndOfStream();
        final float[] out = delegate.floats();
        assertEquals(4000, out.length / 2 - written / 8);
        for (int n = 0; n < 4000; n++) assertEquals(a(n + 5000), out[2 * n], 0f);
    }

    @Test
    public void flushWhileArmed_dropsTheArm() throws Exception {
        open(true);
        final FakeRenderer r = arm(20000, 100_000, 5000);
        feedA(0, 3000);
        sink.flush();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        assertEquals("aborted", events.get(events.size() - 1).type);
    }

    @Test
    public void aTakeoverInThePast_isRefused() throws Exception {
        open(true);
        feedA(0, 30000); // 625 ms in
        final FakeRenderer r = arm(20000, 100_000, 500);
        feedA(30000, 31000);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        assertEquals("late", event("aborted").reason);
    }

    @Test
    public void aRendererThatFails_endsTheMixAndTheDryStreamContinues() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final FakeRenderer r = arm(20000, 100_000, 500);
        feedA(0, t + 2000);
        r.fail = true;
        feedA(t + 2000, t + 8000);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertEquals("error", event("aborted").reason);
        sink.playToEndOfStream();
        // The renderer's own pipeline (its 87-frame limiter delay) is the only thing lost.
        assertEquals((int) (t + 8000 - L), delegate.bytes.size() / 8);
    }

    @Test
    public void slowBlocks_countAsUnderruns_andEndTheMixGently() throws Exception {
        open(true);
        // Every block looks like it took 40 ms for 1000 frames (20.8 ms of audio): far too slow.
        final long[] t0 = {0};
        sink.setClockForTest(new MixAudioSink.NanoClock() {
            boolean first = true;

            @Override
            public long nanos() {
                // Called as (start, end) pairs around each renderer block.
                t0[0] += first ? 0 : 40_000_000L;
                first = !first;
                return t0[0];
            }
        });
        final long t = takeoverIdx(500);
        final FakeRenderer r = arm(200_000, 100_000, 500);
        feedA(0, t + 40000);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        assertEquals("underrun", event("aborted").reason);
        assertTrue(((Number) event("aborted").info.get("underruns")).intValue() >= 3);
    }

    @Test
    public void aConverterBringsALowerRateToTheDeviceRate_andTheFifoStillHolds87Frames() throws Exception {
        // 24 kHz -> 48 kHz by repetition: a stand-in for the polyphase converter.
        final RateConverter.Factory dup = (src, dst) -> {
            if (src * 2 != dst) return null;
            return new RateConverter() {
                @Override
                public int maxOutputFrames(int in) {
                    return 2 * in;
                }

                @Override
                public int process(ByteBuffer in, int n, ByteBuffer out, int cap) {
                    for (int i = 0; i < n; i++) {
                        for (int k = 0; k < 2; k++) {
                            out.putFloat(8 * (2 * i + k), in.getFloat(8 * i));
                            out.putFloat(8 * (2 * i + k) + 4, in.getFloat(8 * i + 4));
                        }
                    }
                    return 2 * n;
                }

                @Override
                public int flush(ByteBuffer out, int cap) {
                    return 0;
                }

                @Override
                public int latencyInputFrames() {
                    return 0;
                }

                @Override
                public void reset() {}

                @Override
                public void close() {}
            };
        };
        sink = new MixAudioSink(delegate.sink, null, RATE, dup);
        sink.setAudioSessionId(77);
        sink.configure(format(24000, true), 0, null);
        assertEquals("the AudioTrack is configured at the device rate", RATE, delegate.configured.get(0).sampleRate);
        final ByteBuffer b = ByteBuffer.allocate(8 * 1000).order(ByteOrder.LITTLE_ENDIAN);
        for (int i = 0; i < 1000; i++) {
            b.putFloat(i / 1000f);
            b.putFloat(i / 1000f);
        }
        b.flip();
        assertTrue(sink.handleBuffer(b, 0L, 1));
        sink.playToEndOfStream();
        final float[] out = delegate.floats();
        assertEquals("1000 frames at 24 kHz are 2000 at 48 kHz", 2000, out.length / 2);
        assertEquals(0.5f, out[2 * 1000], 1e-6f);
        assertEquals(0.5f, out[2 * 1001], 1e-6f);
    }

    @Test
    public void wholeMix_inPcm16_recoversTheLagAndStaysWithinOneLsb() throws Exception {
        final float[] out = wholeMix(-300, false, false);
        assertEquals(300, ((Number) event("done").info.get("lagFrames")).intValue());
        final long t = takeoverIdx(500);
        final long mixEnd = t + 6000;
        final long resumeIdx = 200_000 + 6000;
        double worst = 0;
        for (int n = (int) mixEnd; n < out.length / 2 - L - 1; n++) {
            worst = Math.max(worst, Math.abs(out[2 * n] - bFull(resumeIdx + (n - mixEnd))));
        }
        assertTrue("within 1 LSB of 16 bit: " + worst * 32768, worst * 32768 <= 1.01);
        for (int n = 0; n < t; n++) assertEquals(Math.round(a(n) * 32768.0) / 32768f, out[2 * n], 0f);
    }

    @Test
    public void handoff_isRaisedWhenTheMixReachesTheHandoffTime() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final MixArm arm = new MixArm("A->B", "X", 500, 100, RATE, new FakeRenderer(20000, 100_000), 0); // handoff at 100 ms = 4800 frames
        assertTrue(MixControl.arm(77, arm));
        feedA(0, t + 4800 + L - 100);
        assertEquals("not yet", null, event("handoff"));
        feedA(t + 4800 + L - 100, t + 4800 + L + 1000);
        assertNotNull(event("handoff"));
    }

    @Test
    public void theStreamEndingDuringTheMix_endsItAtItsOwnLengthWithoutASplice() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final FakeRenderer r = arm(6000, 200_000, 500);
        feedA(0, t + 2500);
        sink.playToEndOfStream();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        final MixEvent done = event("done");
        assertNotNull(done);
        assertEquals(false, done.info.get("spliced"));
        assertEquals("the mix and what came before it, nothing doubled", (int) (t + 6000), delegate.bytes.size() / 8);
    }

    @Test
    public void leavingAutoMixMode_releasesTheFifoAndForwardsTheNextFormatUntouched() throws Exception {
        open(true);
        feedA(0, 5000);
        assertEquals((5000 - L) * 8, delegate.bytes.size());
        MixControl.setAutoMixMode(false);
        final Format next = format(44100, false);
        sink.configure(next, 0, null);
        assertSame("the stock path takes over untouched", next, delegate.configured.get(delegate.configured.size() - 1));
        assertEquals("nothing the pipeline held back is lost", 5000 * 8, delegate.bytes.size());
        assertFalse(MixControl.arm(77, new MixArm("x", "X", 0, 0, RATE, new FakeRenderer(10, 0), 0)));
    }

    @Test
    public void aStreamBoundaryWhileArmed_dropsTheArm() throws Exception {
        open(true);
        final FakeRenderer r = arm(20000, 100_000, 5000);
        feedA(0, 3000);
        assertEquals(MixAudioSink.State.ARMED, sink.stateForTest());
        sink.setOutputStreamOffsetUs(OFFSET_B);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        assertEquals("stream-changed", event("aborted").reason);
    }

    @Test
    public void theOffsetAnnouncedBeforeTheFirstConfiguration_isRemembered() throws Exception {
        sink = new MixAudioSink(delegate.sink, null, RATE, null);
        sink.setAudioSessionId(77);
        sink.setOutputStreamOffsetUs(OFFSET_A); // ExoPlayer may say this before it configures
        sink.configure(format(RATE, true), 0, null);
        final long t = takeoverIdx(500);
        arm(20000, 100_000, 500);
        floatPcm = true;
        feedA(0, t + 100);
        assertEquals("the media time is PTS minus that offset, so the takeover is found", MixAudioSink.State.RENDER, sink.stateForTest());
    }

    // ---- two mixes in a row: the second song is the player's clip of B ---------------------------

    /** Where the clip of B starts in B's file: ExoPlayer's period time for it is the FILE's, not 0. */
    private static final long CLIP_START_US = 16_014_000L;

    /**
     * A whole first mix, then the player's copy of B as ExoPlayer delivers a clipped item: its
     * buffers carry the stream offset plus B's own file time (clip start included), so the sink's
     * media clock for it is B's file clock, which is the song's clock.
     */
    private void firstMixThenClippedB() throws Exception {
        firstMixThenClippedB(false);
    }

    /**
     * @param aEndsEarly the outgoing song ends before the renderer is done (the real-time shape of a
     *     mix over a song's last seconds): ExoPlayer announces the next item while the end of the mix is
     *     still being written, so the delegate's re-sync request comes well before the jump it is for.
     */
    private void firstMixThenClippedB(boolean aEndsEarly) throws Exception {
        open(true);
        final long takeoverMs = 500;
        final long t = takeoverIdx(takeoverMs);
        final int m = 6000;
        final long cueIdx = 200_000;
        final FakeRenderer r = arm(m, cueIdx, takeoverMs);
        final long resumeIdx = cueIdx + m;
        feedA(0, aEndsEarly ? t + 2500 : t + L + m + 4096 + 1536 + 4000);
        sink.setOutputStreamOffsetUs(OFFSET_B);
        sink.handleDiscontinuity();
        feed(k -> bFull(resumeIdx + k), 0, 12000, OFFSET_B + CLIP_START_US, 0);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue(r.closed);
        assertNotNull(event("done"));
        events.clear();
    }

    private FakeRenderer armSecond(long takeoverMs) {
        final FakeRenderer r = new FakeRenderer(6000, 300_000);
        assertTrue("arm accepted", MixControl.arm(77, new MixArm("B->C", "X", takeoverMs, 100, RATE, r, 0)));
        return r;
    }

    private MixEvent eventOf(String type, String id) {
        for (MixEvent e : events) if (e.type.equals(type) && id.equals(e.id)) return e;
        return null;
    }

    /**
     * A whole mix, then B as a clip whose file can only be read from {@code prerollFrames} before the
     * clip's start (the seek points of a WebM file are up to 10 s apart): those frames come first, on
     * B's own clock, and must not be heard.
     */
    private float[] mixThenBWithPreroll(long resumeIdx, long prerollFrames) throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final int m = 6000;
        final FakeRenderer r = new FakeRenderer(m, resumeIdx - m);
        assertTrue(MixControl.arm(77, new MixArm("A->B", "F", 500, 100, RATE, r, resumeIdx * 1000.0 / RATE)));
        feedA(0, t + L + m + 4096 + 1536 + 4000);
        sink.setOutputStreamOffsetUs(OFFSET_B);
        sink.handleDiscontinuity();
        feed(k -> bFull(k), resumeIdx - prerollFrames, resumeIdx + 12000, OFFSET_B, 0);
        sink.playToEndOfStream();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertEquals(true, event("done").info.get("spliced"));
        final float[] out = delegate.floats();
        assertEquals("A, the mix and B once: nothing twice, nothing missing", t + m + 12000, out.length / 2);
        return out;
    }

    @Test
    public void whatAClipHasBeforeItsStart_isNotHeard() throws Exception {
        // The run that was recorded: the mix left off at 25.086 s and the file was read from 20 s.
        final long resumeIdx = 25_086L * 48;
        checkContinuousB(mixThenBWithPreroll(resumeIdx, 5_086L * 48), 6000, resumeIdx - 6000);
        assertEquals(0, ((Number) event("done").info.get("lagFrames")).intValue());
    }

    @Test
    public void aClipReadFromTheVeryStartOfTheFile_isNotHeardTwice() throws Exception {
        final long resumeIdx = 480_000;
        checkContinuousB(mixThenBWithPreroll(resumeIdx, resumeIdx), 6000, resumeIdx - 6000);
    }

    @Test
    public void aBufferAcrossTheClipsStart_isCutAtTheFrame() throws Exception {
        final long resumeIdx = 480_000;
        checkContinuousB(mixThenBWithPreroll(resumeIdx, 1337), 6000, resumeIdx - 6000);
    }

    @Test
    public void aMixGivenUpWhileThePrerollComesIn_stillStartsTheClipAtItsStart() throws Exception {
        open(true);
        final long t = takeoverIdx(500);
        final long resumeIdx = 480_000;
        final FakeRenderer r = new FakeRenderer(6000, resumeIdx - 6000);
        assertTrue(MixControl.arm(77, new MixArm("A->B", "F", 500, 100, RATE, r, resumeIdx * 1000.0 / RATE)));
        feedA(0, t + L + 6000 + 4096 + 1536 + 4000);
        sink.setOutputStreamOffsetUs(OFFSET_B);
        sink.handleDiscontinuity();
        feed(k -> bFull(k), resumeIdx - 48_000, resumeIdx - 24_000, OFFSET_B, 0);
        MixControl.abort(77, "user");
        final int before = delegate.bytes.size() / 8;
        feed(k -> bFull(k), resumeIdx - 24_000, resumeIdx + 12_000, OFFSET_B, 0);
        sink.playToEndOfStream();
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertTrue("no more than the clip itself follows", delegate.bytes.size() / 8 - before <= 12_000 + L);
        final float[] out = delegate.floats();
        assertEquals("and it ends on the clip's last frame", bFull(resumeIdx + 11_999), out[out.length - 1], 1e-6);
    }

    @Test
    public void packetsBeforeTheClipsStart_needNoDecoding_andOnlyThose() throws Exception {
        open(true);
        final long resumeUs = 25_086_000;
        assertFalse("nothing is armed", sink.isBeforeResume(OFFSET_B + 20_000_000, OFFSET_B));
        assertTrue(MixControl.arm(77, new MixArm("A->B", "F", 500, 100, RATE, new FakeRenderer(6000, 0), resumeUs / 1000.0)));
        feedA(0, takeoverIdx(500) + 100);
        assertFalse("the outgoing song is not the clip", sink.isBeforeResume(OFFSET_A + 600_000, OFFSET_A));
        assertTrue(sink.isBeforeResume(OFFSET_B + 20_000_000, OFFSET_B));
        assertFalse("the decoder gets a run-up", sink.isBeforeResume(OFFSET_B + resumeUs - 80_000, OFFSET_B));
        assertFalse(sink.isBeforeResume(OFFSET_B + resumeUs, OFFSET_B));
        final long offsetC = OFFSET_B + 60_000_000;
        assertFalse("the song after the clip is read from its start", sink.isBeforeResume(offsetC, offsetC));
        assertTrue("and the clip is still the clip", sink.isBeforeResume(OFFSET_B + 20_000_000, OFFSET_B));
    }

    @Test
    public void aSecondMixOnAClippedStream_takesOverAtTheSongsOwnClock() throws Exception {
        firstMixThenClippedB();
        // The song's clock: the clip starts at 16.014 s of B, and the next takeover is 1 s later.
        final long takeoverMs = CLIP_START_US / 1000 + 1000;
        armSecond(takeoverMs);
        feed(k -> bFull(400_000 + k), 12000, 47000, OFFSET_B + CLIP_START_US, 0);
        assertEquals("not yet: 47000 frames in the clip is 0.98 s", MixAudioSink.State.ARMED, sink.stateForTest());
        feed(k -> bFull(400_000 + k), 47000, 49000, OFFSET_B + CLIP_START_US, 0);
        assertEquals("the takeover frame, 48000 frames into the clip, is found", MixAudioSink.State.RENDER, sink.stateForTest());
        assertNotNull(eventOf("started", "B->C"));
        assertEquals("a mix refused for lateness never happened", null, eventOf("aborted", "B->C"));
    }

    @Test
    public void aTakeoverShiftedByTheClipStart_isRefusedAsLate_andLogsItsOwnFrame() throws Exception {
        firstMixThenClippedB();
        // What the app used to send: the song's takeover minus the clip start. On the file clock that is
        // 15 s in the past.
        armSecond(1000);
        feed(k -> bFull(400_000 + k), 12000, 13000, OFFSET_B + CLIP_START_US, 0);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        final MixEvent late = eventOf("aborted", "B->C");
        assertNotNull(late);
        assertEquals("late", late.reason);
        final long frame = ((Number) late.info.get("takeoverFrame")).longValue();
        assertTrue("its own takeover frame (" + frame + "), 15 s before the stream's start", frame < 0);
    }

    // ---- the delegate must never see a timestamp that does not follow its own frames ---------------

    @Test
    public void theSpliceMovesTheTimeline_andTheDelegateIsToldAtThatMoment() throws Exception {
        // The outgoing song ends while the end of the mix is still being written. ExoPlayer announces
        // the next item then: the sink forwards that at once, the delegate re-syncs on the very next
        // buffer (the mix's own, which is consistent) and the real jump, B's first timestamp at the
        // splice, reaches DefaultAudioSink as an UnexpectedDiscontinuityException (device run 2, T1).
        firstMixThenClippedB(true);
        assertEquals("no discontinuity error at the splice", 0, delegate.discontinuityErrors);
        assertTrue("the jump was announced and the delegate re-synced on it", delegate.resyncs >= 2);
    }

    @Test
    public void aStreamWithNoJump_isNeverAnnounced() throws Exception {
        open(true);
        feedA(0, 30000);
        sink.playToEndOfStream();
        assertEquals(0, delegate.discontinuityErrors);
        assertEquals("only the first buffer sets the clock, and that is not a re-sync", 0, delegate.resyncs);
    }

    /** 44.1 kHz in, 48 kHz out by linear interpolation (the shape of the native converter, not its quality). */
    private static RateConverter.Factory linearConverter() {
        return (src, dst) -> new RateConverter() {
            private final double step = (double) src / dst; // input frames per output frame
            private double pos = 0; // next output position, in input frames from the last block's first frame
            private float prevL, prevR;
            private boolean havePrev;

            @Override
            public int maxOutputFrames(int in) {
                return (int) Math.ceil(in * (double) dst / src) + 4;
            }

            @Override
            public int process(ByteBuffer in, int n, ByteBuffer out, int cap) {
                int o = 0;
                for (int i = 0; i < n; i++) {
                    final float l = in.getFloat(8 * i);
                    final float r = in.getFloat(8 * i + 4);
                    if (!havePrev) {
                        prevL = l;
                        prevR = r;
                        havePrev = true;
                    }
                    // Output positions in [i - 1, i) lie between the previous input frame and this one.
                    while (pos < i && o < cap) {
                        final double f = pos - (i - 1);
                        out.putFloat(8 * o, (float) (prevL + (l - prevL) * f));
                        out.putFloat(8 * o + 4, (float) (prevR + (r - prevR) * f));
                        o++;
                        pos += step;
                    }
                    prevL = l;
                    prevR = r;
                }
                pos -= n; // the next block's frame 0 is this one's frame n
                return o;
            }

            @Override
            public int flush(ByteBuffer out, int cap) {
                return 0;
            }

            @Override
            public int latencyInputFrames() {
                return 0;
            }

            @Override
            public void reset() {
                pos = 0;
                havePrev = false;
            }

            @Override
            public void close() {}
        };
    }

    @Test
    public void fiveMinutesAt44100ThroughThe48kPipeline_neverDriftFromTheDelegatesExpectedPts() throws Exception {
        delegate.keepBytes = false;
        sink = new MixAudioSink(delegate.sink, null, RATE, linearConverter());
        sink.setAudioSessionId(77);
        sink.configure(format(44100, true), 0, null);
        sink.setOutputStreamOffsetUs(OFFSET_A);
        floatPcm = true;
        final int chunk = 4096;
        final long total = 300L * 44100;
        final ByteBuffer b = ByteBuffer.allocate(chunk * 8).order(ByteOrder.LITTLE_ENDIAN);
        for (long s = 0; s < total; s += chunk) {
            final int n = (int) Math.min(chunk, total - s);
            b.clear();
            for (int i = 0; i < n; i++) {
                final float v = (float) (0.3 * Math.sin(2 * Math.PI * 440.0 * (s + i) / 44100));
                b.putFloat(v);
                b.putFloat(v);
            }
            b.flip();
            assertTrue(sink.handleBuffer(b, OFFSET_A + s * 1_000_000L / 44100, 1));
        }
        sink.playToEndOfStream();
        assertEquals(0, delegate.discontinuityErrors);
        assertTrue("the converter wrote about 5 minutes at 48 kHz: " + delegate.submittedFrames,
                Math.abs(delegate.submittedFrames - 300L * RATE) < 4096);
        final long oneBufferUs = chunk * 1_000_000L / 44100;
        assertTrue("the delegate's expected timestamp stayed within one buffer of the stream's: "
                + delegate.worstDriftUs + " us", delegate.worstDriftUs <= oneBufferUs);
    }
}
