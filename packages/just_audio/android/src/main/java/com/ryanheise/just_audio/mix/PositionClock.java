package com.ryanheise.just_audio.mix;

/**
 * Whether the position the app is extrapolating still is where the player is.
 *
 * <p>Dart is told a position and a time at a few events and counts wall clock from there. A mix's splice
 * ({@link MixAudioSink}) moves ExoPlayer's clock with no player event at all, so without this the app stays
 * off by the step (0.3 s to over 1 s, either way) until the next seek. AudioPlayer asks on its buffer
 * watcher, in a short burst around a song change and a mix's end, and before every event it sends.
 *
 * <p>No Android types: AudioPlayer passes what it knows.
 */
public final class PositionClock {
    /** Closer than this nothing is sent: the player's own jitter is about 10 ms. */
    public static final long TOLERANCE_MS = 40;

    /** How long after a song change or a mix's end the clock is watched closely, and how often. */
    public static final long BURST_MS = 2500;
    public static final long BURST_PERIOD_MS = 100;

    private PositionClock() {}

    /**
     * @param ready the player is ready, and the app has been told so
     * @param seekPending a seek is under way; its own events carry the position
     * @param playWhenReady false while paused: the app then shows the position it was told, unmoved
     * @param suppressed playback is held back by the platform while {@code playWhenReady}
     * @param sameItem the player is on the item the app was last told about
     * @param toldMs the position of the last event
     * @param elapsedMs wall clock since that event's time
     * @param speed the playback speed
     * @param durationMs the song's length, or negative when unknown; the app does not extrapolate past it
     * @param actualMs where the player is
     */
    public static boolean needsCorrection(boolean ready, boolean seekPending, boolean playWhenReady,
                                          boolean suppressed, boolean sameItem, long toldMs, long elapsedMs,
                                          float speed, long durationMs, long actualMs) {
        if (!ready || seekPending || !sameItem) return false;
        long told = toldMs;
        if (playWhenReady) {
            if (suppressed) return false;
            told += (long) (elapsedMs * (double) speed);
            if (durationMs >= 0 && told > durationMs) told = durationMs;
        }
        return Math.abs(actualMs - told) > TOLERANCE_MS;
    }
}
