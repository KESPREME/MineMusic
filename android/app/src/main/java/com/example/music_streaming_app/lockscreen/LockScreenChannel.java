package com.example.music_streaming_app.lockscreen;

import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Dart's side of the lock screen player: its settings, the current lyrics, and the access page. */
public final class LockScreenChannel {
    private static final String NAME = "mine_music/lock_screen";

    private LockScreenChannel() {
    }

    /**
     * Safe to call each time an activity attaches to the engine. Holds the application context only:
     * the engine outlives the activity.
     */
    public static void register(Context context, BinaryMessenger messenger) {
        final Context app = context.getApplicationContext();
        new MethodChannel(messenger, NAME).setMethodCallHandler((call, result) -> {
            final LockScreenController controller = LockScreenController.get(app);
            switch (call.method) {
                case "canDrawOverlays":
                    result.success(controller.accessGranted());
                    break;
                case "openAccessSettings":
                    result.success(openAccessSettings(app));
                    break;
                case "configure":
                    controller.configure(flag(call, "enabled"), flag(call, "showWhilePaused"));
                    result.success(null);
                    break;
                case "setLyrics":
                    controller.setLyrics(lyrics(call));
                    result.success(null);
                    break;
                default:
                    result.notImplemented();
            }
        });
    }

    private static boolean flag(MethodCall call, String name) {
        return Boolean.TRUE.equals(call.argument(name));
    }

    private static LyricLines lyrics(MethodCall call) {
        final List<LyricLines.Line> lines = new ArrayList<>();
        final List<Map<String, Object>> raw = call.argument("lines");
        if (raw != null) {
            for (Map<String, Object> line : raw) {
                final Object start = line.get("start");
                final Object text = line.get("text");
                if (!(start instanceof Number)) continue;
                lines.add(new LyricLines.Line(((Number) start).longValue(),
                        text instanceof String ? (String) text : "",
                        Boolean.TRUE.equals(line.get("gap"))));
            }
        }
        return new LyricLines(call.argument("trackId"), call.argument("title"),
                call.argument("artist"), lines);
    }

    /** Android's own page for this permission, on our app where the phone allows it. */
    private static boolean openAccessSettings(Context app) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false;
        final Uri us = Uri.fromParts("package", app.getPackageName(), null);
        return open(app, new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, us))
                || open(app, new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION))
                || open(app, new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, us));
    }

    private static boolean open(Context app, Intent intent) {
        try {
            app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            return true;
        } catch (Exception e) {
            return false;
        }
    }
}
