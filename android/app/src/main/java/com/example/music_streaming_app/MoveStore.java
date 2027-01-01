package com.example.music_streaming_app;

import android.content.ComponentName;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.os.Build;

import com.it_nomads.fluttersecurestorage.FlutterSecureStorage;
import com.it_nomads.fluttersecurestorage.FlutterSecureStorageConfig;
import com.it_nomads.fluttersecurestorage.SecurePreferencesCallback;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Collections;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

import static com.example.music_streaming_app.MoveRules.*;

/** Source state lives outside backup. The only credential on disk is the
 * existing keystore-backed account list. Never put it in a transfer file. */
final class MoveStore {
    static final int FLAGS = Build.VERSION.SDK_INT >= 28
            ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
    private static final FlutterSecureStorageConfig CONFIG =
            new FlutterSecureStorageConfig(Collections.emptyMap());
    private static final String KEY = CONFIG.getSharedPreferencesKeyPrefix() + "_accounts";
    private static final String RECEIPT = "mine.move.receipt";
    final Context context;
    final PackageManager pm;
    final boolean bridge;
    final File root;
    final SharedPreferences secure;

    MoveStore(Context context) {
        this.context = context;
        pm = context.getPackageManager();
        bridge = OLD.equals(context.getPackageName());
        root = new File(context.getNoBackupFilesDir(), "move");
        secure = context.getSharedPreferences(CONFIG.getEffectiveDataPrefsName(), 0);
    }

    static String hex(byte[] data) throws Exception {
        StringBuilder text = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(data)) {
            text.append(Integer.toHexString(256 + (b & 255)).substring(1));
        }
        return text.toString();
    }

    static String signer(PackageInfo info) throws Exception {
        Signature[] signatures = Build.VERSION.SDK_INT >= 28
                ? info.signingInfo.getApkContentsSigners() : info.signatures;
        if (signatures == null || signatures.length != 1) throw new SecurityException();
        return hex(signatures[0].toByteArray());
    }

    String signer(String id) throws Exception {
        return signer(pm.getPackageInfo(id, FLAGS));
    }

    String peer() { return bridge ? APP : OLD; }

    boolean trusted() {
        try {
            PackageInfo peer = pm.getPackageInfo(peer(), FLAGS);
            return (!bridge || peer.versionCode >= 110)
                    && signer(context.getPackageName()).equals(signer(peer));
        } catch (Exception ignored) {
            return false;
        }
    }

    String receipt() { return secure.getString(RECEIPT, null); }

    void browser(boolean enabled) {
        for (String name : new String[]{"AudioService", "MediaButtonReceiver"}) {
            ComponentName component = new ComponentName(context, "com.ryanheise.audioservice." + name);
            int state = enabled ? PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
                    : PackageManager.COMPONENT_ENABLED_STATE_DISABLED;
            if (pm.getComponentEnabledSetting(component) != state) {
                pm.setComponentEnabledSetting(component, state, PackageManager.DONT_KILL_APP);
            }
        }
    }

    // Called before a phone or a headless engine reads credentials.
    String launch() {
        synchronized (MoveStore.class) {
            if (!bridge) return trusted() && !new File(root, "done").exists() ? "offer" : "";
            if (receipt() != null) {
                clear();
                if (trusted()) {
                    browser(false);
                    return "moved";
                }
                secure.edit().remove(RECEIPT).commit();
                browser(true);
            }
            if (live() && trusted()) return "waiting";
            clear();
            return "";
        }
    }

    void clear() {
        File[] files = root.listFiles();
        if (files != null) for (File f : files) f.delete();
        root.delete();
    }

    // A fresh consent after a change of account or of build is required.
    private String stamp() throws Exception {
        String blob = secure.getString(KEY, "");
        return hex(blob.getBytes(StandardCharsets.UTF_8)) + "-"
                + pm.getPackageInfo(OLD, 0).lastUpdateTime;
    }

    File token() {
        try {
            return new File(root, "ready-" + stamp());
        } catch (Exception e) {
            throw new SecurityException();
        }
    }

    boolean live() {
        return MoveRules.live(System.currentTimeMillis(), token().lastModified(), receipt());
    }

    void seal(boolean signedIn) throws Exception {
        SharedPreferences prefs = context.getSharedPreferences("FlutterSharedPreferences", 0);
        if (!bridge || receipt() != null || signedIn != secure.contains(KEY)
                || prefs.contains("flutter.youtube_account_sessions_v2")
                || prefs.contains("flutter.youtube_cookies") || !token().createNewFile()) {
            throw new IOException();
        }
    }

    // Called on a Binder worker only. Default Android options, with no reset
    // on failure. No decoding or exporting the Android keystore key.
    String accounts() throws Exception {
        if (!secure.contains(KEY)) return null;
        FlutterSecureStorage store = new FlutterSecureStorage(context);
        CountDownLatch ready = new CountDownLatch(1);
        store.initialize(CONFIG, new SecurePreferencesCallback<Void>() {
            public void onSuccess(Void result) { ready.countDown(); }
            public void onError(Exception ignored) {}
        });
        if (!ready.await(10, TimeUnit.SECONDS)) throw new IOException();
        String value = store.read(KEY);
        if (value == null || !live()) throw new IOException();
        return value;
    }

    // The receipt and local sign-out share one durable edit. A lost Binder
    // reply can be reconciled without opening the snapshot again.
    void confirm(String session) throws Exception {
        if (!live() || !secure.edit().putString(RECEIPT, session).remove(KEY).commit()) {
            throw new IOException();
        }
        clear();
        browser(false);
        MoveChannel.retired();
    }
}
