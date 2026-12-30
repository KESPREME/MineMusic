package com.example.music_streaming_app.lockscreen;

/**
 * When the lock screen player may appear and when it leaves. Plain Java, so the decisions run in a
 * JVM test (android/app/src/test).
 */
final class LockScreenRules {
    /** A paused song keeps the player up this long when "show while paused" is off. */
    static final long PAUSE_GRACE_MS = 60_000L;
    /** A stop shorter than this is one song giving way to the next, not the end of playback. */
    static final long STOP_GRACE_MS = 1_500L;
    /** {@link #closeInMs}: nothing says it should close. */
    static final long STAY = -1L;

    enum Playback { PLAYING, PAUSED, STOPPED }

    // PlaybackStateCompat.STATE_*, mirrored so this class needs no Android.
    static final int STATE_NONE = 0;
    static final int STATE_STOPPED = 1;
    static final int STATE_PAUSED = 2;
    static final int STATE_PLAYING = 3;
    static final int STATE_BUFFERING = 6;
    static final int STATE_ERROR = 7;
    static final int STATE_CONNECTING = 8;

    /** Everything the decision to appear is made from, read at one moment. */
    static final class Conditions {
        boolean enabled;
        boolean overlayGranted;
        boolean keyguardLocked;
        boolean inCall;
        boolean alarmSounding;
        boolean alreadyShowing;
        boolean showWhilePaused;
        Playback playback = Playback.STOPPED;
    }

    private LockScreenRules() {
    }

    /**
     * What a session state means. "Loading" and "buffering" are reported for a paused song as much
     * as for a playing one, so they keep whatever was last definite.
     */
    static Playback playbackOf(int sessionState, Playback previous) {
        switch (sessionState) {
            case STATE_NONE:
            case STATE_STOPPED:
            case STATE_ERROR:
                return Playback.STOPPED;
            case STATE_PAUSED:
                return Playback.PAUSED;
            case STATE_BUFFERING:
            case STATE_CONNECTING:
                return previous == Playback.PAUSED ? Playback.PAUSED : Playback.PLAYING;
            default:
                // Playing, seeking and skipping.
                return Playback.PLAYING;
        }
    }

    static boolean shouldShow(Conditions c) {
        if (!c.enabled || !c.overlayGranted || !c.keyguardLocked) return false;
        if (c.inCall || c.alarmSounding || c.alreadyShowing) return false;
        return c.playback == Playback.PLAYING
                || (c.playback == Playback.PAUSED && c.showWhilePaused);
    }

    /**
     * How long until the player should close: {@link #STAY}, 0 for now, or the wait that is left.
     * {@code sinceMs} is when {@code playback} last changed, on the same clock as {@code nowMs}.
     */
    static long closeInMs(boolean enabled, boolean overlayGranted, boolean showWhilePaused,
                          Playback playback, long sinceMs, long nowMs) {
        if (!enabled || !overlayGranted) return 0L;
        if (playback == Playback.STOPPED) return Math.max(0L, STOP_GRACE_MS - (nowMs - sinceMs));
        if (playback == Playback.PAUSED && !showWhilePaused) {
            return Math.max(0L, PAUSE_GRACE_MS - (nowMs - sinceMs));
        }
        return STAY;
    }
}
