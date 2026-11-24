package com.example.music_streaming_app;

import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtException;
import ai.onnxruntime.OrtSession;

import java.io.File;
import java.nio.FloatBuffer;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;

/**
 * Beat This! on the phone: 22 050 Hz mono audio in, a beat logit and a downbeat logit for every
 * 20 ms frame out. Picking the beats from the logits, and everything after it, is Dart's
 * (lib/services/transition/beat_this_postprocess.dart).
 *
 * <pre>
 *   audio --logmel.onnx--> 128-band log-mel, 50 frames per second
 *         --BeatChunker (chunks of 1500 frames, border 6)--> beat_this_small0.onnx --> logits
 * </pre>
 *
 * <p>ONNX Runtime: one shared {@link OrtEnvironment}, two sessions made the first time they are
 * needed and closed by {@link #close()} (when the app is trimmed, or after a minute with nothing
 * to do), two intra-op threads, one inter-op thread. A run that is asked to {@code stop} (a native
 * mix started, the phone got hot) ends between two steps with a {@link StoppedException}; the
 * network call itself is not interrupted.
 *
 * <p>One analysis at a time ({@link #analyze} is synchronized), on whatever thread calls it: the
 * app calls it from a background-priority worker. Plain Java and ONNX Runtime only, so the JVM
 * tests run it on a PC with the desktop artifact.
 */
final class BeatThisAnalyzer {
    /** Thrown when [StopCheck] says to give up. [reason] is "busy", "thermal", ... */
    static final class StoppedException extends Exception {
        final String reason;

        StoppedException(String reason) {
            super(reason);
            this.reason = reason;
        }
    }

    /** The model files could not be loaded (missing, damaged, not an ONNX model). */
    static final class LoadException extends OrtException {
        LoadException(String message) {
            super(message);
        }
    }

    /** Asked between steps; a non-null answer is the reason to stop. */
    interface StopCheck {
        String stopReason();
    }

    /** What a run returns. */
    static final class Result {
        /** One value per 20 ms frame. */
        final float[] beat;
        final float[] downbeat;
        final long logmelMs;
        final long modelMs;
        final int chunks;

        Result(float[] beat, float[] downbeat, long logmelMs, long modelMs, int chunks) {
            this.beat = beat;
            this.downbeat = downbeat;
            this.logmelMs = logmelMs;
            this.modelMs = modelMs;
            this.chunks = chunks;
        }
    }

    static final int SAMPLE_RATE = 22050;

    private final File logmelFile;
    private final File beatFile;
    private final int intraOpThreads;

    private OrtEnvironment env;
    private OrtSession logmel;
    private OrtSession beat;

    BeatThisAnalyzer(File logmelFile, File beatFile) {
        this(logmelFile, beatFile, 2);
    }

    BeatThisAnalyzer(File logmelFile, File beatFile, int intraOpThreads) {
        this.logmelFile = logmelFile;
        this.beatFile = beatFile;
        this.intraOpThreads = intraOpThreads;
    }

    /** Whether the two files this analyzer reads are the ones it was made for. */
    boolean filesExist() {
        return logmelFile.isFile() && beatFile.isFile();
    }

    /** Whether the sessions are open right now. */
    synchronized boolean isOpen() {
        return logmel != null || beat != null;
    }

    /**
     * Beat and downbeat logits of [audio] ([samples] samples of mono 22 050 Hz, in [-1, 1]).
     *
     * @throws StoppedException when [stop] says so
     * @throws OrtException when a model cannot be loaded or run
     */
    synchronized Result analyze(float[] audio, int samples, StopCheck stop)
            throws OrtException, StoppedException {
        if (samples < SAMPLE_RATE) throw new IllegalArgumentException("under a second of audio");
        try {
            open();
        } catch (OrtException e) {
            close();
            throw new LoadException(e.getMessage());
        }
        check(stop);

        final long t0 = System.nanoTime();
        final float[] mel;
        final int frames;
        try (OnnxTensor in = OnnxTensor.createTensor(env, FloatBuffer.wrap(audio, 0, samples),
                new long[] {1, samples});
             OrtSession.Result out = logmel.run(Collections.singletonMap("audio", in))) {
            final OnnxTensor m = (OnnxTensor) out.get(0);
            final long[] shape = m.getInfo().getShape();
            if (shape.length != 2 || shape[1] != BeatChunker.BANDS) {
                throw new OrtException("logmel output shape is not [frames, 128]");
            }
            frames = (int) shape[0];
            mel = new float[frames * BeatChunker.BANDS];
            m.getFloatBuffer().get(mel);
        }
        final long t1 = System.nanoTime();
        check(stop);

        final int[] chunks = new int[1];
        final BeatChunker.Logits logits;
        try {
            logits = BeatChunker.run(mel, frames, (chunk, n) -> runBeat(chunk, n), (i, count) -> {
                chunks[0] = count;
                check(stop);
            });
        } catch (OrtException | StoppedException | RuntimeException e) {
            throw e;
        } catch (Exception e) {
            throw new OrtException(String.valueOf(e));
        }
        final long t2 = System.nanoTime();
        return new Result(logits.beat, logits.downbeat, (t1 - t0) / 1_000_000, (t2 - t1) / 1_000_000,
                chunks[0]);
    }

    private BeatChunker.Logits runBeat(float[] chunk, int frames) throws OrtException {
        final Map<String, OnnxTensor> inputs = new HashMap<>();
        try (OnnxTensor in = OnnxTensor.createTensor(env, FloatBuffer.wrap(chunk),
                new long[] {1, frames, BeatChunker.BANDS})) {
            inputs.put("mel", in);
            try (OrtSession.Result out = beat.run(inputs)) {
                return new BeatChunker.Logits(floats(out, "beat_logits", frames),
                        floats(out, "downbeat_logits", frames));
            }
        }
    }

    private static float[] floats(OrtSession.Result out, String name, int frames) throws OrtException {
        final OnnxTensor t = (OnnxTensor) out.get(name)
                .orElseThrow(() -> new OrtException("the beat model has no output " + name));
        final FloatBuffer b = t.getFloatBuffer();
        if (b.remaining() != frames) {
            throw new OrtException(name + " has " + b.remaining() + " values for " + frames + " frames");
        }
        final float[] v = new float[frames];
        b.get(v);
        return v;
    }

    private static void check(StopCheck stop) throws StoppedException {
        final String why = stop == null ? null : stop.stopReason();
        if (why != null) throw new StoppedException(why);
    }

    private void open() throws OrtException {
        if (env == null) env = OrtEnvironment.getEnvironment();
        if (logmel == null) logmel = session(logmelFile);
        if (beat == null) beat = session(beatFile);
    }

    private OrtSession session(File f) throws OrtException {
        try (OrtSession.SessionOptions o = new OrtSession.SessionOptions()) {
            o.setIntraOpNumThreads(intraOpThreads);
            o.setInterOpNumThreads(1);
            o.setExecutionMode(OrtSession.SessionOptions.ExecutionMode.SEQUENTIAL);
            return env.createSession(f.getAbsolutePath(), o);
        }
    }

    /** Closes the sessions (they are made again by the next {@link #analyze}). Waits for a run in progress. */
    synchronized void close() {
        if (logmel != null) {
            try {
                logmel.close();
            } catch (Exception ignored) {
            }
            logmel = null;
        }
        if (beat != null) {
            try {
                beat.close();
            } catch (Exception ignored) {
            }
            beat = null;
        }
    }
}
