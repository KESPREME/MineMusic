package com.example.music_streaming_app.lockscreen;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;

/** One song's lines, and which of them is being sung. Plain Java (JVM tests). */
final class LyricLines {
    /** A break in the singing is marked rather than written. */
    static final class Line {
        final long startMs;
        final String text;
        final boolean gap;

        Line(long startMs, String text, boolean gap) {
            this.startMs = startMs;
            this.text = text == null ? "" : text;
            this.gap = gap;
        }
    }

    static final LyricLines EMPTY = new LyricLines("", "", "", new ArrayList<Line>());

    final String trackId;
    final String title;
    final String artist;
    private final Line[] lines;

    LyricLines(String trackId, String title, String artist, List<Line> source) {
        this.trackId = trackId == null ? "" : trackId;
        this.title = title == null ? "" : title;
        this.artist = artist == null ? "" : artist;
        lines = source.toArray(new Line[0]);
        // Stable: lines that share a start keep the order the source wrote them in.
        Arrays.sort(lines, new Comparator<Line>() {
            @Override
            public int compare(Line a, Line b) {
                return Long.compare(a.startMs, b.startMs);
            }
        });
    }

    int size() {
        return lines.length;
    }

    boolean isEmpty() {
        return lines.length == 0;
    }

    Line get(int index) {
        return lines[index];
    }

    /**
     * Whether these are the words of the song the session names. The id is the usual proof; a song
     * matched to a stream under another id is still recognised by its title and artist.
     */
    boolean matches(String mediaId, String mediaTitle, String mediaArtist) {
        if (isEmpty()) return false;
        if (!trackId.isEmpty() && trackId.equals(mediaId)) return true;
        return !title.isEmpty() && title.equals(mediaTitle) && artist.equals(mediaArtist);
    }

    /** The last line that has started at {@code positionMs}, or -1 before the first. */
    int indexAt(long positionMs) {
        int low = 0;
        int high = lines.length - 1;
        int found = -1;
        while (low <= high) {
            final int mid = (low + high) >>> 1;
            if (lines[mid].startMs <= positionMs) {
                found = mid;
                low = mid + 1;
            } else {
                high = mid - 1;
            }
        }
        return found;
    }

    /** Song time until {@link #indexAt} next changes, or -1 when it never will. */
    long msUntilNextLine(long positionMs) {
        final int next = indexAt(positionMs) + 1;
        return next < lines.length ? lines[next].startMs - positionMs : -1L;
    }
}
