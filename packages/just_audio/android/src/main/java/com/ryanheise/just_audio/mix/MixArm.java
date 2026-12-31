package com.ryanheise.just_audio.mix;

/**
 * One armed mix, handed to the sink by {@link MixChannel}: the renderer (already holding the
 * incoming region) and where in the outgoing song it takes over.
 */
public final class MixArm {
    public final String id;
    /** The plan's type letter: G, B, F or X. */
    public final String type;
    /**
     * Where in the outgoing song the renderer takes over, ms, on the stream's media clock: the
     * buffers' timestamp minus the stream offset, which is the song's own time (a clipped item's
     * timestamps carry the clip start, so a song resumed by an earlier mix is still on its own clock).
     */
    public final long takeoverMs;
    /** Mix time, ms, at which the UI hands over to the incoming song. */
    public final long handoffMs;
    /** The rate the renderer and the region were built for: the sink's output rate. */
    public final int sampleRate;
    public final MixRenderer renderer;
    /** Where the incoming song resumes in its own file, ms (for the log). */
    public final double resumeMs;

    public MixArm(String id, String type, long takeoverMs, long handoffMs, int sampleRate,
                  MixRenderer renderer, double resumeMs) {
        this.id = id;
        this.type = type;
        this.takeoverMs = takeoverMs;
        this.handoffMs = handoffMs;
        this.sampleRate = sampleRate;
        this.renderer = renderer;
        this.resumeMs = resumeMs;
    }
}
