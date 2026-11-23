package com.ryanheise.just_audio.mix;

import java.util.Arrays;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Process-wide AutoMix switches and the registry of live {@link MixAudioSink}s.
 *
 * <p>Two flags, both off at start-up, both set from the {@code mine_music/mixer}
 * channel (the app side, MixerChannel.java):
 *
 * <ul>
 *   <li><b>AutoMix mode</b>: while on, every sink reports offload unsupported so
 *       ExoPlayer decodes to PCM and the renderer can see the samples. It takes
 *       effect from the next stream configuration; the stream that is playing
 *       when the flag flips keeps the path it was configured with.
 *   <li><b>Dump</b>: debug only, writes what each sink receives to
 *       {@code <cache>/mixdump} (see {@link PcmDump}).
 * </ul>
 *
 * <p>With both off a sink is a pure forwarder: playback is byte-identical to
 * stock just_audio.
 */
public final class MixControl {
    private static volatile boolean autoMixMode;
    private static volatile boolean dump;

    /** Audio session id -> its sink. A player's session id is also what Dart reads
     *  as {@code AudioPlayer.androidAudioSessionId}. */
    private static final ConcurrentHashMap<Integer, MixAudioSink> sinks = new ConcurrentHashMap<>();

    private MixControl() {}

    public static boolean isAutoMixMode() {
        return autoMixMode;
    }

    public static void setAutoMixMode(boolean on) {
        autoMixMode = on;
    }

    public static boolean isDump() {
        return dump;
    }

    /** Turning the dump off closes any open dump file on every sink right away. */
    public static void setDump(boolean on) {
        dump = on;
        for (MixAudioSink sink : sinks.values()) {
            sink.onDumpSwitched(on);
        }
    }

    private static volatile MixEvent.Listener eventListener;

    /** Where the sinks report mix events (the app's channel), or null. */
    public static void setEventListener(MixEvent.Listener listener) {
        eventListener = listener;
    }

    static void emit(MixEvent event) {
        MixEvent.Listener l = eventListener;
        if (l == null) return;
        try {
            l.onMixEvent(event);
        } catch (Throwable ignored) {
            // a listener must never reach the playback thread
        }
    }

    /**
     * Hands an armed mix to the sink of {@code audioSessionId}. False (and the caller keeps
     * ownership of the renderer) when there is no such sink or it cannot take a mix now.
     */
    public static boolean arm(int audioSessionId, MixArm arm) {
        MixAudioSink sink = sinks.get(audioSessionId);
        return sink != null && sink.arm(arm);
    }

    /** What a mix would need from the sink of {@code audioSessionId}, or null when it cannot take one. */
    static MixAudioSink.ArmInfo armInfo(int audioSessionId) {
        MixAudioSink sink = sinks.get(audioSessionId);
        return sink == null ? null : sink.armInfo();
    }

    /** Asks the sink of {@code audioSessionId} to abandon its mix (a no-op without one). */
    public static void abort(int audioSessionId, String reason) {
        MixAudioSink sink = sinks.get(audioSessionId);
        if (sink != null) sink.requestAbort(reason);
    }

    /** The sink playing in {@code audioSessionId}, or null. */
    public static MixAudioSink sinkFor(int audioSessionId) {
        return sinks.get(audioSessionId);
    }

    /** Snapshot of the audio session ids that currently have a sink, sorted. */
    public static int[] sessionIds() {
        Integer[] boxed = sinks.keySet().toArray(new Integer[0]);
        int[] ids = new int[boxed.length];
        for (int i = 0; i < boxed.length; i++) ids[i] = boxed[i];
        Arrays.sort(ids);
        return ids;
    }

    static void register(int audioSessionId, MixAudioSink sink) {
        sinks.put(audioSessionId, sink);
    }

    /** Removes the entry only if it still points at {@code sink}. */
    static void unregister(int audioSessionId, MixAudioSink sink) {
        sinks.remove(audioSessionId, sink);
    }
}
