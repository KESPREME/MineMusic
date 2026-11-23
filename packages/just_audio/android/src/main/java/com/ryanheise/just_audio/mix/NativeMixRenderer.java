package com.ryanheise.just_audio.mix;

import java.nio.ByteBuffer;

/** {@link MixRenderer} over a libminemix streaming renderer handle ({@link MixNative#open}). */
final class NativeMixRenderer implements MixRenderer {
    private final long handle;
    private final int latencyFrames;
    private final int mixFrames;
    private final double[] stats = new double[3];
    private boolean closed;

    NativeMixRenderer(long handle, int latencyFrames, int mixFrames) {
        this.handle = handle;
        this.latencyFrames = latencyFrames;
        this.mixFrames = mixFrames;
    }

    @Override
    public int latencyFrames() {
        return latencyFrames;
    }

    @Override
    public int mixFrames() {
        return mixFrames;
    }

    @Override
    public boolean process(ByteBuffer a, ByteBuffer out, int frames) {
        return !closed && MixNative.process(handle, a, out, frames) == frames;
    }

    @Override
    public double deepestGainDb() {
        if (!closed && MixNative.stats(handle, stats) == 0) return stats[1];
        return stats[1];
    }

    @Override
    public boolean regionExhausted() {
        if (!closed) MixNative.stats(handle, stats);
        return stats[2] != 0;
    }

    @Override
    public void close() {
        if (closed) return;
        // Read the numbers a log line wants before the handle goes.
        MixNative.stats(handle, stats);
        closed = true;
        MixNative.close(handle);
    }
}