package com.ryanheise.just_audio.mix;

/**
 * Loader and JNI surface of {@code libminemix.so} (src/main/cpp). Loading is
 * guarded: a device or build without the library leaves every method returning
 * null/false and AutoMix on the legacy engine, never a crash.
 *
 * <p>Keep the native method names in step with jni.cpp and the keep rule in
 * consumer-rules.pro.
 */
public final class MixNative {
    private static final boolean LOADED;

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

    private static native String nativeVersion();

    private static native String nativeSelfTest();
}
