package com.example.music_streaming_app.lockscreen;

import android.app.Activity;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.support.v4.media.MediaMetadataCompat;
import android.support.v4.media.session.MediaControllerCompat;
import android.support.v4.media.session.PlaybackStateCompat;
import android.util.DisplayMetrics;
import android.view.View;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowManager;

import com.example.music_streaming_app.lockscreen.LockScreenRules.Playback;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * The player over the lock screen. It never dismisses the keyguard and opens nothing else of the
 * app: swiping up, Back or the home gesture leave it for the ordinary lock screen. Everything here
 * stops when the screen does.
 */
public final class LockScreenActivity extends Activity implements LockPlayerView.Actions {
    private static final long TICK_MS = 500L;
    /** How long a new song's picture is waited for before the old one gives way to none. */
    private static final long ART_PATIENCE_MS = 6_000L;
    /** A stop this long with the screen on means the listener left, not that the screen is waking. */
    private static final long LEFT_AFTER_MS = 600L;
    private static final int COVER_MAX_PX = 1080;
    /** audio_service's metadata key for the picture it downloaded. */
    private static final String ART_FILE = "artCacheFile";

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final ExecutorService artExecutor = Executors.newSingleThreadExecutor();
    private LockScreenController controller;
    private LockPlayerView view;
    private boolean started;
    private boolean watchingTime;
    private String artKey = "";
    private int artRequest;

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (!ticking()) return;
            showPosition();
            handler.postDelayed(this, TICK_MS);
        }
    };

    private final Runnable lyricStep = () -> showLyricLine(true);

    private final Runnable noArtComing = () -> view.backdrop.showArt(LockArt.BLANK);

    private final Runnable leaveIfStillHidden = () -> {
        if (!started && interactive()) leave();
    };

    private final BroadcastReceiver timeReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            view.showClock();
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        controller = LockScreenController.get(this);
        if (controller.media() == null) {
            finishAndRemoveTask();
            return;
        }
        showOverKeyguard();
        view = new LockPlayerView(this, this);
        setContentView(view);
        drawEdgeToEdge();
        controller.attachActivity(this);
    }

    @SuppressWarnings("deprecation")
    private void showOverKeyguard() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true);
        } else {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED);
        }
    }

    @SuppressWarnings("deprecation")
    private void drawEdgeToEdge() {
        final Window window = getWindow();
        window.setStatusBarColor(0);
        window.setNavigationBarColor(0);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.setStatusBarContrastEnforced(false);
            window.setNavigationBarContrastEnforced(false);
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            final WindowManager.LayoutParams attributes = window.getAttributes();
            attributes.layoutInDisplayCutoutMode =
                    WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
            window.setAttributes(attributes);
        }
        window.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        view.setOnApplyWindowInsetsListener((v, insets) -> {
            int top = insets.getSystemWindowInsetTop();
            int bottom = insets.getSystemWindowInsetBottom();
            int side = 0;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && insets.getDisplayCutout() != null) {
                top = Math.max(top, insets.getDisplayCutout().getSafeInsetTop());
                bottom = Math.max(bottom, insets.getDisplayCutout().getSafeInsetBottom());
                side = Math.max(insets.getDisplayCutout().getSafeInsetLeft(),
                        insets.getDisplayCutout().getSafeInsetRight());
            }
            view.setInsets(top, bottom, side);
            return insets;
        });
    }

    @Override
    protected void onStart() {
        super.onStart();
        if (view == null) return;
        started = true;
        handler.removeCallbacks(leaveIfStillHidden);
        view.reset();
        watchTime();
        refresh();
        // The screen can be back before its broadcast is: a player no longer wanted (paused
        // long ago) leaves now rather than after it has been looked at.
        if (interactive()) controller.recheck();
    }

    @Override
    protected void onResume() {
        super.onResume();
        // Unlocked before this could appear: the listener is already past the lock screen.
        if (view != null && interactive() && !controller.keyguardLocked()) leave();
    }

    @Override
    protected void onStop() {
        super.onStop();
        if (view == null) return;
        started = false;
        stopTicking();
        unwatchTime();
        view.lyrics.settle();
        if (!isFinishing() && !isChangingConfigurations()) {
            handler.postDelayed(leaveIfStillHidden, LEFT_AFTER_MS);
        }
    }

    @Override
    protected void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        artExecutor.shutdownNow();
        if (controller != null) controller.detachActivity(this);
        super.onDestroy();
    }

    // ── Told by the controller ────────────────────────────────────────────

    /** The screen went on or off. */
    void onScreen(boolean on) {
        if (!started) return;
        if (on) {
            view.showClock();
            onPlaybackChanged();
        } else {
            stopTicking();
        }
    }

    void onPlaybackChanged() {
        if (!started) return;
        view.setPlaying(controller.playback() == Playback.PLAYING);
        showPosition();
        stopTicking();
        if (ticking()) handler.postDelayed(tick, TICK_MS);
        showLyricLine(true);
    }

    void onSongChanged() {
        if (!started) return;
        final MediaMetadataCompat metadata = metadata();
        final String id = string(metadata, MediaMetadataCompat.METADATA_KEY_MEDIA_ID);
        view.setSong(string(metadata, MediaMetadataCompat.METADATA_KEY_TITLE),
                string(metadata, MediaMetadataCompat.METADATA_KEY_ARTIST));
        showArt(metadata, id);
        onLyricsChanged();
        showPosition();
    }

    void onLyricsChanged() {
        if (!started) return;
        final MediaMetadataCompat metadata = metadata();
        final LyricLines lines = controller.lyrics();
        final boolean mine = lines.matches(
                string(metadata, MediaMetadataCompat.METADATA_KEY_MEDIA_ID),
                string(metadata, MediaMetadataCompat.METADATA_KEY_TITLE),
                string(metadata, MediaMetadataCompat.METADATA_KEY_ARTIST));
        view.setLyricsAvailable(mine);
        if (mine) view.lyrics.setLines(lines);
        view.setLyricsOpen(mine && controller.lyricsOpen, view.isAttachedToWindow());
        showLyricLine(false);
    }

    private void refresh() {
        view.showClock();
        onSongChanged();
        onPlaybackChanged();
    }

    // ── Position and lyrics ───────────────────────────────────────────────

    private boolean interactive() {
        final PowerManager power = (PowerManager) getSystemService(Context.POWER_SERVICE);
        return power == null || power.isInteractive();
    }

    private boolean ticking() {
        return started && controller.playback() == Playback.PLAYING && interactive();
    }

    private void stopTicking() {
        handler.removeCallbacks(tick);
        handler.removeCallbacks(lyricStep);
    }

    private MediaMetadataCompat metadata() {
        final MediaControllerCompat media = controller.media();
        return media == null ? null : media.getMetadata();
    }

    private static String string(MediaMetadataCompat metadata, String key) {
        final String value = metadata == null ? null : metadata.getString(key);
        return value == null ? "" : value;
    }

    private long duration() {
        final MediaMetadataCompat metadata = metadata();
        return metadata == null ? 0 : metadata.getLong(MediaMetadataCompat.METADATA_KEY_DURATION);
    }

    /** Where the song is now: the session's last reading, carried forward by its clock. */
    private long position() {
        final MediaControllerCompat media = controller.media();
        final PlaybackStateCompat state = media == null ? null : media.getPlaybackState();
        if (state == null) return 0;
        long position = state.getPosition();
        if (state.getState() == PlaybackStateCompat.STATE_PLAYING) {
            position += (long) ((SystemClock.elapsedRealtime() - state.getLastPositionUpdateTime())
                    * state.getPlaybackSpeed());
        }
        final long duration = duration();
        return Math.max(0, duration > 0 ? Math.min(position, duration) : position);
    }

    private void showPosition() {
        view.setPosition(position(), duration());
    }

    /** Shows the line being sung and comes back when the next one starts. */
    private void showLyricLine(boolean animated) {
        handler.removeCallbacks(lyricStep);
        if (!started || !controller.lyricsOpen) return;
        final LyricLines lines = controller.lyrics();
        final long position = position();
        view.lyrics.setIndex(lines.indexAt(position), animated);
        if (!ticking()) return;
        final long wait = lines.msUntilNextLine(position);
        final MediaControllerCompat media = controller.media();
        final PlaybackStateCompat state = media == null ? null : media.getPlaybackState();
        final float speed = state == null || state.getPlaybackSpeed() <= 0 ? 1f : state.getPlaybackSpeed();
        if (wait >= 0) handler.postDelayed(lyricStep, Math.max(30L, (long) (wait / speed)));
    }

    // ── The picture ───────────────────────────────────────────────────────

    private void showArt(MediaMetadataCompat metadata, String id) {
        final String file = metadata == null ? null : metadata.getString(ART_FILE);
        final Bitmap bitmap = metadata == null || file != null
                ? null : metadata.getBitmap(MediaMetadataCompat.METADATA_KEY_ALBUM_ART);
        final boolean expected = metadata != null
                && metadata.getString(MediaMetadataCompat.METADATA_KEY_DISPLAY_ICON_URI) != null;
        final String source = file != null ? "file:" + file
                : bitmap != null ? "bitmap" : expected ? "coming" : "none";
        final String key = id + "|" + source;
        if (key.equals(artKey)) return;
        // The same song told again without its picture keeps the picture it has.
        if (file == null && bitmap == null && artKey.startsWith(id + "|file:")) return;
        artKey = key;
        final int request = ++artRequest;
        handler.removeCallbacks(noArtComing);
        if (file == null && bitmap == null) {
            if (expected) {
                handler.postDelayed(noArtComing, ART_PATIENCE_MS);
            } else {
                noArtComing.run();
            }
            return;
        }
        final DisplayMetrics screen = getResources().getDisplayMetrics();
        final int width = Math.min(screen.widthPixels, COVER_MAX_PX);
        final int height = Math.max(1, Math.round(width
                * Math.min(screen.widthPixels, screen.heightPixels * 0.58f) / screen.widthPixels));
        artExecutor.execute(() -> {
            LockArt art = null;
            try {
                final Bitmap picture = file != null ? LockArt.decode(file, width) : bitmap;
                if (picture != null) art = LockArt.from(picture, width, height);
            } catch (RuntimeException | OutOfMemoryError ignored) {
                // A picture that cannot be read is no picture.
            }
            final LockArt ready = art == null ? LockArt.BLANK : art;
            handler.post(() -> {
                // A later song has asked since: this answer is for one that has gone.
                if (request == artRequest && !isDestroyed()) view.backdrop.showArt(ready);
            });
        });
    }

    // ── The clock ─────────────────────────────────────────────────────────

    private void watchTime() {
        if (watchingTime) return;
        final IntentFilter filter = new IntentFilter(Intent.ACTION_TIME_TICK);
        filter.addAction(Intent.ACTION_TIME_CHANGED);
        filter.addAction(Intent.ACTION_TIMEZONE_CHANGED);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(timeReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(timeReceiver, filter);
        }
        watchingTime = true;
    }

    private void unwatchTime() {
        if (!watchingTime) return;
        watchingTime = false;
        unregisterReceiver(timeReceiver);
    }

    // ── The buttons ───────────────────────────────────────────────────────

    private MediaControllerCompat.TransportControls transport() {
        final MediaControllerCompat media = controller.media();
        return media == null ? null : media.getTransportControls();
    }

    @Override
    public void previous() {
        final MediaControllerCompat.TransportControls transport = transport();
        if (transport != null) transport.skipToPrevious();
    }

    @Override
    public void playPause() {
        final MediaControllerCompat.TransportControls transport = transport();
        if (transport == null) return;
        if (controller.playback() == Playback.PLAYING) {
            transport.pause();
        } else {
            transport.play();
        }
    }

    @Override
    public void next() {
        final MediaControllerCompat.TransportControls transport = transport();
        if (transport != null) transport.skipToNext();
    }

    @Override
    public void seekTo(long ms) {
        final MediaControllerCompat.TransportControls transport = transport();
        if (transport != null) transport.seekTo(ms);
    }

    @Override
    public void toggleLyrics() {
        controller.lyricsOpen = !controller.lyricsOpen;
        onLyricsChanged();
    }

    @Override
    public void leave() {
        finishAndRemoveTask();
        overridePendingTransition(0, 0);
    }
}
