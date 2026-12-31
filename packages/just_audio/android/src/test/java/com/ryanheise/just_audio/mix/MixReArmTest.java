package com.ryanheise.just_audio.mix;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.exoplayer.audio.AudioSink;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;

/**
 * AM4-A step 1: a mix armed again right after an abandoned one (a seek during the arm, then the
 * engine arms again 15 ms later) must not be refused as {@code no-sink}.
 *
 * <p>The cause (device run 3, MixChannel.java:88): {@link MixControl#abort} only leaves a request.
 * The playback thread applies it at its next call (handleBuffer, flush, playToEndOfStream), so
 * until then the sink is still ARMED (or, after a {@code reset()}, has no pipeline until the next
 * {@code configure}), and {@link MixControl#armInfo} reads "cannot take a mix now" - which the
 * channel reported as {@code no-sink}, a refusal that sent the pair to the legacy engine.
 */
public class MixReArmTest {
    private static final int RATE = 48000;
    private static final int L = 87;
    private static final int SESSION = 91;
    private static final long OFFSET = 1_000_000_000_000L;

    /** An "AudioTrack" that takes everything. */
    private final AudioSink delegate = (AudioSink) Proxy.newProxyInstance(
            AudioSink.class.getClassLoader(), new Class<?>[] {AudioSink.class}, (proxy, m, args) -> {
                if (m.getName().equals("handleBuffer")) {
                    final ByteBuffer b = (ByteBuffer) args[0];
                    b.position(b.limit());
                    return true;
                }
                final Class<?> r = m.getReturnType();
                if (r == boolean.class) return false;
                if (r == int.class) return 0;
                if (r == long.class) return 0L;
                return null;
            });

    private MixAudioSink sink;
    private final List<MixEvent> events = new ArrayList<>();

    private static final class Renderer implements MixRenderer {
        boolean closed;

        @Override
        public int latencyFrames() {
            return L;
        }

        @Override
        public int mixFrames() {
            return 6000;
        }

