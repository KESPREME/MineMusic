package com.example.music_streaming_app.lockscreen;

import android.app.KeyguardManager;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.AudioPlaybackConfiguration;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import android.support.v4.media.MediaBrowserCompat;
import android.support.v4.media.MediaMetadataCompat;
import android.support.v4.media.session.MediaControllerCompat;
import android.support.v4.media.session.PlaybackStateCompat;
import android.util.Log;

import com.example.music_streaming_app.lockscreen.LockScreenRules.Playback;

/**
 * Watches the screen while the player service lives and decides when the lock screen player appears
 * and leaves. One per process, main thread only. It holds no wake lock and never turns the screen on.
 */
final class LockScreenController {
    private static final String TAG = "LockScreen";
    private static final String SERVICE = "com.ryanheise.audioservice.AudioService";
    /** A second start this soon after one is the same appearance. */
    private static final long LAUNCH_SETTLE_MS = 1_000L;

    private static LockScreenController instance;

    static LockScreenController get(Context context) {
        if (instance == null) instance = new LockScreenController(context.getApplicationContext());
        return instance;
    }

    private final Context app;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private boolean enabled;
    private boolean showWhilePaused;
    private MediaBrowserCompat connecting;
    private MediaControllerCompat media;
    private boolean watchingScreen;
    private Playback playback = Playback.STOPPED;
    private long playbackSinceMs;
    private long launchedAtMs;
    private LockScreenActivity activity;
    private LyricLines lyrics = LyricLines.EMPTY;
    /** Whether the listener left the lyrics open; remembered from one wake to the next. */
    boolean lyricsOpen;

    private final Runnable closeCheck = this::scheduleClose;

