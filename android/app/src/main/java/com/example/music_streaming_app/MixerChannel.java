package com.example.music_streaming_app;

import android.os.Handler;
import android.os.Looper;
import android.os.Process;

import androidx.annotation.NonNull;

import com.ryanheise.just_audio.mix.MixChannel;
import com.ryanheise.just_audio.mix.MixControl;
import com.ryanheise.just_audio.mix.MixEvent;
import com.ryanheise.just_audio.mix.MixNative;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The app's side of AutoMix v2's native mixer (docs/PLAN-automix-v2.md): the
 * switches and the liveness check for the audio-sink hook that lives in the
 * vendored just_audio plugin (packages/just_audio, com.ryanheise.just_audio.mix),
 * and the arming of a mix.
 *
 * Methods (Dart wrapper: lib/services/transition/native_mixer.dart):
 *   setAutoMixMode {enabled: bool}  while on, offload is reported unsupported so
 *                                   ExoPlayer decodes to PCM; effective from the
 *                                   next stream configuration.
 *   setDump {enabled: bool}         debug: dump the PCM the sink receives to
 *                                   {cache}/mixdump (60 s per file, off by default),
 *                                   and the post-render PCM of each mix to
 *                                   {cache}/mixdump/render.
 *   ping                            {apiVersion, nativeLoaded, nativeVersion,
 *                                   autoMixMode, dump, sessions}
 *   selfTest                        runs the native self-test off the main thread,
 *                                   replies with its report ("ok ..." on success).
 *   arm {sessionId, id, type, plan, inFile, takeoverMs, cueMs, handoffMs,
 *        regionMs, budgetMs?, partial?} decodes the incoming region, opens the renderer
 *                                   and hands it to the sink of that audio session.
 *                                   Replies {resumeMs, mixMs, handoffMs,
 *                                   latencyFrames, mixFrames, sampleRate, decodeMs}
 *                                   or an error whose code is the reason
 *                                   (no-sink, timeout, decode, format, plan, ...).
 *   abort {sessionId, reason?}      abandons the session's mix (no-op without one).
 *
 * Calls into Dart (the same channel): "event" {type: started|handoff|done|aborted,
 * sessionId, id, reason?, info{...}}.
 *
 * With the defaults (AutoMix off, dump off) the sink is a pure forwarder, so
 * registering this channel changes nothing about playback.
 */
final class MixerChannel implements MethodChannel.MethodCallHandler {
    static final String NAME = "mine_music/mixer";
    /** Bumped when this channel's contract changes. */
    static final int API_VERSION = 2;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final MethodChannel channel;
    // One arm at a time, off the main thread, and never at the priority of the audio. NOT
    // THREAD_PRIORITY_BACKGROUND: that puts the thread in the background cgroup (the small cores, a few
    // percent of the CPU), where feeding the decoder 20 ms packets one by one took over 1.5 s for a 25 s
    // region and the mix was refused (OnePlus 13R).
    private final ExecutorService worker = Executors.newSingleThreadExecutor(runnable -> new Thread(() -> {
        Process.setThreadPriority(Process.THREAD_PRIORITY_DEFAULT + 4 * Process.THREAD_PRIORITY_LESS_FAVORABLE);
        runnable.run();
    }, "mix-arm"));
    private boolean listening;

    private MixerChannel(MethodChannel channel) {
        this.channel = channel;
    }

    static void register(BinaryMessenger messenger) {
        final MethodChannel channel = new MethodChannel(messenger, NAME);
        channel.setMethodCallHandler(new MixerChannel(channel));
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        try {
            switch (call.method) {
                case "setAutoMixMode":
                    MixControl.setAutoMixMode(enabled(call));
                    result.success(null);
                    break;
                case "setDump":
                    MixControl.setDump(enabled(call));
                    result.success(null);
                    break;
                case "ping":
                    result.success(ping());
                    break;
                case "selfTest":
                    worker.execute(() -> {
                        final String report = MixNative.selfTest();
                        main.post(() -> result.success(report));
                    });
                    break;
                case "arm":
                    arm(call, result);
                    break;
                case "abort": {
                    final Integer session = call.argument("sessionId");
                    final String reason = call.argument("reason");
                    if (session != null) MixChannel.abort(session, reason == null ? "abort" : reason);
                    result.success(null);
                    break;
                }
                default:
                    result.notImplemented();
            }
        } catch (Throwable t) {
            result.error("MIXER", String.valueOf(t), null);
        }
    }

    private void arm(MethodCall call, MethodChannel.Result result) {
        final Integer session = call.argument("sessionId");
        final String id = call.argument("id");
        final String type = call.argument("type");
        final String plan = call.argument("plan");
        final String inFile = call.argument("inFile");
        final Number takeover = call.argument("takeoverMs");
        final Number cue = call.argument("cueMs");
        final Number handoff = call.argument("handoffMs");
        final Number region = call.argument("regionMs");
        final Number budget = call.argument("budgetMs");
        final boolean partial = Boolean.TRUE.equals(call.argument("partial"));
        if (session == null || id == null || type == null || plan == null || inFile == null || takeover == null
                || cue == null || handoff == null || region == null) {
            result.error("args", "arm needs sessionId, id, type, plan, inFile, takeoverMs, cueMs, handoffMs, regionMs", null);
            return;
        }
        listenForEvents();
        worker.execute(() -> {
            try {
                final MixChannel.Result r = MixChannel.arm(session, id, type, plan, inFile, takeover.longValue(),
                        cue.longValue(), handoff.longValue(), region.longValue(),
                        budget == null ? MixChannel.DEFAULT_BUDGET_MS : budget.longValue(), partial);
                final Map<String, Object> m = new HashMap<>();
                m.put("resumeMs", r.resumeMs);
                m.put("mixMs", r.mixMs);
                m.put("handoffMs", r.handoffMs);
                m.put("latencyFrames", r.latencyFrames);
                m.put("mixFrames", r.mixFrames);
                m.put("sampleRate", r.sampleRate);
                m.put("decodeMs", r.decodeMs);
                main.post(() -> result.success(m));
            } catch (MixChannel.ArmException e) {
                main.post(() -> result.error(e.reason, e.getMessage(), null));
            } catch (Throwable t) {
                main.post(() -> result.error("internal", String.valueOf(t), null));
            }
        });
    }

    /** Forwards the sinks' mix events to Dart; set up with the first arm so nothing listens before. */
    private void listenForEvents() {
        if (listening) return;
        listening = true;
        MixControl.setEventListener(event -> {
            final Map<String, Object> m = new HashMap<>();
            m.put("type", event.type);
            m.put("sessionId", event.sessionId);
            m.put("id", event.id);
            m.put("reason", event.reason);
            m.put("info", new HashMap<>(event.info));
            main.post(() -> channel.invokeMethod("event", m));
        });
    }

    private static boolean enabled(MethodCall call) {
        final Boolean value = call.argument("enabled");
        if (value == null) throw new IllegalArgumentException("enabled required");
        return value;
    }

    private static Map<String, Object> ping() {
        final Map<String, Object> m = new HashMap<>();
        m.put("apiVersion", API_VERSION);
        m.put("nativeLoaded", MixNative.isLoaded());
        m.put("nativeVersion", MixNative.version());
        m.put("autoMixMode", MixControl.isAutoMixMode());
        m.put("dump", MixControl.isDump());
        final List<Integer> sessions = new ArrayList<>();
        for (int id : MixControl.sessionIds()) sessions.add(id);
        m.put("sessions", sessions);
        return m;
    }
}
