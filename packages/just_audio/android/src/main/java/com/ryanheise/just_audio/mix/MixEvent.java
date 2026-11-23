package com.ryanheise.just_audio.mix;

import androidx.annotation.Nullable;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;

/**
 * Something the sink tells the app about one mix: {@code started} (the renderer took over),
 * {@code handoff} (the mix reached the plan's handoff time), {@code done} (the stream is back in
 * pass-through) and {@code aborted} (it was cut short, with a reason). Raised on the playback
 * thread; listeners must hand off quickly.
 */
public final class MixEvent {
    public static final String STARTED = "started";
    public static final String HANDOFF = "handoff";
    public static final String DONE = "done";
    public static final String ABORTED = "aborted";

    public final String type;
    public final int sessionId;
    public final String id;
    @Nullable public final String reason;
    public final Map<String, Object> info;

    MixEvent(String type, int sessionId, String id, @Nullable String reason, @Nullable Map<String, Object> info) {
        this.type = type;
        this.sessionId = sessionId;
        this.id = id;
        this.reason = reason;
        this.info = info == null ? Collections.<String, Object>emptyMap() : new HashMap<>(info);
    }

    @Override
    public String toString() {
        return type + "(" + id + (reason == null ? "" : ", " + reason) + ")";
    }

    public interface Listener {
        void onMixEvent(MixEvent event);
    }
}
