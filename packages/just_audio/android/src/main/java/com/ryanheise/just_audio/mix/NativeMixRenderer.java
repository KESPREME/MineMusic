package com.ryanheise.just_audio.mix;

import java.nio.ByteBuffer;

/** {@link MixRenderer} over a libminemix streaming renderer handle ({@link MixNative#open}). */
final class NativeMixRenderer implements MixRenderer {
    private final long handle;
    private final int latencyFrames;
    private final int mixFrames;
    private final int runwayFrames;
    private final boolean variableRate;
    private final double[] stats = new double[3];
    private boolean closed;

    NativeMixRenderer(long handle, int latencyFrames, int mixFrames, int runwayFrames) {
        this.handle = handle;
        this.latencyFrames = latencyFrames;
        this.mixFrames = mixFrames;
        this.runwayFrames = Math.max(0, runwayFrames);
        this.variableRate = MixNative.variableRate(handle);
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
    public int runwayFrames() {
        return runwayFrames;
    }

    @Override
    public boolean process(ByteBuffer a, ByteBuffer out, int frames) {
        return !closed && MixNative.process(handle, a, out, frames) == frames;
    }

    @Override
    public boolean variableRate() {
        return variableRate;
    }

    @Override
    public long neededInput(long outFrames) {
        return closed ? 0 : MixNative.neededInput(handle, outFrames);
    }

    @Override
    public boolean push(ByteBuffer a, int frames) {
        return !closed && MixNative.push(handle, a, frames) == frames;
    }

    @Override
    public int pull(ByteBuffer out, int maxFrames) {
        return closed ? MixNative.ERR_INVALID : MixNative.pull(handle, out, maxFrames);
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