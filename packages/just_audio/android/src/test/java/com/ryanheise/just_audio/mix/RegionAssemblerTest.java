package com.ryanheise.just_audio.mix;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import org.junit.Test;

/** The incoming region: cut at the cue to the sample, stereo, the right length, any input encoding. */
public class RegionAssemblerTest {
    private static final int RATE = 48000;

    /** Source sample i of the test song: a ramp that identifies the frame. */
    private static float src(long i) {
        return (float) (((i * 7) % 20011) / 20011.0 - 0.5);
    }

    private static ByteBuffer pcm(long from, int frames, int channels, boolean floatPcm) {
        final ByteBuffer b = ByteBuffer.allocateDirect(frames * channels * (floatPcm ? 4 : 2)).order(ByteOrder.LITTLE_ENDIAN);
        for (int i = 0; i < frames; i++) {
            for (int c = 0; c < channels; c++) {
                final float v = c == 0 ? src(from + i) : -src(from + i);
                if (floatPcm) b.putFloat(v);
                else b.putShort((short) Math.round(v * 32768f));
            }
        }
        b.flip();
        return b;
    }

    private static float[] read(RegionAssembler a) {
        final float[] out = new float[2 * a.frames()];
        a.buffer().order(ByteOrder.nativeOrder()).asFloatBuffer().get(out);
        return out;
    }

    @Test
    public void theCueIsCutToTheSample_afterTheDecodersPreRoll() {
        // The decoder starts 100 ms (4800 frames) before the cue and hands over 1000-frame buffers.
        final long cueUs = 2_000_000; // frame 96000
        final long startFrame = 96000 - 4800;
        final RegionAssembler a = new RegionAssembler(RATE, RATE, 2, true, cueUs, 20000, null);
        long f = startFrame;
        while (!a.full()) {
            a.offer(pcm(f, 1000, 2, true), 0, 8000, f * 1_000_000L / RATE);
            f += 1000;
        }
        assertEquals(20000, a.frames());
        final float[] r = read(a);
        for (int i = 0; i < 20000; i++) {
            assertEquals("frame " + i, src(96000 + i), r[2 * i], 0f);
            assertEquals(-src(96000 + i), r[2 * i + 1], 0f);
        }
    }

    @Test
    public void aCueInTheMiddleOfABuffer_isCutInsideIt() {
        final long cueUs = 1_000_000; // frame 48000, buffers of 4096 from frame 40000
        final RegionAssembler a = new RegionAssembler(RATE, RATE, 2, true, cueUs, 3000, null);
        long f = 40000;
        while (!a.full()) {
            a.offer(pcm(f, 4096, 2, true), 0, 4096 * 8, f * 1_000_000L / RATE);
            f += 4096;
        }
        final float[] r = read(a);
        assertEquals(src(48000), r[0], 0f);
        assertEquals(src(48000 + 2999), r[2 * 2999], 0f);
    }

    @Test
    public void monoBecomesStereo_andPcm16IsExactToTheBit() {
        final RegionAssembler a = new RegionAssembler(RATE, RATE, 1, false, 0, 2000, null);
        a.offer(pcm(0, 2500, 1, false), 0, 2500 * 2, 0);
        assertEquals(2000, a.frames());
        final float[] r = read(a);
        for (int i = 0; i < 2000; i++) {
            final float want = Math.round(src(i) * 32768f) / 32768f;
            assertEquals(want, r[2 * i], 0f);
            assertEquals(want, r[2 * i + 1], 0f);
        }
    }

    @Test
    public void aDecoderThatStartsAfterTheCue_leavesSilenceAtTheStart() {
        final RegionAssembler a = new RegionAssembler(RATE, RATE, 2, true, 1_000_000, 1000, null);
        // Starts 5 ms (240 frames) late.
        a.offer(pcm(50000, 2000, 2, true), 0, 2000 * 8, 1_005_000);
        final float[] r = read(a);
        for (int i = 0; i < 240; i++) assertEquals(0f, r[2 * i], 0f);
        assertEquals(src(50000), r[2 * 240], 0f);
    }

    @Test
    public void aShortSong_givesAShortRegion() {
        final RegionAssembler a = new RegionAssembler(RATE, RATE, 2, true, 0, 10000, null);
        a.offer(pcm(0, 3000, 2, true), 0, 3000 * 8, 0);
        a.finish();
        assertEquals(3000, a.frames());
        assertTrue(!a.full());
    }

    @Test
    public void aConverterIsCutAtTheCueInTheOutputDomain() {
        // 24 kHz -> 48 kHz by repetition. The cue is frame 12000 of the source (0.5 s): output frame 24000.
        final RateConverter dup = new RateConverter() {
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
        final RegionAssembler a = new RegionAssembler(24000, 48000, 2, true, 500_000, 6000, dup);
        long f = 12000 - 2400; // 100 ms of pre-roll
        while (!a.full()) {
            a.offer(pcm(f, 1000, 2, true), 0, 8000, f * 1_000_000L / 24000);
            f += 1000;
        }
        assertEquals(6000, a.frames());
        final float[] r = read(a);
        assertEquals(src(12000), r[0], 0f);
        assertEquals(src(12000), r[2], 0f);
        assertEquals(src(12001), r[4], 0f);
        assertEquals(src(12000 + 2999), r[2 * 5999], 0f);
    }

    @Test
    public void theNativeConverterIsNullWithoutTheLibrary() {
        // In a JVM test libminemix is not loaded: the factory says so instead of throwing.
        assertNull(RateConverter.NATIVE.create(44100, 48000));
    }
}
