package com.example.music_streaming_app;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.util.ArrayList;
import java.util.List;

import org.junit.Test;

/**
 * The chunking of a long piece, checked against what CPJKU's split_piece gives
 * (src/test/resources/beat_this_chunks.txt, written by tool/beat_this/gen_fixtures.py) and, for the
 * way the answers are put back together, with a stand-in network whose answer is the frame number.
 */
public class BeatChunkerTest {

    /** The piece [frames] long: every row of 128 bands holds its own frame number in band 0. */
    private static float[] mel(int frames) {
        final float[] m = new float[frames * BeatChunker.BANDS];
        for (int t = 0; t < frames; t++) m[t * BeatChunker.BANDS] = t + 1; // 0 is what padding looks like
        return m;
    }

    /** beat logit = the frame number the row holds (-1 for padding); downbeat = 2 x that. */
    private static final BeatChunker.Model COUNTER = (chunk, frames) -> {
        final float[] b = new float[frames];
        final float[] d = new float[frames];
        for (int t = 0; t < frames; t++) {
            final float v = chunk[t * BeatChunker.BANDS] - 1; // -1 for a padding row
            b[t] = v;
            d[t] = 2 * v;
        }
        return new BeatChunker.Logits(b, d);
    };

    @Test
    public void chunkStartsAreTheReferencesForEveryPieceLength() throws Exception {
        int lines = 0;
        try (InputStream in = getClass().getResourceAsStream("/beat_this_chunks.txt");
             BufferedReader r = new BufferedReader(new InputStreamReader(in, "UTF-8"))) {
            String line;
            while ((line = r.readLine()) != null) {
                if (line.startsWith("#") || line.trim().isEmpty()) continue;
                final String[] parts = line.trim().split("\\s+");
                final int frames = Integer.parseInt(parts[0]);
                final int[] want = new int[parts.length - 1];
                for (int i = 1; i < parts.length; i++) want[i - 1] = Integer.parseInt(parts[i]);
                assertArrayEquals("starts for " + frames + " frames", want, BeatChunker.starts(frames));
                lines++;
            }
        }
        assertTrue("fixture has the cases", lines >= 10);
    }

    @Test
    public void everyChunkIsFullLengthUnlessThePieceIsShort() {
        for (int frames : new int[] {1488, 1489, 1494, 1500, 2134, 5000, 12345}) {
            final float[] mel = mel(frames);
            for (int start : BeatChunker.starts(frames)) {
                assertEquals("frames " + frames + " start " + start, BeatChunker.CHUNK,
                        BeatChunker.cut(mel, frames, start).length / BeatChunker.BANDS);
            }
        }
        // Shorter than a chunk: the piece plus 6 frames of padding on each side.
        assertEquals(100 + 12, BeatChunker.cut(mel(100), 100, -6).length / BeatChunker.BANDS);
    }

    @Test
    public void theFirstChunkIsPaddedWithZerosInFront() {
        final float[] c = BeatChunker.cut(mel(3000), 3000, -6);
        for (int t = 0; t < 6; t++) assertEquals(0f, c[t * BeatChunker.BANDS], 0f);
        assertEquals(1f, c[6 * BeatChunker.BANDS], 0f); // frame 0
    }

    @Test
    public void everyFrameOfEveryPieceGetsItsOwnAnswerBack() throws Exception {
        for (int frames : new int[] {1, 7, 100, 1487, 1488, 1489, 1500, 1501, 2134, 2976, 2977, 5000, 12000}) {
            final BeatChunker.Logits got = BeatChunker.run(mel(frames), frames, COUNTER, null);
            assertEquals(frames, got.beat.length);
            for (int t = 0; t < frames; t++) {
                assertEquals("beat " + t + " of " + frames, t, got.beat[t], 0f);
                assertEquals("downbeat " + t + " of " + frames, 2 * t, got.downbeat[t], 0f);
            }
        }
    }

    @Test
    public void whereChunksOverlapTheEarlierOneWins() throws Exception {
        // A network that answers with its chunk number: a frame covered twice reads the first one.
        final int frames = 3000;
        final int[] starts = BeatChunker.starts(frames);
        final int[] call = {0};
        final BeatChunker.Model byChunk = (chunk, n) -> {
            final float[] b = new float[n];
            java.util.Arrays.fill(b, call[0]++);
            return new BeatChunker.Logits(b, b.clone());
        };
        final BeatChunker.Logits got = BeatChunker.run(mel(frames), frames, byChunk, null);
        // The last chunk is moved left and overlaps the one before it; those frames say "chunk 1".
        final int last = starts.length - 1;
        assertTrue(last >= 2);
        assertEquals(0f, got.beat[0], 0f);
        assertEquals(0f, got.beat[1487], 0f);
        assertEquals(1f, got.beat[1488], 0f);
        final int lastFrom = starts[last] + BeatChunker.BORDER;
        final int prevTo = starts[last - 1] + BeatChunker.CHUNK - BeatChunker.BORDER;
        assertTrue("the last chunk overlaps the one before", lastFrom < prevTo);
        assertEquals(last - 1f, got.beat[lastFrom], 0f);
        assertEquals((float) last, got.beat[frames - 1], 0f);
    }

    @Test
    public void theModelIsCalledWithTheRowsItShouldSee() throws Exception {
        final List<Integer> sizes = new ArrayList<>();
        BeatChunker.run(mel(2134), 2134, (chunk, n) -> {
            sizes.add(n);
            return COUNTER.run(chunk, n);
        }, null);
        assertEquals(2, sizes.size());
        assertEquals(1500, (int) sizes.get(0));
        assertEquals(1500, (int) sizes.get(1));
    }

    @Test
    public void progressIsToldBeforeEachChunkAndCanStopTheRun() throws Exception {
        final List<String> seen = new ArrayList<>();
        BeatChunker.run(mel(5000), 5000, COUNTER, (i, count) -> seen.add(i + "/" + count));
        assertEquals(java.util.Arrays.asList("0/4", "1/4", "2/4", "3/4"), seen);

        try {
            BeatChunker.run(mel(5000), 5000, COUNTER, (i, count) -> {
                if (i == 2) throw new IllegalStateException("stop");
            });
            fail("the run should have stopped");
        } catch (IllegalStateException expected) {
            assertEquals("stop", expected.getMessage());
        }
    }

    @Test
    public void anEmptyPieceHasNoChunks() throws Exception {
        assertEquals(0, BeatChunker.starts(0).length);
        assertEquals(0, BeatChunker.run(new float[0], 0, COUNTER, null).beat.length);
    }
}
