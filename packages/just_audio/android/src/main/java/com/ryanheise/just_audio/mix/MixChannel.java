package com.ryanheise.just_audio.mix;

import android.util.Log;

/**
 * Arms one mix: decodes the incoming region, opens the native renderer on it and hands both to the
 * sink of the playing session (docs/PLAN-automix-v2.md section 3.2, "MixChannel.arm"). The Flutter
 * side is the app's MixerChannel; this class has no Flutter in it.
 *
 * <p>Runs on the caller's worker thread. Everything it does is bounded by a budget: a region that
 * cannot be decoded in time is not worth waiting for (the legacy engine will do the transition).
 */
public final class MixChannel {
    private static final String TAG = "MixChannel";

    /** Plan section 3.2: the whole arm must fit in this. */
    public static final long DEFAULT_BUDGET_MS = 1500;

    /**
     * Decoded beyond the region the mix needs, when the file has it: what the sink plays of the incoming
     * song between the end of the mix and the player's own copy being ready ({@link MixRenderer#runwayFrames}).
     */
    static final long RUNWAY_MS = 4000;

    /**
     * How long an arm waits for a sink that is going back to PASS (the abort of an abandoned mix is
     * applied by the playback thread at its next call). Part of the arm's own budget, not on top of it.
     */
    static final long SINK_WAIT_MS = 500;

    private MixChannel() {}

    /** What the Dart side needs to build the clipped incoming item and to show the mix. */
    public static final class Result {
        /** Where the incoming song continues in its own file, ms: the clip start. */
        public final double resumeMs;
        public final int mixMs;
        public final int handoffMs;
        public final int latencyFrames;
        public final int mixFrames;
        public final int sampleRate;
        public final long decodeMs;

        Result(double resumeMs, int mixMs, int handoffMs, int latencyFrames, int mixFrames, int sampleRate, long decodeMs) {
            this.resumeMs = resumeMs;
            this.mixMs = mixMs;
            this.handoffMs = handoffMs;
            this.latencyFrames = latencyFrames;
            this.mixFrames = mixFrames;
            this.sampleRate = sampleRate;
            this.decodeMs = decodeMs;
        }
    }

    /** The mix cannot be armed; {@link #reason} is a short code ("no-sink", "timeout", ...). */
    public static final class ArmException extends Exception {
        public final String reason;

        ArmException(String reason, String message) {
            super(message);
            this.reason = reason;
        }
    }

    /**
     * @param sessionId the playing player's audio session id (its sink registers under it)
     * @param planJson the MixPlan of the Dart planner, as {@code MixPlan.encode()}
     * @param inFile the incoming song's file (a local or cached file, never a stream)
     * @param takeoverMs position in the outgoing song where the renderer takes over
     * @param cueMs position in the incoming song at mix time 0
     * @param handoffMs mix time of the UI handoff
     * @param regionMs how much of the incoming song to decode: the part the mix consumes plus slack
     *     for the splice (the Dart planner computes it from the plan)
     */
    public static Result arm(int sessionId, String id, String type, String planJson, String inFile,
                             long takeoverMs, long cueMs, long handoffMs, long regionMs, long budgetMs)
            throws ArmException {
        return arm(sessionId, id, type, planJson, inFile, takeoverMs, cueMs, handoffMs, regionMs, budgetMs, false);
    }

    /**
     * @param partial {@code inFile} is only the first bytes of the song (a head fetched with Range requests):
     *     a region that ends before the mix's does is refused as {@code b_short}, early, instead of being
     *     mixed with silence where the song's audio would have been
     */
    public static Result arm(int sessionId, String id, String type, String planJson, String inFile,
                             long takeoverMs, long cueMs, long handoffMs, long regionMs, long budgetMs,
                             boolean partial)
            throws ArmException {
        // Counted while the region is decoded and the renderer opened: the beat analysis stays out of it.
        MixControl.armingStarted();
        try {
            return armUnlogged(sessionId, id, type, planJson, inFile, takeoverMs, cueMs, handoffMs, regionMs, budgetMs,
                    partial);
        } catch (ArmException e) {
            // Log.i, not Log.d: some OEM builds drop debug lines, and a refusal is what a tester looks for.
            Log.i(TAG, "arm refused " + id + " type=" + type + " reason=" + e.reason + " (" + e.getMessage() + ")");
            throw e;
        } finally {
            MixControl.armingDone();
        }
    }