    private final BroadcastReceiver screenReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            final String action = intent.getAction();
            if (Intent.ACTION_USER_PRESENT.equals(action)) {
                close();
            } else if (Intent.ACTION_SCREEN_OFF.equals(action)) {
                if (activity != null) activity.onScreen(false);
                // Also brings forward one that is alive behind the lock screen.
                show(true);
            } else if (Intent.ACTION_SCREEN_ON.equals(action)) {
                if (activity == null) {
                    show(false);
                } else {
                    activity.onScreen(true);
                    recheck();
                }
            }
        }
    };

    private final MediaControllerCompat.Callback mediaCallback = new MediaControllerCompat.Callback() {
        @Override
        public void onPlaybackStateChanged(PlaybackStateCompat state) {
            noteState(state);
            if (activity != null) activity.onPlaybackChanged();
            scheduleClose();
        }

        @Override
        public void onMetadataChanged(MediaMetadataCompat metadata) {
            if (activity != null) activity.onSongChanged();
        }

        @Override
        public void onSessionDestroyed() {
            detach();
        }
    };

    private LockScreenController(Context app) {
        this.app = app;
    }

    // ── Settings ──────────────────────────────────────────────────────────

    void configure(boolean on, boolean whilePaused) {
        enabled = on;
        showWhilePaused = whilePaused;
        if (on) {
            attach();
            scheduleClose();
        } else {
            lyrics = LyricLines.EMPTY;
            detach();
        }
    }

    boolean accessGranted() {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(app);
    }

    void setLyrics(LyricLines lines) {
        lyrics = lines;
        if (activity != null) activity.onLyricsChanged();
    }

    LyricLines lyrics() {
        return lyrics;
    }

    MediaControllerCompat media() {
        return media;
    }

    Playback playback() {
        return playback;
    }

    // ── The session ───────────────────────────────────────────────────────

    /**
     * Takes the session token from our own player service. The browser is only the way to the token:
     * it lets go at once, so the lock screen never keeps the service alive.
     */
    private void attach() {
        if (media != null || connecting != null) return;
        final MediaBrowserCompat.ConnectionCallback callback = new MediaBrowserCompat.ConnectionCallback() {
            @Override
            public void onConnected() {
                final MediaBrowserCompat browser = connecting;
                if (browser == null) return;
                connecting = null;
                try {
                    media = new MediaControllerCompat(app, browser.getSessionToken());
                    media.registerCallback(mediaCallback, handler);
                    noteState(media.getPlaybackState());
                    watchScreen();
                } catch (Exception e) {
                    Log.w(TAG, "No media session", e);
                    media = null;
                }
                browser.disconnect();
            }

            @Override
            public void onConnectionFailed() {
                connecting = null;
            }

            @Override
            public void onConnectionSuspended() {
                connecting = null;
            }
        };
        try {
            connecting = new MediaBrowserCompat(app, new ComponentName(app, SERVICE), callback, null);
            connecting.connect();
        } catch (Exception e) {
            Log.w(TAG, "Could not reach the player service", e);
            connecting = null;
        }
    }

    private void detach() {
        handler.removeCallbacks(closeCheck);
        if (connecting != null) {
            connecting.disconnect();
            connecting = null;
        }
        if (media != null) {
            media.unregisterCallback(mediaCallback);
            media = null;
        }
        unwatchScreen();
        playback = Playback.STOPPED;
        close();
    }

    private void noteState(PlaybackStateCompat state) {
        final int code = state == null ? LockScreenRules.STATE_NONE : state.getState();
        final Playback next = LockScreenRules.playbackOf(code, playback);
        if (next != playback) {
            playback = next;
            playbackSinceMs = SystemClock.elapsedRealtime();
        }
    }

    // ── The screen ────────────────────────────────────────────────────────

    private void watchScreen() {
        if (watchingScreen) return;
        final IntentFilter filter = new IntentFilter(Intent.ACTION_SCREEN_OFF);
        filter.addAction(Intent.ACTION_SCREEN_ON);
        filter.addAction(Intent.ACTION_USER_PRESENT);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            app.registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            app.registerReceiver(screenReceiver, filter);
        }
        watchingScreen = true;
    }

    private void unwatchScreen() {
        if (!watchingScreen) return;
        watchingScreen = false;
        app.unregisterReceiver(screenReceiver);
    }

    boolean keyguardLocked() {
        final KeyguardManager keyguard = (KeyguardManager) app.getSystemService(Context.KEYGUARD_SERVICE);
        return keyguard != null && keyguard.isKeyguardLocked();
    }

    private boolean inCall() {
        final AudioManager audio = (AudioManager) app.getSystemService(Context.AUDIO_SERVICE);
        return audio != null && audio.getMode() != AudioManager.MODE_NORMAL;
    }

    /** An alarm or a ringtone has the screen; the player must not be put over it. */
    private boolean alarmSounding() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false;
        final AudioManager audio = (AudioManager) app.getSystemService(Context.AUDIO_SERVICE);
        if (audio == null) return false;
        for (AudioPlaybackConfiguration config : audio.getActivePlaybackConfigurations()) {
            final int usage = config.getAudioAttributes().getUsage();
            if (usage == AudioAttributes.USAGE_ALARM
                    || usage == AudioAttributes.USAGE_NOTIFICATION_RINGTONE) {
                return true;
            }
        }
        return false;
    }

    private void show(boolean screenGoingOff) {
        if (media == null) return;
        final long now = SystemClock.elapsedRealtime();
        final LockScreenRules.Conditions c = new LockScreenRules.Conditions();
        c.enabled = enabled;
        c.overlayGranted = accessGranted();
        c.keyguardLocked = keyguardLocked();
        c.inCall = inCall();
        c.alarmSounding = alarmSounding();
        c.alreadyShowing = !screenGoingOff && launchedAtMs != 0 && now - launchedAtMs < LAUNCH_SETTLE_MS;
        c.showWhilePaused = showWhilePaused;
        c.playback = playback;
        if (!LockScreenRules.shouldShow(c)) return;
        launchedAtMs = now;
        try {
            app.startActivity(new Intent(app, LockScreenActivity.class)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                            | Intent.FLAG_ACTIVITY_NO_ANIMATION
                            | Intent.FLAG_ACTIVITY_NO_USER_ACTION));
        } catch (Exception e) {
            // Some phones refuse a start from the background whatever is granted.
            Log.w(TAG, "The player could not be shown", e);
        }
    }

    /** The screen came back with the player already up: is it still wanted? */
    private void recheck() {
        if (!keyguardLocked() || inCall()) {
            close();
        } else {
            scheduleClose();
        }
    }

    private void scheduleClose() {
        handler.removeCallbacks(closeCheck);
        if (activity == null) return;
        final long wait = LockScreenRules.closeInMs(enabled, accessGranted(), showWhilePaused,
                playback, playbackSinceMs, SystemClock.elapsedRealtime());
        if (wait == 0L) {
            close();
        } else if (wait > 0L) {
            handler.postDelayed(closeCheck, wait);
        }
    }

    // ── The activity ──────────────────────────────────────────────────────

    void attachActivity(LockScreenActivity shown) {
        activity = shown;
        scheduleClose();
    }

    void detachActivity(LockScreenActivity gone) {
        if (activity != gone) return;
        activity = null;
        launchedAtMs = 0;
        handler.removeCallbacks(closeCheck);
    }

    private void close() {
        final LockScreenActivity shown = activity;
        if (shown == null) return;
        activity = null;
        launchedAtMs = 0;
        handler.removeCallbacks(closeCheck);
        shown.finishAndRemoveTask();
    }
}
