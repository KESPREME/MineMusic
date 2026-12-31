package com.ryanheise.just_audio.mix;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/**
 * AM4-A step 2: a mix rendered from a HEAD file (the first bytes of the song, fetched with Range
 * requests) is refused as {@code b_short} when the decoder runs out of file before the mix's region
 * ends, instead of being rendered with silence where the song would have continued.
 */
public class MixHeadShortTest {
    @Test
    public void aRegionThatReachesItsEndIsNotShort() {
        assertFalse(MixChannel.isShort(48000 * 20, 20_000, 48000));
    }

    @Test
    public void aFewMillisecondsOfConverterRoundingIsNotShort() {
        assertFalse(MixChannel.isShort(48000 * 20 - 300, 20_000, 48000));
    }

    @Test
    public void aRegionThatEndedEarlyIsShort() {
        assertTrue(MixChannel.isShort(48000 * 12, 20_000, 48000));
        assertTrue(MixChannel.isShort(0, 20_000, 48000));
    }

    @Test
    public void justPastTheToleranceIsShort() {
        // 20 ms at 48 kHz is 960 frames.
        assertTrue(MixChannel.isShort(48000 * 20 - 961, 20_000, 48000));
        assertFalse(MixChannel.isShort(48000 * 20 - 960, 20_000, 48000));
    }
}
