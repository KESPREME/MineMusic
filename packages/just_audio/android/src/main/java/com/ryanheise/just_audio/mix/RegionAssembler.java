package com.ryanheise.just_audio.mix;

import androidx.annotation.Nullable;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;

/**
 * Turns the decoder's output buffers into the incoming region the renderer mixes: interleaved
 * stereo float32 at the sink's output rate, frame 0 at the cue, no longer than needed. The pure
 * half of {@link RegionDecoder} (MediaCodec does not run in a JVM test, this does).
 *
 * <p>The decoder is started a little before the cue (codecs need a frame or two of history), so
 * everything runs through the converter and the frames before the cue are dropped from its
 * <em>output</em>: the cue is cut to the output sample, and the converter never sees a cold start
 * at the cue itself. The cue is located from the first buffer's timestamp and then by counting
 * frames, so a decoder whose later timestamps wobble by a frame cannot move it.
 */
final class RegionAssembler {
    private static final int CHUNK = 4096;

    private final int srcRate;
    private final int outRate;
    private final int channels;
    private final boolean floatPcm;
    private final long cueUs;
    private final int targetFrames;
    @Nullable private final RateConverter conv;

    private final ByteBuffer region;
    private final FloatBuffer regionF;
    private int frames;

    private final float[] stereo = new float[2 * CHUNK];
    private final short[] pcm16 = new short[2 * CHUNK];
    private final float[] monoF = new float[CHUNK];
    private ByteBuffer convIn;
    private ByteBuffer convOut;
    private FloatBuffer convInF;
    private FloatBuffer convOutF;
    private float[] outTmp;

    private boolean started;
    private long outSkip;

    /**
     * @param srcRate the decoder's output rate
     * @param outRate the rate of the region (the sink's output rate)
     * @param channels 1 or 2
     * @param conv converts srcRate to outRate; null when they are equal
     * @param targetFrames output frames wanted (the region is never longer)
     */
    RegionAssembler(int srcRate, int outRate, int channels, boolean floatPcm, long cueUs, int targetFrames,
                    @Nullable RateConverter conv) {
        if (channels < 1 || channels > 2) throw new IllegalArgumentException("channels: " + channels);
        if ((conv == null) != (srcRate == outRate)) throw new IllegalArgumentException("converter and rates disagree");
        this.srcRate = srcRate;
        this.outRate = outRate;
        this.channels = channels;
        this.floatPcm = floatPcm;
        this.cueUs = cueUs;
        this.targetFrames = targetFrames;
        this.conv = conv;
        this.region = ByteBuffer.allocateDirect(8 * Math.max(1, targetFrames)).order(ByteOrder.nativeOrder());
        this.regionF = region.asFloatBuffer();
        if (conv != null) {
            convIn = ByteBuffer.allocateDirect(8 * CHUNK).order(ByteOrder.nativeOrder());
            convInF = convIn.asFloatBuffer();
            final int cap = Math.max(conv.maxOutputFrames(CHUNK), conv.maxOutputFrames(conv.latencyInputFrames())) + 16;
            convOut = ByteBuffer.allocateDirect(8 * cap).order(ByteOrder.nativeOrder());
            convOutF = convOut.asFloatBuffer();
            outTmp = new float[2 * cap];
        }
    }

    /** Whether the region has all the frames it wanted. */
    boolean full() {
        return frames >= targetFrames;
    }

    int frames() {
        return frames;
    }

    /** The region: the native side reads its raw memory from the start. */
    ByteBuffer buffer() {
        return region;
    }

    /**
     * Takes one decoder output buffer: {@code bytes} bytes of little-endian PCM at {@code offset}
     * whose first frame is at {@code ptsUs}.
     */
    void offer(ByteBuffer pcm, int offset, int bytes, long ptsUs) {
        if (full()) return;
        final int frameBytes = (floatPcm ? 4 : 2) * channels;
        final int totalFrames = bytes / frameBytes;
        if (!started) {
            started = true;
            final double delta = (cueUs - ptsUs) * outRate / 1_000_000.0;
            if (delta >= 0) {
                outSkip = Math.round(delta);
            } else {
                // The decoder starts after the cue: the region begins with the silence it missed.
                final int lead = (int) Math.min(targetFrames, Math.round(-delta));
                frames += lead; // the region's memory is zeroed
            }
        }
        final ByteBuffer src = pcm.duplicate().order(ByteOrder.LITTLE_ENDIAN);
        int done = 0;
        while (done < totalFrames && !full()) {
            final int n = Math.min(CHUNK, totalFrames - done);
            toStereo(src, offset + done * frameBytes, n);
            push(n);
            done += n;
        }
    }

    /** Copied out of the buffer in one go: read sample by sample, each one is a call. */
    private void toStereo(ByteBuffer src, int at, int n) {
        src.position(at);
        final int samples = n * channels;
        if (floatPcm) {
            final FloatBuffer in = src.slice().order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer();
            if (channels == 2) {
                in.get(stereo, 0, samples);
                return;
            }
            in.get(monoF, 0, samples);
            for (int i = 0; i < n; i++) stereo[2 * i] = stereo[2 * i + 1] = monoF[i];
            return;
        }
        src.slice().order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(pcm16, 0, samples);
        if (channels == 2) {
            for (int i = 0; i < samples; i++) stereo[i] = pcm16[i] / 32768f;
        } else {
            for (int i = 0; i < n; i++) stereo[2 * i] = stereo[2 * i + 1] = pcm16[i] / 32768f;
        }
    }

    private void push(int n) {
        if (conv == null) {
            append(stereo, n);
            return;
        }
        convInF.clear();
        convInF.put(stereo, 0, 2 * n);
        final int out = conv.process(convIn, n, convOut, convOut.capacity() / 8);
        if (out < 0) throw new IllegalStateException("converter failed: " + out);
        takeConverted(out);
    }

    private void takeConverted(int out) {
        if (out <= 0) return;
        convOutF.clear();
        convOutF.get(outTmp, 0, 2 * out);
        append(outTmp, out);
    }

    /** Output-domain frames: those before the cue are dropped, the rest fill the region. */
    private void append(float[] x, int n) {
        int from = 0;
        if (outSkip > 0) {
            final int drop = (int) Math.min(outSkip, n);
            outSkip -= drop;
            from = drop;
        }
        final int take = Math.min(n - from, targetFrames - frames);
        if (take <= 0) return;
        regionF.position(2 * frames);
        regionF.put(x, 2 * from, 2 * take);
        frames += take;
    }

    /** The decoder is done: whatever the converter still holds belongs to the region. */
    void finish() {
        if (conv == null || full()) return;
        final int out = conv.flush(convOut, convOut.capacity() / 8);
        takeConverted(out);
    }

    /** Frames of source audio a region of {@code outFrames} needs, with the converter's lookahead. */
    static int sourceFramesFor(int outFrames, int srcRate, int outRate) {
        return (int) Math.ceil(outFrames * (double) srcRate / outRate) + 256;
    }
}
