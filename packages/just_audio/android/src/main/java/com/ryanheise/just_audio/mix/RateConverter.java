package com.ryanheise.just_audio.mix;

import java.nio.ByteBuffer;

/**
 * A streaming stereo sample-rate converter. Audio crosses as direct float32 stereo
 * {@link ByteBuffer}s in native byte order (see {@link MixNative}). The production
 * implementation is the polyphase Kaiser-sinc converter in libminemix; tests plug in fakes.
 */
public interface RateConverter {
    /** The most frames {@link #process} can write for {@code inFrames} input frames. */
    int maxOutputFrames(int inFrames);

    /** Pushes {@code inFrames} frames from position 0 of {@code in}; writes what is ready to {@code out}. */
    int process(ByteBuffer in, int inFrames, ByteBuffer out, int outCapFrames);

    /** Pushes silence so everything pushed so far is written; returns the frames written. */
    int flush(ByteBuffer out, int outCapFrames);

    /** Frames of lookahead the converter needs (the output lags the input by this much). */
    int latencyInputFrames();

    /** Forgets the stream: the next input is the start of a signal. */
    void reset();

    void close();

    /** Makes converters; {@code create} returns null when none can be made for the pair. */
    interface Factory {
        RateConverter create(int srcRate, int dstRate);
    }

    /** The native converter, or null when libminemix is not loaded or refuses the pair. */
    Factory NATIVE = (srcRate, dstRate) -> {
        long handle = MixNative.resamplerOpen(srcRate, dstRate);
        if (handle == 0) return null;
        return new RateConverter() {
            @Override
            public int maxOutputFrames(int inFrames) {
                return MixNative.resamplerMaxOutput(handle, inFrames);
            }

            @Override
            public int process(ByteBuffer in, int inFrames, ByteBuffer out, int outCapFrames) {
                return MixNative.resamplerProcess(handle, in, inFrames, out, outCapFrames);
            }

            @Override
            public int flush(ByteBuffer out, int outCapFrames) {
                return MixNative.resamplerFlush(handle, out, outCapFrames);
            }

            @Override
            public int latencyInputFrames() {
                return Math.max(0, MixNative.resamplerLatency(handle));
            }

            @Override
            public void reset() {
                MixNative.resamplerReset(handle);
            }

            @Override
            public void close() {
                MixNative.resamplerClose(handle);
            }
        };
    };
}