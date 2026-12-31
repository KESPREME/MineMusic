package com.example.music_streaming_app.lockscreen;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import com.example.music_streaming_app.lockscreen.LockScreenRules.Conditions;
import com.example.music_streaming_app.lockscreen.LockScreenRules.Playback;

import org.junit.Test;

public class LockScreenRulesTest {
    private static Conditions ready() {
        final Conditions c = new Conditions();
        c.enabled = true;
        c.overlayGranted = true;
        c.keyguardLocked = true;
        c.playback = Playback.PLAYING;
        return c;
    }

    @Test
    public void showsOverALockedPhoneThatIsPlaying() {
        assertTrue(LockScreenRules.shouldShow(ready()));
    }

    @Test
    public void anyOneMissingConditionKeepsItAway() {
        Conditions c = ready();
        c.enabled = false;
        assertFalse(LockScreenRules.shouldShow(c));
        c = ready();
        c.overlayGranted = false;
        assertFalse(LockScreenRules.shouldShow(c));
        c = ready();
        c.keyguardLocked = false;
        assertFalse(LockScreenRules.shouldShow(c));
        c = ready();
        c.inCall = true;
        assertFalse(LockScreenRules.shouldShow(c));
        c = ready();
        c.alarmSounding = true;
        assertFalse(LockScreenRules.shouldShow(c));
        c = ready();
        c.alreadyShowing = true;
        assertFalse(LockScreenRules.shouldShow(c));
        c = ready();
        c.playback = Playback.STOPPED;
        assertFalse(LockScreenRules.shouldShow(c));
    }

    @Test
    public void aPausedSongShowsOnlyWhenAskedFor() {
        final Conditions c = ready();
        c.playback = Playback.PAUSED;
        assertFalse(LockScreenRules.shouldShow(c));
        c.showWhilePaused = true;
        assertTrue(LockScreenRules.shouldShow(c));
    }

    @Test
    public void loadingKeepsTheLastDefiniteState() {
        assertEquals(Playback.PAUSED,
                LockScreenRules.playbackOf(LockScreenRules.STATE_BUFFERING, Playback.PAUSED));
        assertEquals(Playback.PLAYING,
                LockScreenRules.playbackOf(LockScreenRules.STATE_CONNECTING, Playback.PLAYING));
        assertEquals(Playback.PLAYING,
                LockScreenRules.playbackOf(LockScreenRules.STATE_CONNECTING, Playback.STOPPED));
        assertEquals(Playback.STOPPED,
                LockScreenRules.playbackOf(LockScreenRules.STATE_NONE, Playback.PLAYING));
        assertEquals(Playback.STOPPED,
                LockScreenRules.playbackOf(LockScreenRules.STATE_ERROR, Playback.PLAYING));
        assertEquals(Playback.PAUSED,
                LockScreenRules.playbackOf(LockScreenRules.STATE_PAUSED, Playback.PLAYING));
        assertEquals(Playback.PLAYING,
                LockScreenRules.playbackOf(LockScreenRules.STATE_PLAYING, Playback.PAUSED));
    }

    private static long close(boolean showWhilePaused, Playback playback, long elapsed) {
        return LockScreenRules.closeInMs(true, true, showWhilePaused, playback, 1000, 1000 + elapsed);
    }

    @Test
    public void playingStays() {
        assertEquals(LockScreenRules.STAY, close(false, Playback.PLAYING, 3_600_000));
    }

    @Test
    public void aQuickPauseDoesNotThrowTheListenerOut() {
        assertEquals(50_000, close(false, Playback.PAUSED, 10_000));
        assertEquals(0, close(false, Playback.PAUSED, 60_000));
        assertEquals(0, close(false, Playback.PAUSED, 600_000));
        assertEquals(LockScreenRules.STAY, close(true, Playback.PAUSED, 600_000));
    }

    @Test
    public void stoppingClosesAfterAShortGrace() {
        assertEquals(LockScreenRules.STOP_GRACE_MS, close(true, Playback.STOPPED, 0));
        assertEquals(0, close(true, Playback.STOPPED, 5_000));
    }

    @Test
    public void turningItOffOrLosingAccessClosesAtOnce() {
        assertEquals(0, LockScreenRules.closeInMs(false, true, true, Playback.PLAYING, 0, 0));
        assertEquals(0, LockScreenRules.closeInMs(true, false, true, Playback.PLAYING, 0, 0));
    }
}
