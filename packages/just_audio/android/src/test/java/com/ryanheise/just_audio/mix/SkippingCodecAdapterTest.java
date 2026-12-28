package com.ryanheise.just_audio.mix;

import static org.junit.Assert.assertEquals;

import android.media.MediaCodec;
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter;
import java.lang.reflect.Proxy;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import org.junit.Test;

/** The outgoing song's packets after its mix are not decoded, except the last one. */
public class SkippingCodecAdapterTest {
    private static final long A = 1000;
    private static final long B = 2000;

    /** A codec with three input buffers it never gives back by itself. */
    private final ArrayDeque<Integer> codecFree = new ArrayDeque<>(Arrays.asList(0, 1, 2));
    private final List<Long> decoded = new ArrayList<>();
    private int flushes;
    private long skipping = SkippingCodecAdapter.Policy.KEEP;

    private final MediaCodecAdapter codec = (MediaCodecAdapter) Proxy.newProxyInstance(
            MediaCodecAdapter.class.getClassLoader(), new Class<?>[] {MediaCodecAdapter.class}, (proxy, m, args) -> {
                switch (m.getName()) {
                    case "dequeueInputBufferIndex":
                        return codecFree.isEmpty() ? -1 : codecFree.poll();
                    case "queueInputBuffer":
                        decoded.add((Long) args[3]);
                        codecFree.add((Integer) args[0]);
                        return null;
                    case "flush":
                        flushes++;
                        codecFree.clear();
                        codecFree.addAll(Arrays.asList(0, 1, 2));
                        return null;
                    default:
                        return m.getReturnType() == boolean.class ? false : null;
                }
            });
    private final SkippingCodecAdapter adapter = new SkippingCodecAdapter(codec, timeUs -> skipping);

    private void feed(long timeUs) {
        final int index = adapter.dequeueInputBufferIndex();
        if (index < 0) throw new AssertionError("no input buffer for " + timeUs);
        adapter.queueInputBuffer(index, 0, 10, timeUs, 0);
    }

    @Test
    public void nothingToSkipIsPassedThrough() {
        for (long t = 1; t <= 5; t++) feed(t);
        assertEquals(Arrays.asList(1L, 2L, 3L, 4L, 5L), decoded);
    }

    @Test
    public void aSkippedTailCostsOnePacketAndNoBuffers() {
        feed(1);
        skipping = A;
        for (long t = 2; t <= 600; t++) feed(t);
        assertEquals("nothing of the tail is decoded yet", Collections.singletonList(1L), decoded);
        skipping = SkippingCodecAdapter.Policy.KEEP;
        feed(1000);
        feed(1001);
        assertEquals("its last packet marks the end of the song", Arrays.asList(1L, 600L, 1000L, 1001L), decoded);
        for (int i = 0; i < 3; i++) {
            if (adapter.dequeueInputBufferIndex() < 0) throw new AssertionError("an input buffer was lost");
        }
    }

    @Test
    public void theEndOfTheStreamComesAfterTheLastPacket() {
        skipping = A;
        feed(1);
        feed(2);
        adapter.queueInputBuffer(adapter.dequeueInputBufferIndex(), 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
        assertEquals(Arrays.asList(2L, 0L), decoded);
    }

    @Test
    public void eachStreamKeepsItsOwnLastPacket() {
        skipping = A;
        feed(1);
        feed(2);
        skipping = B;
        feed(3);
        feed(4);
        skipping = SkippingCodecAdapter.Policy.KEEP;
        feed(5);
        assertEquals(Arrays.asList(2L, 4L, 5L), decoded);
    }

    @Test
    public void aFlushForgetsWhatWasHeld() {
        skipping = A;
        feed(1);
        feed(2);
        adapter.flush();
        skipping = SkippingCodecAdapter.Policy.KEEP;
        feed(9);
        feed(10);
        feed(11);
        assertEquals(1, flushes);
        assertEquals("a buffer of before the flush is not the caller's any more", Arrays.asList(9L, 10L, 11L), decoded);
    }
}