    /**
     * Whether a decoded region of {@code frames} frames ends before the {@code regionMs} the mix needs, by more
     * than the sample-rate converter's rounding: the file it came from ran out (a head that does not reach).
     */
    static boolean isShort(int frames, long regionMs, int outRate) {
        final long target = Math.round(regionMs * outRate / 1000.0);
        final long tolerance = Math.max(64, outRate / 50); // 20 ms
        return frames + tolerance < target;
    }

    /**
     * What is left of a region of {@code frames} frames after the {@code consumedMs} the mix takes of it, the
     * splice's own frames and a little for the renderer's rounding.
     */
    static int runwayFrames(int frames, double consumedMs, int outRate) {
        return Math.max(0, frames - (int) Math.ceil(consumedMs * outRate / 1000.0) - outRate / 5);
    }

    private static Result armUnlogged(int sessionId, String id, String type, String planJson, String inFile,
                                      long takeoverMs, long cueMs, long handoffMs, long regionMs, long budgetMs,
                                      boolean partial)
            throws ArmException {
        if (!MixNative.isLoaded()) throw new ArmException("native", "libminemix is not loaded");
        if (regionMs <= 0 || regionMs > 120_000) throw new ArmException("plan", "region of " + regionMs + " ms");
        final long start = System.nanoTime();
        final long deadline = start + budgetMs * 1_000_000L;

        final MixAudioSink.ArmInfo target = MixControl.awaitArmInfo(sessionId, SINK_WAIT_MS);
        if (target == null) {
            // No sink at all, or one that is still going back to PASS after an abandoned mix (a seek during
            // the arm, a reset): the second is not "no sink", and the legacy engine still has its time.
            if (MixControl.hasSink(sessionId)) {
                throw new ArmException("sink_resetting", "the sink of session " + sessionId + " is not in PASS");
            }
            throw new ArmException("no-sink", "no sink for session " + sessionId);
        }

        final RegionDecoder.Region region;
        try {
            region = RegionDecoder.decode(inFile, cueMs, regionMs + RUNWAY_MS, target.sampleRate, RateConverter.NATIVE, deadline);
        } catch (RegionDecoder.MixException e) {
            throw new ArmException(e.reason, e.getMessage());
        } catch (RuntimeException e) {
            throw new ArmException("decode", String.valueOf(e));
        }
        final long decodeMs = (System.nanoTime() - start) / 1_000_000L;
        if (partial && isShort(region.frames, regionMs, target.sampleRate)) {
            throw new ArmException("b_short", "the head file ends after " + region.frames + " frames, the mix needs "
                    + Math.round(regionMs * target.sampleRate / 1000.0));
        }

        final double[] info = new double[4];
        final long handle = MixNative.open(planJson, region.buffer, region.frames, target.sampleRate, target.pcm16, info);
        if (handle == 0) throw new ArmException("plan", MixNative.lastError());
        final int mixFrames = (int) info[0];
        final int latency = (int) info[2];
        final NativeMixRenderer renderer = new NativeMixRenderer(handle, latency, mixFrames,
                runwayFrames(region.frames, info[1] - cueMs, target.sampleRate));

        if (System.nanoTime() > deadline) {
            renderer.close();
            throw new ArmException("timeout", "arming took " + (System.nanoTime() - start) / 1_000_000L + " ms");
        }
        if (latency != target.latencyFrames) {
            renderer.close();
            throw new ArmException("latency", "renderer latency " + latency + " != sink FIFO " + target.latencyFrames);
        }
        final MixArm arm = new MixArm(id, type, takeoverMs, handoffMs, target.sampleRate, renderer, info[1]);
        if (!MixControl.arm(sessionId, arm)) {
            renderer.close();
            throw new ArmException("sink-busy", "the sink did not take the mix");
        }
        final int mixMs = (int) Math.round(mixFrames * 1000.0 / target.sampleRate);
        Log.i(TAG, "armed " + id + " type=" + type + " region=" + region.frames + " frames decode=" + decodeMs
                + " ms resumeMs=" + info[1] + " mixMs=" + mixMs + " rate=" + target.sampleRate);
        return new Result(info[1], mixMs, (int) handoffMs, latency, mixFrames, target.sampleRate, decodeMs);
    }

    /** Abandons the sink's mix of this session (a no-op without one). */
    public static void abort(int sessionId, String reason) {
        MixControl.abort(sessionId, reason);
    }
}
