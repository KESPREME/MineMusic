package com.example.music_streaming_app;

import org.junit.Test;
import static org.junit.Assert.*;
import static com.example.music_streaming_app.MoveRules.*;

public class MoveRulesTest {
    @Test public void onlyTheSignedSuccessorCanRead() {
        assertTrue(caller(APP, new String[]{APP}, "a", "a"));
        assertFalse(caller(OLD, new String[]{APP}, "a", "a"));
        assertFalse(caller(APP, new String[]{APP, OLD}, "a", "a"));
        assertFalse(caller(APP, new String[]{APP}, "a", "b"));
        assertFalse(caller(APP, new String[]{APP}, null, null));
    }

    @Test public void expiresAndCannotBeReopenedAfterReceipt() {
        assertTrue(live(49, 1, null));
        assertFalse(live(1, 2, null));
        assertFalse(live(1 + DAY, 1, null));
        assertFalse(live(49, 1, "done"));
        assertTrue(readable("r", "/0"));
        assertTrue(readable("r", "/library"));
        assertFalse(readable("rw", "/index"));
        for (String s : new String[]{"/../0", "/%2F0", "//0", "/accounts", "/0/"}) {
            assertFalse(readable("r", s));
        }
    }

    @Test public void installerNeedsTheExactReleaseAndCurrentSigner() {
        assertTrue(successor(OLD, APP, 110, 110, 0, "a", "a", "a"));
        assertFalse(successor(OLD, OLD, 110, 110, 0, "a", "a", "a"));
        assertFalse(successor(OLD, APP, 109, 109, 0, "a", "a", "a"));
        assertFalse(successor(OLD, APP, 110, 110, 111, "a", "a", "a"));
        assertFalse(successor(OLD, APP, 110, 111, 0, "a", "a", "a"));
        assertFalse(successor(OLD, APP, 110, 110, 0, "a", null, "a"));
        assertFalse(successor(OLD, APP, 110, 110, 0, "a", "b", "b"));
        assertFalse(successor(OLD, APP, 110, 110, 0, "a", "a", "b"));
    }
}
