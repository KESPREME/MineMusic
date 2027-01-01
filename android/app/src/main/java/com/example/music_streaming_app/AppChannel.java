package com.example.music_streaming_app;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.StatFs;
import android.provider.Settings;
import android.view.accessibility.AccessibilityManager;

import androidx.annotation.NonNull;
import androidx.core.content.FileProvider;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The few host answers the Dart side cannot get for itself: the installed
 * version, the ABIs, "may this app install APKs", the install hand-off, moving
 * the task to the background instead of finishing it, how hot the phone is
 * ("thermalStatus", then "thermalChanged" pushed to Dart; see thermal_service.dart),
 * whether a screen reader explores by touch ("screenReader", then
 * "screenReaderChanged"; see screen_reader.dart), and the wallpaper's colours
 * ("systemPalette").
 *
 * Every method is defensive; nothing here is allowed to throw into Dart.
 */
final class AppChannel implements MethodChannel.MethodCallHandler {
    static final String NAME = "mine_music/app";

    /** The only folder an APK may be installed from (matches update_file_paths.xml). */
    private static final String UPDATES_DIR = "updates";

    private final Activity activity;
    private final MethodChannel channel;

    /** Non-null while this activity listens to the OS for thermal changes. */
    private PowerManager.OnThermalStatusChangedListener thermalListener;

    /** Non-null while this activity listens for a screen reader. */
    private AccessibilityManager.TouchExplorationStateChangeListener readerListener;

    private AppChannel(Activity activity, MethodChannel channel) {
        this.activity = activity;
        this.channel = channel;
    }

    static AppChannel register(Activity activity, BinaryMessenger messenger) {
        MethodChannel channel = new MethodChannel(messenger, NAME);
        AppChannel handler = new AppChannel(activity, channel);
        channel.setMethodCallHandler(handler);
        handler.watchThermalStatus();
        handler.watchScreenReader();
        return handler;
    }

    /** The activity is going away: stop listening, so nothing outlives it. */
    void dispose() {
        unwatchScreenReader();
        PowerManager.OnThermalStatusChangedListener listener = thermalListener;
        thermalListener = null;
        if (listener == null) return;
        try {
            PowerManager power = (PowerManager) activity.getSystemService(Context.POWER_SERVICE);
            if (power != null) power.removeThermalStatusListener(listener);
        } catch (Throwable ignored) {
        }
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        try {
            switch (call.method) {
                case "moveToBack":
                    result.success(activity.moveTaskToBack(true));
                    break;
                case "appInfo":
                    result.success(appInfo());
                    break;
                case "thermalStatus":
                    result.success(thermalStatus());
                    break;
                case "screenReader":
                    result.success(accessibility().isTouchExplorationEnabled());
                    break;
                case "systemPalette":
                    result.success(systemPalette());
                    break;
                case "canInstall":
                    result.success(canInstall());
                    break;
                case "openInstallSettings":
                    openInstallSettings();
                    result.success(null);
                    break;
                case "install":
                    result.success(install(call.<String>argument("path")));
                    break;
                case "checkApk":
                    checkApk(call.<String>argument("path"), result);
                    break;
                case "freeBytes":
                    result.success(new StatFs(call.<String>argument("path")).getAvailableBytes());
                    break;
                default:
                    result.notImplemented();
            }
        } catch (Throwable t) {
            result.error("APP", String.valueOf(t), null);
        }
    }

    private Map<String, Object> appInfo() throws PackageManager.NameNotFoundException {
        PackageManager pm = activity.getPackageManager();
        PackageInfo info = pm.getPackageInfo(activity.getPackageName(), 0);
        Map<String, Object> m = new HashMap<>();
        m.put("versionName", info.versionName == null ? "0.0.0" : info.versionName);
        m.put("versionCode", versionCodeOf(info));
        m.put("packageName", activity.getPackageName());
        m.put("sdkInt", Build.VERSION.SDK_INT);
        m.put("lastUpdateTime", info.lastUpdateTime);
        m.put("firstInstallTime", info.firstInstallTime);
        List<String> abis = new ArrayList<>();
        for (String abi : Build.SUPPORTED_ABIS) {
            abis.add(abi);
        }
        m.put("abis", abis);
        return m;
    }

