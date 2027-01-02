package com.example.music_streaming_app;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;

import java.io.DataInputStream;
import java.io.FileInputStream;
import java.io.File;
import java.io.FileNotFoundException;

import static com.example.music_streaming_app.MoveRules.*;

public final class MoveProvider extends ContentProvider {
    private MoveStore store;

    @Override public boolean onCreate() {
        store = new MoveStore(getContext());
        return true;
    }

    private void check() {
        // ContentProvider.call doesn't enforce the manifest read permission.
        getContext().enforceCallingPermission(PERMISSION, "Unavailable");
        try {
            if (caller(getCallingPackage(), store.pm.getPackagesForUid(Binder.getCallingUid()),
                    store.signer(OLD), store.signer(APP)) && store.trusted()) return;
        } catch (Exception ignored) {}
        throw new SecurityException("Unavailable");
    }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        check();
        synchronized (MoveStore.class) {
            if (!store.live() || !AUTHORITY.equals(uri.getAuthority()) || uri.getQuery() != null
                    || uri.getFragment() != null || !readable(mode, uri.getEncodedPath())) {
                throw new FileNotFoundException();
            }
            String name = uri.getLastPathSegment();
            File file = new File(store.root, name);
            if (name.matches("[0-9]{1,8}")) {
                try (DataInputStream in = new DataInputStream(new FileInputStream(file))) {
                    File dir = new File(getContext().getFilesDir(), "offline_music").getCanonicalFile();
                    File song = new File(dir, in.readUTF());
                    if (!song.equals(song.getCanonicalFile()) || !dir.equals(song.getParentFile())
                            || !song.isFile()) throw new FileNotFoundException();
                    file = song;
                } catch (java.io.IOException e) {
                    throw new FileNotFoundException();
                }
            }
            return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
        }
    }

    @Override public Bundle call(String method, String session, Bundle ignored) {
        check();
        synchronized (MoveStore.class) {
            Bundle result = new Bundle();
            try {
                if ("status".equals(method)) {
                    result.putString("receipt", store.receipt());
                    result.putBoolean("ready", store.live());
                    return result;
                }
                if (session == null || !session.matches("[a-f0-9-]{36}") || !store.live()
                        || !new File(store.root, "session-" + session).isFile()) return null;
                if ("accounts".equals(method)) {
                    result.putString("accounts", store.accounts());
                    for (String key : new String[]{"active_google_account_id_v2", "active_youtube_profile_id_v2"}) {
                        result.putString(key, getContext().getSharedPreferences("FlutterSharedPreferences", 0)
                                .getString("flutter." + key, null));
                    }
                    return result;
                }
                if ("confirm".equals(method)) {
                    store.confirm(session);
                    result.putString("receipt", session);
                    return result;
                }
            } catch (Exception ignoredFailure) {
                // Never return exceptions or credentials in a failure.
            }
            return null;
        }
    }

    @Override public Cursor query(Uri u, String[] p, String s, String[] a, String o) { throw new UnsupportedOperationException(); }
    @Override public String getType(Uri u) { return null; }
    @Override public Uri insert(Uri u, ContentValues v) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri u, ContentValues v, String s, String[] a) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri u, String s, String[] a) { throw new UnsupportedOperationException(); }
}
