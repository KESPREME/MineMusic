package com.ryanheise.just_audio.mix;

import java.util.Arrays;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;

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

    /** The players' own ears on the same events, beside the app's: see {@link PositionClock}. */
    private static final CopyOnWriteArrayList<MixEvent.Listener> observers = new CopyOnWriteArrayList<>();

    /** Called on the playback thread: hand off quickly. */
    public static void addObserver(MixEvent.Listener observer) {
        observers.add(observer);
    }

    public static void removeObserver(MixEvent.Listener observer) {
        observers.remove(observer);
    }

    static void emit(MixEvent event) {
        deliver(eventListener, event);
        for (MixEvent.Listener observer : observers) {
            deliver(observer, event);
        }
    }

    private static void deliver(MixEvent.Listener l, MixEvent event) {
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

    /** Whether a sink is registered for {@code audioSessionId} (in any state). */
    static boolean hasSink(int audioSessionId) {
        return sinks.containsKey(audioSessionId);
    }

    /**
     * Like {@link #armInfo} but waits, up to {@code maxWaitMs}, for a sink that is busy going back to
     * PASS: an abort is only a request until the playback thread applies it, and after a {@code reset()}
     * the pipeline exists again only at the next {@code configure}.
     */
    static MixAudioSink.ArmInfo awaitArmInfo(int audioSessionId, long maxWaitMs) {
        final long deadline = System.nanoTime() + Math.max(0, maxWaitMs) * 1_000_000L;
        for (;;) {
            final MixAudioSink sink = sinks.get(audioSessionId);
            if (sink == null) return null; // nothing will change that by waiting
            final MixAudioSink.ArmInfo info = sink.armInfo();
            if (info != null) return info;
            if (System.nanoTime() >= deadline) return null;
            try {
                Thread.sleep(5);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                return null;
            }
        }
    }

    /** Asks the sink of {@code audioSessionId} to abandon its mix (a no-op without one). */
    public static void abort(int audioSessionId, String reason) {
        MixAudioSink sink = sinks.get(audioSessionId);
        if (sink != null) sink.requestAbort(reason);
    }

    private static final java.util.concurrent.atomic.AtomicInteger arming =
            new java.util.concurrent.atomic.AtomicInteger();

    static void armingStarted() {
        arming.incrementAndGet();
    }

    static void armingDone() {
        arming.decrementAndGet();
    }

    /**
     * Whether a native mix is being prepared (the incoming region decoded, the renderer opened), or
     * any sink is armed or rendering one. Work that must not compete with a mix for the CPU (the
     * beat analysis) checks this before it starts and between its steps.
     */
    public static boolean isMixBusy() {
        if (arming.get() > 0) return true;
        for (MixAudioSink sink : sinks.values()) {
            if (sink.isMixActive()) return true;
        }
        return false;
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
