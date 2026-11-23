package com.ryanheise.just_audio.mix;

import android.util.Log;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.util.Util;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Comparator;

/**
 * Debug-only recorder of the PCM a {@link MixAudioSink} is handed (the spikes S1
 * and S2 in docs/PLAN-automix-v2.md need the exact samples that reach the sink,
 * before it converts or writes them to the AudioTrack).
 *
 * <p>Off unless {@link MixControl#setDump} turned it on. Per stream
 * configuration it writes {@code <dir>/<sessionId>-<n>.pcm}, the bytes exactly
 * as received (little-endian, the sink's input encoding), and a sidecar
 * {@code <sessionId>-<n>.json} with the format and, for every accepted run of
 * bytes, {@code [ptsUs of the buffer, byte offset in the .pcm, byte count, byte
 * offset inside that buffer]}. A file stops growing at {@link #CAP_SECONDS}
 * seconds of audio, at most {@link #MAX_FILES_PER_ENABLE} files are written per
 * switch-on, and the directory is pruned to {@link #KEEP_FILES} files. Nothing
 * here may disturb playback: I/O errors switch the current file off and are
 * logged once.
 *
 * <p>Methods are synchronized: the playback thread records while the main
 * thread may switch the dump off.
 */
final class PcmDump {
    private static final String TAG = "MixDump";
    static final int CAP_SECONDS = 60;
    static final int MAX_FILES_PER_ENABLE = 4;
    static final int KEEP_FILES = 16;
    private static final int MAX_RUNS = 200_000;

    private final File dir;
    private int sessionId;
    private int fileIndex;
    private int filesThisEnable;

    // The current stream configuration.
    private boolean pcm;
    private int sampleRate;
    private int channelCount;
    private int encoding = Format.NO_VALUE;
    private int bytesPerFrame;
    private boolean capReached;

    // Where the sink is inside the current input buffer (a buffer can be accepted in pieces).
    private boolean midBuffer;
    private int bufferOrigin;

    // The open file, if any.
    private FileOutputStream out;
    private FileChannel channel;
    private File pcmFile;
    private File jsonFile;
    private long capBytes;
    private long written;
    private long[] runs = new long[4 * 256];
    private int runCount;
    private final StringBuilder events = new StringBuilder();

    PcmDump(File dir) {
        this.dir = dir;
    }

    synchronized void setSessionId(int sessionId) {
        this.sessionId = sessionId;
    }

    /** A new stream configuration: whatever was open is complete. */
    synchronized void onConfigure(Format format) {
        close();
        encoding = format.pcmEncoding;
        sampleRate = format.sampleRate;
        channelCount = format.channelCount;
        bytesPerFrame = 0;
        if (encoding != Format.NO_VALUE && sampleRate > 0 && channelCount > 0) {
            try {
                bytesPerFrame = Util.getPcmFrameSize(encoding, channelCount);
            } catch (RuntimeException e) {
                bytesPerFrame = 0;
            }
        }
        pcm = bytesPerFrame > 0;
        capReached = false;
        midBuffer = false;
    }

    synchronized void onSwitched(boolean on) {
        if (on) {
            filesThisEnable = 0;
        } else {
            close();
        }
    }

    /** Flush, discontinuity: the stream jumps, the file keeps going. */
    synchronized void onEvent(String type) {
        if ("flush".equals(type)) midBuffer = false; // the buffer in flight was dropped
        if (out == null) return;
        if (events.length() > 0) events.append(',');
        events.append("{\"type\":\"").append(type).append("\",\"byteOffset\":").append(written).append('}');
    }

    /**
     * Records the bytes of {@code buffer} in [start, end) that the sink just
     * accepted. {@code bufferDone} is whether the sink took the whole buffer.
     */
    synchronized void record(ByteBuffer buffer, int start, int end, long ptsUs, boolean bufferDone) {
        try {
            if (!midBuffer) bufferOrigin = start;
            midBuffer = !bufferDone;
            if (!pcm || dir == null || capReached || end <= start) return;
            if (out == null && !open()) return;

            int count = (int) Math.min(end - start, capBytes - written);
            ByteBuffer slice = buffer.duplicate();
            slice.limit(start + count).position(start);
            while (slice.hasRemaining()) channel.write(slice);

            if (runCount * 4 + 4 > runs.length) {
                if (runCount >= MAX_RUNS) {
                    capReached = true;
                    close();
                    return;
                }
                runs = Arrays.copyOf(runs, runs.length * 2);
            }
            int i = runCount++ * 4;
            runs[i] = ptsUs;
            runs[i + 1] = written;
            runs[i + 2] = count;
            runs[i + 3] = start - bufferOrigin;
            written += count;

            if (written >= capBytes) {
                capReached = true;
                close();
            }
        } catch (Throwable t) {
            Log.w(TAG, "dump stopped: " + t);
            capReached = true;
            close();
        }
    }