        @Override
        public boolean process(ByteBuffer a, ByteBuffer out, int frames) {
            for (int i = 0; i < 2 * frames; i++) out.putFloat(4 * i, 0f);
            return true;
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

    private Format format() {
        return new Format.Builder()
                .setSampleMimeType(MimeTypes.AUDIO_RAW)
                .setSampleRate(RATE)
                .setChannelCount(2)
                .setPcmEncoding(C.ENCODING_PCM_FLOAT)
                .build();
    }

    @Before
    public void setUp() throws Exception {
        MixControl.setAutoMixMode(true);
        MixControl.setDump(false);
        MixControl.setEventListener(events::add);
        sink = new MixAudioSink(delegate, null, RATE, null);
        sink.setAudioSessionId(SESSION);
        sink.configure(format(), 0, null);
        sink.setOutputStreamOffsetUs(OFFSET);
    }

    @After
    public void tearDown() {
        MixControl.setAutoMixMode(false);
        MixControl.setEventListener(null);
        sink.release();
    }

    /** The playback thread's next call: a buffer of the song that is playing. */
    private void feed(long fromFrame, int frames) throws Exception {
        final ByteBuffer b = ByteBuffer.allocate(frames * 8).order(ByteOrder.LITTLE_ENDIAN);
        for (int i = 0; i < frames; i++) {
            b.putFloat(0.1f);
            b.putFloat(0.1f);
        }
        b.flip();
        sink.handleBuffer(b, OFFSET + fromFrame * 1_000_000L / RATE, 1);
    }

    private void armAt500ms() throws Exception {
        final Renderer r = new Renderer();
        assertTrue(MixControl.arm(SESSION, new MixArm("A->B", "X", 500, 100, RATE, r, 0)));
        feed(0, 1000); // the playback thread takes the arm
        assertEquals(MixAudioSink.State.ARMED, sink.stateForTest());
    }

    /** Runs [playback] on another thread after [delayMs]: the playback thread of the sink. */
    private Thread playbackAfter(long delayMs, ThrowingRunnable playback, AtomicReference<Throwable> failure) {
        final Thread t = new Thread(() -> {
            try {
                Thread.sleep(delayMs);
                playback.run();
            } catch (Throwable e) {
                failure.set(e);
            }
        }, "test-playback");
        t.start();
        return t;
    }

    private interface ThrowingRunnable {
        void run() throws Exception;
    }

    @Test
    public void anAbortIsOnlyARequest_theSinkIsStillArmedUntilThePlaybackThreadSeesIt() throws Exception {
        armAt500ms();
        MixControl.abort(SESSION, "bail");
        assertEquals("nothing has run on the playback thread yet", MixAudioSink.State.ARMED, sink.stateForTest());
        assertNull("so a mix cannot be armed now: this was reported as no-sink", MixControl.armInfo(SESSION));
        feed(1000, 1000);
        assertEquals(MixAudioSink.State.PASS, sink.stateForTest());
        assertNotNull(MixControl.armInfo(SESSION));
        assertEquals("aborted", events.get(events.size() - 1).type);
    }

    @Test
    public void aReArmWaitsForTheAbortToBeApplied() throws Exception {
        armAt500ms();
        MixControl.abort(SESSION, "bail");
        final AtomicReference<Throwable> failure = new AtomicReference<>();
        final Thread playback = playbackAfter(80, () -> feed(1000, 1000), failure);

        final long t0 = System.nanoTime();
        final MixAudioSink.ArmInfo info = MixControl.awaitArmInfo(SESSION, 500);
        final long waitedMs = (System.nanoTime() - t0) / 1_000_000L;
        playback.join();
        assertNull(String.valueOf(failure.get()), failure.get());

        assertNotNull("the sink went back to PASS within the bound: no 'no-sink'", info);
        assertEquals(RATE, info.sampleRate);
        assertEquals(L, info.latencyFrames);
        assertTrue("it waited for the playback thread: " + waitedMs + " ms", waitedMs >= 50);
        assertTrue("and no longer than that: " + waitedMs + " ms", waitedMs < 450);
    }

    @Test
    public void aReArmWaitsForTheStreamToBeConfiguredAgainAfterAReset() throws Exception {
        sink.reset(); // ExoPlayer resets the sink while it moves to another item
        assertNull(MixControl.armInfo(SESSION));
        final AtomicReference<Throwable> failure = new AtomicReference<>();
        final Thread playback = playbackAfter(80, () -> {
            sink.configure(format(), 0, null);
            sink.setOutputStreamOffsetUs(OFFSET);
        }, failure);

        final MixAudioSink.ArmInfo info = MixControl.awaitArmInfo(SESSION, 500);
        playback.join();
        assertNull(String.valueOf(failure.get()), failure.get());
        assertNotNull(info);
    }

    @Test
    public void aSinkThatDoesNotComeBackWithinTheBoundIsRefusedAsResetting_notAsNoSink() throws Exception {
        armAt500ms();
        MixControl.abort(SESSION, "bail"); // and the playback thread never gets to it (paused, stalled)
        final long t0 = System.nanoTime();
        assertNull(MixControl.awaitArmInfo(SESSION, 120));
        final long waitedMs = (System.nanoTime() - t0) / 1_000_000L;
        assertTrue("it waited the whole bound: " + waitedMs + " ms", waitedMs >= 110);
        assertTrue("a sink exists, so the refusal is not 'no-sink'", MixControl.hasSink(SESSION));
        assertFalse(MixControl.hasSink(SESSION + 1));
    }

    @Test
    public void noSinkAtAll_isStillNoSink_andDoesNotWait() {
        final long t0 = System.nanoTime();
        assertNull(MixControl.awaitArmInfo(SESSION + 1, 500));
        assertTrue((System.nanoTime() - t0) / 1_000_000L < 100);
    }

    @Test
    public void aSinkReadyAtOnce_isNotDelayed() {
        final long t0 = System.nanoTime();
        assertNotNull(MixControl.awaitArmInfo(SESSION, 500));
        assertTrue((System.nanoTime() - t0) / 1_000_000L < 100);
    }
}