    /**
     * Android 12's wallpaper ramps (system_accent1..3, system_neutral1..2),
     * each shade 0 to 1000 in order. Null below Android 12.
     */
    private Map<String, Object> systemPalette() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null;
        String[] ramps = {"accent1", "accent2", "accent3", "neutral1", "neutral2"};
        int[] shades = {0, 10, 50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 1000};
        Map<String, Object> m = new HashMap<>();
        for (String ramp : ramps) {
            int[] colors = new int[shades.length];
            for (int i = 0; i < shades.length; i++) {
                int id = activity.getResources().getIdentifier(
                        "system_" + ramp + "_" + shades[i], "color", "android");
                if (id == 0) return null;
                colors[i] = activity.getColor(id);
            }
            m.put(ramp, colors);
        }
        return m;
    }

    /**
     * PowerManager.THERMAL_STATUS_*: 0 (none) to 6 (shutdown). Android below 10
     * has no such API, and "none" is the honest answer there.
     */
    private int thermalStatus() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return 0;
        PowerManager power = (PowerManager) activity.getSystemService(Context.POWER_SERVICE);
        return power == null ? 0 : power.getCurrentThermalStatus();
    }

    /**
     * Pushes every change to Dart, and the current status once now: Dart reads
     * the status itself when it starts, but it can outlive this activity (the
     * audio service keeps the engine), and then this is how it catches up. The
     * callbacks run on the main thread, which is where a channel call belongs.
     */
    private void watchThermalStatus() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return;
        try {
            PowerManager power = (PowerManager) activity.getSystemService(Context.POWER_SERVICE);
            if (power == null) return;
            thermalListener = this::pushThermalStatus;
            power.addThermalStatusListener(activity.getMainExecutor(), thermalListener);
            pushThermalStatus(power.getCurrentThermalStatus());
        } catch (Throwable t) {
            thermalListener = null;
        }
    }

    private void pushThermalStatus(int status) {
        if (thermalListener == null) return; // disposed while this was queued
        try {
            channel.invokeMethod("thermalChanged", status);
        } catch (Throwable ignored) {
            // The engine is gone; there is nobody to tell.
        }
    }

    private AccessibilityManager accessibility() {
        return (AccessibilityManager) activity.getSystemService(Context.ACCESSIBILITY_SERVICE);
    }

    /** As for the heat: every change, and the answer as it is now. */
    private void watchScreenReader() {
        try {
            readerListener = this::pushScreenReader;
            accessibility().addTouchExplorationStateChangeListener(readerListener);
            pushScreenReader(accessibility().isTouchExplorationEnabled());
        } catch (Throwable t) {
            readerListener = null;
        }
    }

    private void unwatchScreenReader() {
        AccessibilityManager.TouchExplorationStateChangeListener listener = readerListener;
        readerListener = null;
        if (listener == null) return;
        try {
            accessibility().removeTouchExplorationStateChangeListener(listener);
        } catch (Throwable ignored) {
        }
    }

    private void pushScreenReader(boolean on) {
        if (readerListener == null) return;
        try {
            channel.invokeMethod("screenReaderChanged", on);
        } catch (Throwable ignored) {
            // The engine is gone; there is nobody to tell.
        }
    }

    private boolean canInstall() {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O
                || activity.getPackageManager().canRequestPackageInstalls();
    }

    private void openInstallSettings() {
        Intent intent = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + activity.getPackageName()));
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        activity.startActivity(intent);
    }

    /**
     * Answers whether Android would take this APK over the running install:
     * "ok" | "other_app" | "other_signer" | "older" | "unreadable" | "unknown".
     * Reading a large APK's certificates is slow, so it happens off the main
     * thread and the answer is posted back.
     */
    private void checkApk(String path, MethodChannel.Result result) {
        Handler main = new Handler(Looper.getMainLooper());
        new Thread(() -> {
            String verdict;
            try {
                verdict = verdictFor(path);
            } catch (Throwable t) {
                verdict = "unknown";
            }
            final String answer = verdict;
            main.post(() -> result.success(answer));
        }, "update-check-apk").start();
    }

    private String verdictFor(String path) throws PackageManager.NameNotFoundException {
        if (path == null || !new File(path).isFile()) return "unknown";
        PackageManager pm = activity.getPackageManager();
        PackageInfo apk = pm.getPackageArchiveInfo(path, 0);
        if (apk == null) return "unreadable";
        String self = activity.getPackageName();
        if (!self.equals(apk.packageName)) return "other_app";
        if (versionCodeOf(apk) < versionCodeOf(pm.getPackageInfo(self, 0))) return "older";
        Set<Signature> ours = signersOf(pm, null);
        Set<Signature> theirs = signersOf(pm, path);
        // Some Android versions cannot read an archive's certificates; the
        // installer still checks them, so an empty answer is not a refusal.
        if (!ours.isEmpty() && !theirs.isEmpty() && Collections.disjoint(ours, theirs)) {
            return "other_signer";
        }
        return "ok";
    }

    private static long versionCodeOf(PackageInfo info) {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                ? info.getLongVersionCode()
                : info.versionCode;
    }

    /** The signing certificates of the APK at {@code path}, or of this install when null. */
    @SuppressWarnings("deprecation")
    private Set<Signature> signersOf(PackageManager pm, String path)
            throws PackageManager.NameNotFoundException {
        Set<Signature> out = new HashSet<>();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageInfo info = packageInfo(pm, path, PackageManager.GET_SIGNING_CERTIFICATES);
            if (info != null && info.signingInfo != null) {
                Signature[] now = info.signingInfo.getApkContentsSigners();
                if (now != null) Collections.addAll(out, now);
                if (!info.signingInfo.hasMultipleSigners()) {
                    Signature[] past = info.signingInfo.getSigningCertificateHistory();
                    if (past != null) Collections.addAll(out, past);
                }
            }
        }
        if (out.isEmpty()) {
            PackageInfo info = packageInfo(pm, path, PackageManager.GET_SIGNATURES);
            if (info != null && info.signatures != null) Collections.addAll(out, info.signatures);
        }
        return out;
    }

    private PackageInfo packageInfo(PackageManager pm, String path, int flags)
            throws PackageManager.NameNotFoundException {
        return path == null
                ? pm.getPackageInfo(activity.getPackageName(), flags)
                : pm.getPackageArchiveInfo(path, flags);
    }

    /** "started" | "needs_permission" | "unavailable". */
    private String install(String path) throws IOException {
        if (path == null) return "unavailable";
        File file = new File(path).getCanonicalFile();
        File allowed = new File(activity.getCacheDir(), UPDATES_DIR).getCanonicalFile();
        // Never hand the installer anything outside the update folder.
        if (!file.getPath().startsWith(allowed.getPath() + File.separator) || !file.isFile()) {
            return "unavailable";
        }
        if (!canInstall()) {
            openInstallSettings();
            return "needs_permission";
        }
        Uri uri = FileProvider.getUriForFile(
                activity, activity.getPackageName() + ".updates", file);
        Intent intent = new Intent(Intent.ACTION_VIEW);
        intent.setDataAndType(uri, "application/vnd.android.package-archive");
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
        activity.startActivity(intent);
        return "started";
    }
}
