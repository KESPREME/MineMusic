package com.example.music_streaming_app.lockscreen;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

import java.util.Arrays;

public class LyricLinesTest {
    private static LyricLines song() {
        // Out of order on purpose.
        return new LyricLines("id1", "Title", "Artist", Arrays.asList(
                new LyricLines.Line(5_000, "second", false),
                new LyricLines.Line(1_000, "first", false),
                new LyricLines.Line(9_000, "", true)));
    }

    @Test
    public void picksTheLastLineThatHasStarted() {
        final LyricLines s = song();
        assertEquals(-1, s.indexAt(0));
        assertEquals(-1, s.indexAt(999));
        assertEquals(0, s.indexAt(1_000));
        assertEquals(0, s.indexAt(4_999));
        assertEquals(1, s.indexAt(5_000));
        assertEquals(2, s.indexAt(60_000));
        assertEquals("first", s.get(0).text);
        assertTrue(s.get(2).gap);
    }

    @Test
    public void saysWhenTheNextLineIsDue() {
        final LyricLines s = song();
        assertEquals(1_000, s.msUntilNextLine(0));
        assertEquals(3_000, s.msUntilNextLine(2_000));
        assertEquals(-1, s.msUntilNextLine(9_000));
        assertEquals(-1, LyricLines.EMPTY.msUntilNextLine(0));
        assertEquals(-1, LyricLines.EMPTY.indexAt(0));
    }

    @Test
    public void belongsOnlyToItsOwnSong() {
        final LyricLines s = song();
        assertTrue(s.matches("id1", "other", "other"));
        assertTrue(s.matches("stream-id", "Title", "Artist"));
        assertFalse(s.matches("id2", "Title", "Someone else"));
        assertFalse(s.matches(null, null, null));
        assertFalse(LyricLines.EMPTY.matches("", "", ""));
    }
}
