package com.example.music_streaming_app;

import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;

import com.ryanheise.just_audio.mix.MixControl;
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
 * vendored just_audio plugin (packages/just_audio, com.ryanheise.just_audio.mix).
 *
 * Methods (Dart wrapper: lib/services/transition/native_mixer.dart):
 *   setAutoMixMode {enabled: bool}  while on, offload is reported unsupported so
 *                                   ExoPlayer decodes to PCM; effective from the
 *                                   next stream configuration.
 *   setDump {enabled: bool}         debug: dump the PCM the sink receives to
 *                                   {cache}/mixdump (60 s per file, off by default).
 *   ping                            {apiVersion, nativeLoaded, nativeVersion,
 *                                   autoMixMode, dump, sessions}
 *   selfTest                        runs the native self-test off the main thread,
 *                                   replies with its report ("ok ..." on success).
 *
 * With the defaults (AutoMix off, dump off) the sink is a pure forwarder, so
 * registering this channel changes nothing about playback.
 */
final class MixerChannel implements MethodChannel.MethodCallHandler {
    static final String NAME = "mine_music/mixer";
    /** Bumped when this channel's contract changes. */
    static final int API_VERSION = 1;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();

    private MixerChannel() {}

    static void register(BinaryMessenger messenger) {
        new MethodChannel(messenger, NAME).setMethodCallHandler(new MixerChannel());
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
                default:
                    result.notImplemented();
            }
        } catch (Throwable t) {
            result.error("MIXER", String.valueOf(t), null);
        }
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