    /** Finishes the open file (writes the sidecar) and forgets it. Never throws. */
    synchronized void close() {
        if (out == null) return;
        try {
            out.close();
        } catch (IOException ignored) {
        }
        try {
            writeJson();
        } catch (Throwable t) {
            Log.w(TAG, "dump sidecar not written: " + t);
        }
        out = null;
        channel = null;
        pcmFile = null;
        jsonFile = null;
        written = 0;
        runCount = 0;
        events.setLength(0);
    }

    private boolean open() throws IOException {
        if (filesThisEnable >= MAX_FILES_PER_ENABLE) {
            capReached = true;
            return false;
        }
        if (!dir.isDirectory() && !dir.mkdirs()) {
            capReached = true;
            return false;
        }
        prune();
        String stem = sessionId + "-" + fileIndex++;
        filesThisEnable++;
        pcmFile = new File(dir, stem + ".pcm");
        jsonFile = new File(dir, stem + ".json");
        out = new FileOutputStream(pcmFile);
        channel = out.getChannel();
        capBytes = (long) CAP_SECONDS * sampleRate * bytesPerFrame;
        written = 0;
        runCount = 0;
        events.setLength(0);
        return true;
    }

    /** Keeps the newest KEEP_FILES - 2 files so opening a new pair stays within the budget. */
    private void prune() {
        File[] files = dir.listFiles();
        if (files == null || files.length < KEEP_FILES) return;
        Arrays.sort(files, new Comparator<File>() {
            @Override
            public int compare(File a, File b) {
                return Long.compare(a.lastModified(), b.lastModified());
            }
        });
        for (int i = 0; i < files.length - (KEEP_FILES - 2); i++) {
            // best effort
            files[i].delete();
        }
    }

    private void writeJson() throws IOException {
        StringBuilder b = new StringBuilder(256 + runCount * 40);
        b.append("{\"sessionId\":").append(sessionId)
                .append(",\"pcmFile\":\"").append(pcmFile.getName()).append('"')
                .append(",\"sampleRate\":").append(sampleRate)
                .append(",\"channelCount\":").append(channelCount)
                .append(",\"encoding\":\"").append(encodingName(encoding)).append('"')
                .append(",\"bytesPerFrame\":").append(bytesPerFrame)
                .append(",\"capBytes\":").append(capBytes)
                .append(",\"totalBytes\":").append(written)
                .append(",\"capped\":").append(written >= capBytes)
                .append(",\"runFields\":[\"ptsUs\",\"byteOffset\",\"bytes\",\"bufferByteOffset\"]")
                .append(",\"events\":[").append(events).append(']')
                .append(",\"runs\":[");
        for (int r = 0; r < runCount; r++) {
            if (r > 0) b.append(',');
            int i = r * 4;
            b.append('[').append(runs[i]).append(',').append(runs[i + 1]).append(',')
                    .append(runs[i + 2]).append(',').append(runs[i + 3]).append(']');
        }
        b.append("]}");
        try (FileOutputStream json = new FileOutputStream(jsonFile)) {
            json.write(b.toString().getBytes(StandardCharsets.UTF_8));
        }
    }

    static String encodingName(int encoding) {
        switch (encoding) {
            case C.ENCODING_PCM_8BIT: return "pcm8";
            case C.ENCODING_PCM_16BIT: return "pcm16";
            case C.ENCODING_PCM_24BIT: return "pcm24";
            case C.ENCODING_PCM_32BIT: return "pcm32";
            case C.ENCODING_PCM_FLOAT: return "float32";
            default: return "encoding-" + encoding;
        }
    }
}
