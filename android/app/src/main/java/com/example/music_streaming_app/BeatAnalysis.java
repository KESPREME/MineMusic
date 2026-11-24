package com.example.music_streaming_app;

import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.Process;

import com.ryanheise.just_audio.mix.MixControl;

import java.io.File;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The beat analysis, as the app's analysis channel ("mine_music/audio_decode") offers it:
 *
 * <pre>
 *   analyzeBeats {path, logmelPath, beatPath, maxSeconds?}
 *     -> {beat: Float32List, downbeat: Float32List, frames, logmelMs, modelMs, decodeMs, chunks}
 *     or an error whose code is the reason:
 *       BUSY       a native AutoMix mix is armed or rendering (never analyse then)
 *       THERMAL    the phone is at THERMAL_STATUS_SEVERE or worse
 *       MODEL      the model files are missing
 *       MODEL_LOAD the files are there but ONNX Runtime cannot load them
 *       MODEL_RUN  the network failed on this song
 *       TOO_LONG   longer than {@link #MAX_SECONDS}: not worth the memory
 *       DECODE     the file cannot be decoded
 *       OOM        out of memory
 *       STOPPED    stopped part way (a mix started, or the phone got hot): reason in the message
 * </pre>
 *
 * <p>One song at a time, on one background-priority thread (so a second request waits, it does not
 * run beside the first). The ONNX sessions are closed a minute after the last analysis and when the
 * app is trimmed ({@link #trim}). The beats themselves are picked in Dart.
 */
final class BeatAnalysis {
    /** Longer songs are not analysed by the network (memory: 22 050 Hz float is 42 MB for 8 minutes). */
    static final int MAX_SECONDS = 480;

    private static final long IDLE_CLOSE_MS = 60_000;

    private final Context context;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor(runnable -> new Thread(() -> {
        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND);
        runnable.run();
    }, "beat-analysis"));

    private BeatThisAnalyzer analyzer;
    private String analyzerKey = "";
    private final Runnable idleClose = () -> worker.execute(this::closeAnalyzer);

    BeatAnalysis(Context context) {
        this.context = context.getApplicationContext();
    }

    void handle(MethodCall call, MethodChannel.Result result) {
        final String path = call.argument("path");
        final String logmelPath = call.argument("logmelPath");
        final String beatPath = call.argument("beatPath");
        final Integer maxSeconds = call.argument("maxSeconds");
        if (path == null || logmelPath == null || beatPath == null) {
            result.error("ARG", "path, logmelPath and beatPath required", null);
            return;
        }
        final int limit = Math.min(maxSeconds == null ? MAX_SECONDS : maxSeconds, MAX_SECONDS);
        main.removeCallbacks(idleClose);
        worker.execute(() -> {
            try {
                final Map<String, Object> out = analyze(path, new File(logmelPath), new File(beatPath), limit);
                main.post(() -> result.success(out));
            } catch (Failure f) {
                main.post(() -> result.error(f.code, f.getMessage(), null));
            } catch (Throwable t) {
                final String code = t instanceof OutOfMemoryError ? "OOM" : "MODEL_RUN";
                closeAnalyzer();
                main.post(() -> result.error(code, String.valueOf(t), null));
            } finally {
                main.postDelayed(idleClose, IDLE_CLOSE_MS);
            }
        });
    }

    /** Closes the ONNX sessions: the app is short of memory. A run in progress finishes first. */
    void trim() {
        worker.execute(this::closeAnalyzer);
    }

    private static final class Failure extends Exception {
        final String code;

        Failure(String code, String message) {
            super(message);
            this.code = code;
        }
    }

    private Map<String, Object> analyze(String path, File logmel, File beat, int maxSeconds) throws Failure {
        String why = stopReason();
        if (why != null) throw new Failure(why.toUpperCase(java.util.Locale.ROOT), why);
        if (!logmel.isFile() || !beat.isFile()) throw new Failure("MODEL", "model files missing");

        final long t0 = System.nanoTime();
        final AudioDecoder.MonoFloat audio;
        try {
            audio = AudioDecoder.decodeToMonoFloat(path, BeatThisAnalyzer.SAMPLE_RATE, maxSeconds);
        } catch (AudioDecoder.DecodeException e) {
            throw new Failure("DECODE", e.getMessage());
        }
        if (audio.length >= (long) BeatThisAnalyzer.SAMPLE_RATE * maxSeconds) {
            throw new Failure("TOO_LONG", "longer than " + maxSeconds + " s");
        }
        if (audio.length < BeatThisAnalyzer.SAMPLE_RATE) throw new Failure("DECODE", "under a second of audio");
        final long decodeMs = (System.nanoTime() - t0) / 1_000_000;

        why = stopReason();
        if (why != null) throw new Failure("STOPPED", why);

        try {
            final BeatThisAnalyzer a = analyzerFor(logmel, beat);
            final BeatThisAnalyzer.Result r = a.analyze(audio.samples, audio.length, this::stopReason);
            final Map<String, Object> m = new HashMap<>();
            m.put("beat", r.beat);
            m.put("downbeat", r.downbeat);
            m.put("frames", r.beat.length);
            m.put("logmelMs", r.logmelMs);
            m.put("modelMs", r.modelMs);
            m.put("decodeMs", decodeMs);
            m.put("chunks", r.chunks);
            return m;
        } catch (BeatThisAnalyzer.StoppedException e) {
            throw new Failure("STOPPED", e.reason);
        } catch (BeatThisAnalyzer.LoadException e) {
            throw new Failure("MODEL_LOAD", e.getMessage());
        } catch (ai.onnxruntime.OrtException e) {
            throw new Failure("MODEL_RUN", e.getMessage());
        }
    }

    private synchronized BeatThisAnalyzer analyzerFor(File logmel, File beat) {
        final String key = logmel.getAbsolutePath() + "|" + beat.getAbsolutePath();
        if (analyzer == null || !key.equals(analyzerKey)) {
            if (analyzer != null) analyzer.close();
            analyzer = new BeatThisAnalyzer(logmel, beat);
            analyzerKey = key;
        }
        return analyzer;
    }

    private synchronized void closeAnalyzer() {
        if (analyzer != null) analyzer.close();
    }

    /** Why a run should stop now, or null. A native mix is never worked beside; neither is a hot phone. */
    private String stopReason() {
        if (MixControl.isMixBusy()) return "busy";
        if (thermalSevere()) return "thermal";
        return null;
    }

    private boolean thermalSevere() {
        if (Build.VERSION.SDK_INT < 29) return false;
        try {
            final PowerManager pm = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
            return pm != null && pm.getCurrentThermalStatus() >= PowerManager.THERMAL_STATUS_SEVERE;
        } catch (Throwable t) {
            return false;
        }
    }
}
