package com.ryanheise.just_audio.mix;

import java.nio.ByteBuffer;

/**
 * Loader and JNI surface of {@code libminemix.so} (src/main/cpp). Loading is
 * guarded: a device or build without the library leaves every method returning
 * null/false/a negative code and AutoMix on the legacy engine, never a crash.
 *
 * <p>Audio crosses as <b>direct</b> {@link ByteBuffer}s holding interleaved stereo
 * float32 in <b>native byte order</b>, 4-byte aligned (allocate with
 * {@code ByteBuffer.allocateDirect(n).order(ByteOrder.nativeOrder())} and write through
 * {@code asFloatBuffer()}; the native side reads the raw memory, so the buffer's own
 * position and limit do not matter, only its capacity). Plans are the JSON of
 * {@code MixPlan.encode()} (lib/services/transition/mix_plan.dart).
 *
 * <p>Keep the native method names in step with jni.cpp and the keep rule in
 * consumer-rules.pro.
 */
public final class MixNative {
    private static final boolean LOADED;

    /** The call failed because the library is not loaded. */
    public static final int ERR_UNAVAILABLE = -100;
    /** Bad plan, sample rate or arguments; {@link #lastError()} says which. */
    public static final int ERR_INVALID = -1;
    /** A buffer is not direct, is too small or is misaligned. */
    public static final int ERR_BUFFER = -2;
    /** Out of memory or another native exception. */
    public static final int ERR_INTERNAL = -3;

    static {
        boolean ok;
        try {
            System.loadLibrary("minemix");
            ok = true;
        } catch (Throwable t) {
            ok = false;
        }
        LOADED = ok;
    }

    private MixNative() {}

    /** Whether libminemix.so loaded. */
    public static boolean isLoaded() {
        return LOADED;
    }

    /** The native library's version string, or null when it is not loaded. */
    public static String version() {
        if (!LOADED) return null;
        try {
            return nativeVersion();
        } catch (Throwable t) {
            return null;
        }
    }

    /**
     * Runs the native self-test (constructs a Signalsmith stretcher and pushes a
     * tone through it). Returns its report, which starts with "ok" on success;
     * "unavailable" when the library is not loaded.
     */
    public static String selfTest() {
        if (!LOADED) return "unavailable";
        try {
            return nativeSelfTest();
        } catch (Throwable t) {
            return "fail: " + t;
        }
    }

    /** The message of the last failed call on this thread ("" when none). */
    public static String lastError() {
        if (!LOADED) return "libminemix is not loaded";
        try {
            return nativeLastError();
        } catch (Throwable t) {
            return String.valueOf(t);
        }
    }

    /**
     * Renders a whole mix in one call (offline: dumps, tests). {@code a} holds the
     * outgoing song from the takeover, {@code b} the incoming one from the cue (either
     * may be null with 0 frames: silence). {@code out} receives exactly the mix length.
     *
     * @param info optional, at least 4 elements: filled with {mixFrames, resumeMs (where
     *     the incoming song continues, the plan's {@code resumeMs}), limiter latency in
     *     frames, deepest limiter gain reduction in dB}.
     * @return frames written, or a negative {@code ERR_*} code.
     */
    public static int render(String planJson, ByteBuffer a, int aFrames, ByteBuffer b, int bFrames,
                             int sampleRate, boolean pcm16Dither, ByteBuffer out, int outCapacityFrames,
                             double[] info) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativeRender(planJson, a, aFrames, b, bFrames, sampleRate, pcm16Dither, out,
                    outCapacityFrames, info);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /**
     * Opens a streaming renderer for one plan; the incoming region {@code b} is copied.
     * Feed it with {@link #process} and release it with {@link #close}. {@code info} as in
     * {@link #render} (the limiter gain field reads 0 dB until frames have been processed).
     *
     * @return a handle, or 0 ({@link #lastError()} says why).
     */
    public static long open(String planJson, ByteBuffer b, int bFrames, int sampleRate,
                            boolean pcm16Dither, double[] info) {
        if (!LOADED) return 0;
        try {
            return nativeOpen(planJson, b, bFrames, sampleRate, pcm16Dither, info);
        } catch (Throwable t) {
            return 0;
        }
    }

    /**
     * Renders {@code frames} frames. {@code a} = the outgoing song's next frames (null =
     * silence), {@code out} receives the mix, delayed by the limiter latency
     * ({@code info[2]} from {@link #open}). Real-time safe: no allocation, no locks.
     *
     * @return {@code frames}, or a negative {@code ERR_*} code.
     */
    public static int process(long handle, ByteBuffer a, ByteBuffer out, int frames) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativeProcess(handle, a, out, frames);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /** Whether the plan plays the outgoing song at a changing speed: {@link #push} and {@link #pull}. */
    public static boolean variableRate(long handle) {
        if (!LOADED) return false;
        try {
            return nativeVariableRate(handle);
        } catch (Throwable t) {
            return false;
        }
    }

