package io.github.kespreme.carprobe;

import android.app.Activity;
import android.content.ComponentName;
import android.graphics.BitmapFactory;
import android.media.MediaMetadata;
import android.media.browse.MediaBrowser;
import android.media.session.MediaController;
import android.media.session.PlaybackState;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.util.Log;

import java.io.InputStream;
import java.util.List;

/** Standalone test APK. Exercises the installed service from another UID. */
public final class CarProbe extends Activity {
    private static final String TAG = "MineCarProbe";
    private final Handler main = new Handler();
    private MediaBrowser browser;
    private MediaController session;
    private boolean done;
    private int step;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        main.postDelayed(() -> finishTest("FAIL timeout, step " + step), 45000);
        ComponentName target = new ComponentName(getIntent().getStringExtra("target"),
                "com.ryanheise.audioservice.AudioService");
        browser = new MediaBrowser(this, target, new MediaBrowser.ConnectionCallback() {
            @Override public void onConnectionFailed() { finishTest("FAIL connect"); }
            @Override public void onConnectionSuspended() { finishTest("FAIL disconnected"); }
            @Override public void onConnected() {
                if (browser.getExtras() == null ||
                        !browser.getExtras().getBoolean("android.media.browse.SEARCH_SUPPORTED")) {
                    finishTest("FAIL search extras");
                    return;
                }
                session = new MediaController(CarProbe.this, browser.getSessionToken());
                // 1.4.0 keeps a loaded song playing on a voice-search miss.
                // Observe the message when posted, before the next player tick.
                session.registerCallback(new MediaController.Callback() {
                    @Override public void onPlaybackStateChanged(PlaybackState state) {
                        if (step == 3 && state != null && state.getErrorMessage() != null) {
                            finishTest(state.getState() == PlaybackState.STATE_PLAYING
                                    ? "PASS playback" : "FAIL search state " + state.getState());
                        }
                    }
                });
                load(browser.getRoot());
            }
        }, null);
        browser.connect();
    }

    private void load(String id) {
        browser.subscribe(id, new MediaBrowser.SubscriptionCallback() {
            @Override public void onError(String parent) { finishTest("FAIL " + parent); }
            @Override public void onChildrenLoaded(String parent, List<MediaBrowser.MediaItem> rows) {
                browser.unsubscribe(parent);
                Log.i(TAG, parent + " count " + rows.size());
                if (parent.equals("root")) {
                    if (rows.size() != 4 || !rows.get(0).isBrowsable()) {
                        finishTest("FAIL root");
                        return;
                    }
                    load("downloads");
                } else if (!getIntent().getBooleanExtra("fixture", false)) {
                    finishTest(rows.isEmpty() ? "FAIL no message" : "PASS browse");
                } else if (rows.size() != 3 || !rows.get(1).isPlayable()) {
                    finishTest("FAIL fixture");
                } else {
                    Uri cover = rows.get(1).getDescription().getIconUri();
                    try (InputStream in = getContentResolver().openInputStream(cover)) {
                        if (BitmapFactory.decodeStream(in) == null) throw new Exception();
                    } catch (Exception e) {
                        finishTest("FAIL artwork");
                        return;
                    }
                    Log.i(TAG, "cover decoded");
                    session.getTransportControls().playFromMediaId(rows.get(1).getMediaId(), null);
                    main.postDelayed(CarProbe.this::check, 300);
                }
            }
        });
    }

    private void check() {
        if (done) return;
        PlaybackState state = session.getPlaybackState();
        MediaMetadata meta = session.getMetadata();
        if (state != null && state.getState() == PlaybackState.STATE_ERROR) {
            finishTest("FAIL error");
            return;
        }
        if (state != null && meta != null && state.getState() == PlaybackState.STATE_PLAYING &&
                session.getQueue() != null && !session.getQueue().isEmpty()) {
            String title = meta.getString(MediaMetadata.METADATA_KEY_TITLE);
            Log.i(TAG, "step " + step + " title " + title + " index " + state.getActiveQueueItemId()
                    + " queue " + session.getQueue().size() + " actions " + state.getCustomActions().size());
            String art = meta.getString(MediaMetadata.METADATA_KEY_ALBUM_ART_URI);
            if (step == 0 && "Fixture 2".equals(title) && session.getQueue().size() == 3 &&
                    "Test".equals(meta.getString(MediaMetadata.METADATA_KEY_ARTIST)) &&
                    meta.getLong(MediaMetadata.METADATA_KEY_DURATION) > 0 &&
                    state.getLastPositionUpdateTime() > 0 && art != null && art.startsWith("content://") &&
                    state.getActiveQueueItemId() == 1 && state.getCustomActions().size() >= 3) {
                step++;
                session.getTransportControls().skipToQueueItem(2);
            } else if (step == 1 && "Fixture 3".equals(title)) {
                step++;
                Bundle extras = new Bundle();
                extras.putString("android.intent.extra.title", "Fixture 1");
                session.getTransportControls().playFromSearch("Fixture", extras);
            } else if (step == 2 && "Fixture 1".equals(title)) {
                // Metadata can arrive before the previous track's playback
                // state has been replaced. Wait for this selection to settle.
                if (state.getActiveQueueItemId() == 0 && state.getPosition() > 0) {
                    step++;
                    main.postDelayed(() -> session.getTransportControls()
                            .playFromSearch("No such song", null), 800);
                }
            }
        }
        main.postDelayed(this::check, 400);
    }

    private void finishTest(String result) {
        if (done) return;
        done = true;
        Log.i(TAG, result);
        main.removeCallbacksAndMessages(null);
        if (session != null) session.getTransportControls().stop();
        browser.disconnect();
        finish();
    }
}
