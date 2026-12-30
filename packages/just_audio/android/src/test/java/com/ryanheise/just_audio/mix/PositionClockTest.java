package com.ryanheise.just_audio.mix;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import java.util.ArrayList;
import java.util.List;
import org.junit.Test;

/**
 * When the position Dart extrapolates from the last event no longer is where the player is. The numbers
 * of the first tests are the splice trace of an AutoMix on the emulator: ExoPlayer's clock stepped
 * ~300 ms forward about a second after the item change, with no player event to say so.
 */
public class PositionClockTest {
    private static final long NONE = -1; // unknown duration

    /** Ready, playing, nothing pending, the index Dart knows. */
    private static boolean playing(long told, long elapsed, long actual) {
        return PositionClock.needsCorrection(true, false, true, false, true, told, elapsed, 1f, NONE, actual);
    }

    @Test
    public void theJitterBeforeAMixSendsNothing() {
        assertFalse(playing(234209, 500, 234708)); // said 234709, real 234708
        assertFalse(playing(116, 505, 629)); // said 621, real 629
    }

    @Test
    public void theStepOfTheSpliceIsCorrected() {
        // 14:28:42.755 real=577, half a second later the splice: real=1369, said=1079.
        assertTrue(playing(577, 502, 1369));
    }

    @Test
    public void aStepBackwardsAfterAnOverhangMixIsCorrected() {
        assertTrue(playing(5000, 500, 4700));
    }

    @Test
    public void fortyMillisecondsIsTolerated() {
        assertFalse(playing(1000, 500, 1540));
        assertFalse(playing(1000, 500, 1460));
        assertTrue(playing(1000, 500, 1541));
        assertTrue(playing(1000, 500, 1459));
    }

    @Test
    public void theExtrapolationRunsAtThePlaybackSpeed() {
        assertFalse(PositionClock.needsCorrection(true, false, true, false, true, 1000, 2000, 1.06f, NONE, 3120));
        assertTrue(PositionClock.needsCorrection(true, false, true, false, true, 1000, 2000, 1f, NONE, 3120));
    }

    /** Paused, Dart shows the position of the event itself: a step under a pause still has to reach it. */
    @Test
    public void pausedItIsComparedWithThePositionItself() {
        assertFalse(PositionClock.needsCorrection(true, false, false, false, true, 1000, 60_000, 1f, NONE, 1010));
        assertTrue(PositionClock.needsCorrection(true, false, false, false, true, 1000, 60_000, 1f, NONE, 1300));
    }

    @Test
    public void theEndOfTheSongIsNotAStep() {
        // Dart clamps its extrapolation to the duration; a player that sits at the end agrees with it.
        assertFalse(PositionClock.needsCorrection(true, false, true, false, true, 199_800, 3000, 1f, 200_000, 200_000));
    }

    @Test
    public void nothingIsSaidWhileThereIsNothingToCompare() {
        // not ready
        assertFalse(PositionClock.needsCorrection(false, false, true, false, true, 0, 500, 1f, NONE, 9000));
        // a seek is pending: its own events carry the position
        assertFalse(PositionClock.needsCorrection(true, true, true, false, true, 0, 500, 1f, NONE, 9000));
        // playback suppressed (transient audio focus loss): the position stands still by design
        assertFalse(PositionClock.needsCorrection(true, false, true, true, true, 1000, 5000, 1f, NONE, 1000));
        // the player is on another item than the one the last event named: that change is told first
        assertFalse(PositionClock.needsCorrection(true, false, true, false, false, 200_000, 500, 1f, NONE, 100));
    }

    @Test
    public void theSinksEventsReachAnObserverWithoutTheAppListening() {
        final List<String> seen = new ArrayList<>();
        final MixEvent.Listener observer = e -> seen.add(e.type + ":" + e.sessionId);
        final MixEvent.Listener broken = e -> {
            throw new IllegalStateException("a listener must never reach the playback thread");
        };
        MixControl.setEventListener(null);
        MixControl.addObserver(broken);
        MixControl.addObserver(observer);
        try {
            MixControl.emit(new MixEvent(MixEvent.DONE, 7, "m", null, null));
        } finally {
            MixControl.removeObserver(broken);
            MixControl.removeObserver(observer);
        }
        MixControl.emit(new MixEvent(MixEvent.DONE, 7, "m", null, null));
        assertEquals(1, seen.size());
        assertEquals("done:7", seen.get(0));
    }
}
