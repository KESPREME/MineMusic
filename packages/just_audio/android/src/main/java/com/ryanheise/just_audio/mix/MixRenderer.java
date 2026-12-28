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

    /**
     * True when the outgoing song plays at a changing speed (the plan's outRate): frames in and frames
     * out then differ, and the three methods below are used instead of {@link #process}.
     */
    default boolean variableRate() {
        return false;
    }

    /** A frames, counted from the takeover, that must have been pushed to render the next {@code outFrames}. */
    default long neededInput(long outFrames) {
        return 0;
    }

    /**
     * The outgoing song's next {@code frames} frames, or null for silence. Pull everything ready before
     * pushing again.
     *
     * @return false when the renderer failed.
     */
    default boolean push(ByteBuffer a, int frames) {
        return false;
    }

    /**
     * Renders what the pushed frames allow, at most {@code maxFrames}, into {@code out} (delayed by
     * {@link #latencyFrames()}, as {@link #process}).
     *
     * @return the frames written (0 while the renderer is still buffering), negative when it failed.
     */
    default int pull(ByteBuffer out, int maxFrames) {
        return -1;
    }

    /**
     * How many frames of the incoming song alone the renderer can still make after the mix and the splice's
     * own: the runway the sink plays while the player gets its copy of the song ready.
     */
    default int runwayFrames() {
        return 0;
    }

    /** The deepest limiter gain reduction so far, dB (0 = none, negative = reduced). */
    double deepestGainDb();

    /** Whether the incoming region ran out while rendering. */
    boolean regionExhausted();

    void close();
}