    /** A frames, counted from the takeover, needed to render the next {@code outFrames}. */
    public static long neededInput(long handle, long outFrames) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativeNeededInput(handle, outFrames);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /**
     * The outgoing song's next {@code frames} frames ({@code a} null = silence). Returns {@code frames}
     * or a negative {@code ERR_*} code. Real-time safe.
     */
    public static int push(long handle, ByteBuffer a, int frames) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativePush(handle, a, frames);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /**
     * Renders what the pushed frames allow, at most {@code maxFrames}. Returns the frames written (0 while
     * buffering) or a negative {@code ERR_*} code. Real-time safe.
     */
    public static int pull(long handle, ByteBuffer out, int maxFrames) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativePull(handle, out, maxFrames);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /** Releases a renderer from {@link #open}. Safe to call with 0. */
    public static void close(long handle) {
        if (!LOADED || handle == 0) return;
        try {
            nativeClose(handle);
        } catch (Throwable ignored) {
            // nothing to do: the process is shutting this down anyway
        }
    }

    /**
     * Renderer statistics so far: {frames processed, deepest limiter gain in dB (0 = none), 1 when
     * the incoming region ran out else 0}. Returns 0 or a negative code.
     */
    public static int stats(long handle, double[] info) {
        if (!LOADED || handle == 0) return ERR_UNAVAILABLE;
        try {
            return nativeStats(handle, info);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /**
     * Opens a streaming stereo sample-rate converter (polyphase Kaiser sinc, resampler.h).
     * Same buffer rules as the renderer. Equal rates give a copy. Returns a handle or 0.
     */
    public static long resamplerOpen(int srcRate, int dstRate) {
        if (!LOADED) return 0;
        try {
            return nativeResamplerOpen(srcRate, dstRate);
        } catch (Throwable t) {
            return 0;
        }
    }

    /** Pushes {@code inFrames} frames; writes what is ready. Returns the frames written or a negative code. */
    public static int resamplerProcess(long handle, ByteBuffer in, int inFrames, ByteBuffer out, int outCapFrames) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativeResamplerProcess(handle, in, inFrames, out, outCapFrames);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /** Pushes silence so everything pushed so far is written; returns the frames written. */
    public static int resamplerFlush(long handle, ByteBuffer out, int outCapFrames) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativeResamplerFlush(handle, out, outCapFrames);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /** The most output frames {@link #resamplerProcess} can write for {@code inFrames} input frames. */
    public static int resamplerMaxOutput(long handle, int inFrames) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativeResamplerInfo(handle, 0, inFrames);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /** Input frames the converter needs after a position before it can write it. */
    public static int resamplerLatency(long handle) {
        if (!LOADED) return ERR_UNAVAILABLE;
        try {
            return nativeResamplerInfo(handle, 1, 0);
        } catch (Throwable t) {
            return ERR_INTERNAL;
        }
    }

    /** Forgets the stream: the next input is the start of a signal. */
    public static void resamplerReset(long handle) {
        if (!LOADED || handle == 0) return;
        try {
            nativeResamplerReset(handle);
        } catch (Throwable ignored) {
            // nothing to do
        }
    }

    public static void resamplerClose(long handle) {
        if (!LOADED || handle == 0) return;
        try {
            nativeResamplerClose(handle);
        } catch (Throwable ignored) {
            // nothing to do
        }
    }
    private static native String nativeVersion();

    private static native String nativeSelfTest();

    private static native String nativeLastError();

    private static native int nativeRender(String planJson, ByteBuffer a, int aFrames, ByteBuffer b,
                                           int bFrames, int sampleRate, boolean dither, ByteBuffer out,
                                           int outCapacityFrames, double[] info);

    private static native long nativeOpen(String planJson, ByteBuffer b, int bFrames, int sampleRate,
                                          boolean dither, double[] info);

    private static native int nativeProcess(long handle, ByteBuffer a, ByteBuffer out, int frames);

    private static native boolean nativeVariableRate(long handle);

    private static native long nativeNeededInput(long handle, long outFrames);

    private static native int nativePush(long handle, ByteBuffer a, int frames);

    private static native int nativePull(long handle, ByteBuffer out, int maxFrames);

    private static native void nativeClose(long handle);

    private static native int nativeStats(long handle, double[] info);

    private static native long nativeResamplerOpen(int srcRate, int dstRate);

    private static native int nativeResamplerProcess(long handle, ByteBuffer in, int inFrames, ByteBuffer out,
                                                     int outCapFrames);

    private static native int nativeResamplerFlush(long handle, ByteBuffer out, int outCapFrames);

    private static native int nativeResamplerInfo(long handle, int what, int frames);

    private static native void nativeResamplerReset(long handle);

    private static native void nativeResamplerClose(long handle);
}