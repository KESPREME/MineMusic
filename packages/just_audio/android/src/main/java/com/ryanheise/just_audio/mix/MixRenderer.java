package com.ryanheise.just_audio.mix;

import java.nio.ByteBuffer;

/**
 * The renderer behind one armed mix (libminemix's MixRenderer in production, a fake in tests).
 * Audio crosses as direct float32 stereo buffers in native byte order, frames at index 0.
 */
public interface MixRenderer {
    /** Output delay of the renderer in frames (the limiter lookahead). */
    int latencyFrames();

    /** Length of the mix in frames, limiter delay excluded. */
    int mixFrames();

    /**
     * Renders {@code frames} frames. {@code a}: the outgoing song's next frames, or null for
     * silence. {@code out} receives {@code frames} frames, delayed by {@link #latencyFrames()}.
     *
     * @return false when the renderer failed (the mix is abandoned).
     */
    boolean process(ByteBuffer a, ByteBuffer out, int frames);

    /** The deepest limiter gain reduction so far, dB (0 = none, negative = reduced). */
    double deepestGainDb();

    /** Whether the incoming region ran out while rendering. */
    boolean regionExhausted();

    void close();
}