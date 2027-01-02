package com.example.music_streaming_app;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ProviderInfo;
import android.net.Uri;
import android.os.Bundle;
import java.io.DataOutputStream;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.UUID;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

import static com.example.music_streaming_app.MoveRules.*;

final class MoveChannel {
    static final String EXTRA_OPEN_MOVE = "mine_music_open_move";
    private static final Uri SOURCE = Uri.parse("content://" + AUTHORITY);
    private static final java.util.concurrent.atomic.AtomicBoolean peerOpened =
            new java.util.concurrent.atomic.AtomicBoolean(false);
    private static java.lang.ref.WeakReference<MethodChannel> active;
    private final MoveStore store;

    static void noteIntent(Intent intent) {
        if (intent != null && intent.getBooleanExtra(EXTRA_OPEN_MOVE, false)) {
            peerOpened.set(true);
            intent.removeExtra(EXTRA_OPEN_MOVE);
        }
    }

    static void retired() {
        new android.os.Handler(android.os.Looper.getMainLooper()).post(() -> {
            MethodChannel channel = active == null ? null : active.get();
            if (channel != null) channel.invokeMethod("retired", null);
        });
    }
    private final Activity activity;

    static void register(Activity activity, BinaryMessenger messenger) {
        new MoveChannel(activity, messenger);
    }

    private MoveChannel(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        store = new MoveStore(activity.getApplicationContext());
        MethodChannel channel = new MethodChannel(messenger, "mine_music/move",
                io.flutter.plugin.common.StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue());
        active = new java.lang.ref.WeakReference<>(channel);
        channel.setMethodCallHandler((call, result) -> {
            try {
                result.success(handle(call));
            } catch (Exception failure) {
                result.error("MOVE", "Unavailable", null);
            }
        });
    }

    private void source() {
        ProviderInfo provider = store.pm.resolveContentProvider(AUTHORITY, 0);
        if (store.bridge || provider == null || !OLD.equals(provider.packageName)
                || !store.trusted()) throw new SecurityException();
    }

    private Object handle(MethodCall call) throws Exception {
        if ("trusted".equals(call.method)) return store.trusted();
        if ("peerOpened".equals(call.method)) return peerOpened.getAndSet(false);
        if ("folder".equals(call.method)) {
            store.root.mkdirs();
            return store.root.getPath();
        }
        if ("open".equals(call.method) || "uninstall".equals(call.method)) {
            if (!store.trusted()) throw new SecurityException();
            Intent intent;
            if ("open".equals(call.method)) {
                intent = store.pm.getLaunchIntentForPackage(store.peer());
                if (intent != null && store.bridge && intent.getComponent() != null) {
                    intent = new Intent(Intent.ACTION_MAIN)
                            .setComponent(intent.getComponent())
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP)
                            .putExtra(EXTRA_OPEN_MOVE, true);
                }
            } else {
                if (store.bridge || !new File(store.root, "done").isFile()) throw new SecurityException();
                intent = new Intent(Intent.ACTION_DELETE, Uri.parse("package:" + OLD));
            }
            activity.startActivity(intent);
            return null;
        }
        if (store.bridge) {
            synchronized (MoveStore.class) {
                switch (call.method) {
                    case "verify":
                        return verify(call);
                    case "moved":
                        return store.receipt() != null && store.trusted();
                    case "cancel":
                        if (store.receipt() != null) {
                            if (store.trusted()) throw new IOException();
                            store.launch();
                        }
                        store.clear();
                        return null;
                    case "begin":
                        if (store.receipt() != null) throw new IOException();
                        store.clear();
                        if (!store.root.mkdirs()) throw new IOException();
                        String session = UUID.randomUUID().toString();
                        if (!new File(store.root, "session-" + session).createNewFile()) throw new IOException();
                        return session;
                    case "register":
                        String name = call.argument("name");
                        File dir = new File(activity.getFilesDir(), "offline_music").getCanonicalFile();
                        File file = new File((String) call.argument("file")).getCanonicalFile();
                        if (!dir.equals(file.getParentFile()) || !file.isFile()
                                || !name.matches("[0-9]{1,8}")) throw new IOException();
                        // Android can deny hard links even within our own data.
                        // Store just the approved basename, never a caller path.
                        try (DataOutputStream out = new DataOutputStream(
                                new FileOutputStream(new File(store.root, name)))) {
                            out.writeUTF(file.getName());
                        }
                        return null;
                    case "seal":
                        store.seal(call.argument("signedIn"));
                        return null;
                    default:
                        throw new SecurityException();
                }
            }
        }
        source();
        if ("confirm".equals(call.method)) {
            // Flush any asynchronous secure-store writes before source deletion.
            if (!store.secure.edit().putString("mine.move.saved", call.argument("session")).commit()) {
                throw new IOException();
            }
        }
        if ("copy".equals(call.method)) {
            String name = call.argument("name");
            if (!readable("r", "/" + name)) throw new IOException();
            long limit = ((Number) call.argument("limit")).longValue();
            File part = new File(store.root, "incoming");
            try (InputStream in = activity.getContentResolver().openInputStream(Uri.withAppendedPath(SOURCE, name));
                 FileOutputStream out = new FileOutputStream(part)) {
                byte[] buffer = new byte[131072];
                for (int n; (n = in.read(buffer)) != -1;) {
                    if ((limit -= n) < 0) throw new IOException();
                    out.write(buffer, 0, n);
                }
                out.getFD().sync();
            }
            return null;
        }
        Bundle reply = activity.getContentResolver().call(SOURCE, call.method,
                call.argument("session"), null);
        if (reply == null) throw new IOException();
        if ("accounts".equals(call.method)) {
            java.util.Map<String, String> values = new java.util.HashMap<>();
            for (String key : reply.keySet()) values.put(key, reply.getString(key));
            return values;
        }
        if ("status".equals(call.method) && reply.getBoolean("ready")) return "ready";
        return reply.getString("receipt");
    }

    private boolean verify(MethodCall call) throws Exception {
        String path = call.argument("path");
        PackageInfo apk = store.pm.getPackageArchiveInfo(path, MoveStore.FLAGS);
        long installed = 0;
        try {
            installed = store.pm.getPackageInfo(APP, 0).versionCode;
        } catch (PackageManager.NameNotFoundException ignored) {}
        return apk != null && successor(activity.getPackageName(), apk.packageName,
                apk.versionCode, ((Number) call.argument("build")).longValue(), installed,
                store.signer(OLD), MoveStore.signer(apk), call.argument("certificate"));
    }
}
