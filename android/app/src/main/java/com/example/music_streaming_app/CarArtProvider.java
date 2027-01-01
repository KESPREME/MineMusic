package com.example.music_streaming_app;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.os.ParcelFileDescriptor;

import androidx.media.utils.MediaConstants;

import com.ryanheise.audioservice.AudioServiceConfig;

import org.json.JSONArray;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import javax.net.ssl.HttpsURLConnection;

/** Only small, re-encoded thumbnails are public. The private references are
 * written by CarArt, and are never interpreted as general file paths. */
public final class CarArtProvider extends ContentProvider {
    private static final ExecutorService LOADERS = Executors.newFixedThreadPool(3);

    @Override public boolean onCreate() {
        // A car can connect before Dart has ever configured audio_service.
        // Set the first synchronous BrowserRoot and notification tap target.
        AudioServiceConfig config = new AudioServiceConfig(getContext());
        Map<String, Object> hints = new HashMap<>();
        hints.put(MediaConstants.BROWSER_SERVICE_EXTRAS_KEY_SEARCH_SUPPORTED, true);
        hints.put(MediaConstants.DESCRIPTION_EXTRAS_KEY_CONTENT_STYLE_BROWSABLE, 2);
        hints.put(MediaConstants.DESCRIPTION_EXTRAS_KEY_CONTENT_STYLE_PLAYABLE, 1);
        hints.put("android.media.browse.CONTENT_STYLE_SUPPORTED", true);
        config.setBrowsableRootExtras(hints);
        config.activityClassName = MainActivity.class.getName();
        config.save();
        try (FileOutputStream out = new FileOutputStream(new File(getContext().getFilesDir(), "identity"))) {
            String state = new MoveStore(getContext()).launch();
            String identity = getContext().getPackageName() + "\n" + state;
            out.write(identity.getBytes(java.nio.charset.StandardCharsets.UTF_8));
        } catch (Exception ignored) {}
        return true;
    }

    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        String path = uri.getEncodedPath();
        if (!"r".equals(mode) || path == null || !path.matches("/[0-9a-f]{64}")) {
            throw new FileNotFoundException();
        }
        File dir = new File(getContext().getCacheDir(), "car_art");
        String key = path.substring(1);
        File image = new File(dir, key + ".jpg");
        try {
            if (image.isFile()) {
                return ParcelFileDescriptor.open(image, ParcelFileDescriptor.MODE_READ_ONLY);
            }
            File ref = new File(dir, key + ".ref");
            if (!ref.isFile()) throw new FileNotFoundException();
            // A download must not hold the caller's Binder thread.
            ParcelFileDescriptor[] pipe = ParcelFileDescriptor.createReliablePipe();
            LOADERS.execute(() -> {
                try (OutputStream out = new ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])) {
                    make(dir, ref, image);
                    out.write(read(new FileInputStream(image), 4194304));
                } catch (Exception ignored) {
                    // The car shows its own placeholder.
                }
            });
            return pipe[0];
        } catch (Exception ignored) {
            throw new FileNotFoundException();
        }
    }

    private void make(File dir, File ref, File image) throws Exception {
        if (image.isFile()) return;
        JSONArray spec = new JSONArray(new String(read(new FileInputStream(ref), 16384), "UTF-8"));
        byte[] bytes = source(spec.getString(0), spec.getString(1));
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
        if (options.outWidth <= 0 || options.outHeight <= 0) throw new FileNotFoundException();
        options.inSampleSize = 1;
        while (Math.max(options.outWidth, options.outHeight) / options.inSampleSize > 512) {
            options.inSampleSize *= 2;
        }
        options.inJustDecodeBounds = false;
        Bitmap cover = BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
        if (cover == null) throw new FileNotFoundException();
        File tmp = File.createTempFile("art", ".tmp", dir);
        try {
            try (FileOutputStream out = new FileOutputStream(tmp)) {
                if (!cover.compress(Bitmap.CompressFormat.JPEG, 85, out)) throw new FileNotFoundException();
            }
            if (!tmp.renameTo(image)) throw new FileNotFoundException();
        } finally {
            cover.recycle();
            tmp.delete();
        }
    }

    private byte[] source(String id, String link) throws Exception {
        if (id.matches("[a-zA-Z0-9_-]{1,128}")) {
            File local = new File(getContext().getFilesDir(), "offline_music/" + id + ".jpg");
            if (local.isFile()) return read(new FileInputStream(local), 4194304);
        }
        if (link.startsWith("/") || link.startsWith("file:")) {
            String name = Uri.parse(link).getLastPathSegment();
            if (name != null && name.matches("[a-zA-Z0-9_-]+\\.(jpg|png|jpeg|webp)")) {
                File local = new File(getContext().getDir("flutter", 0), "playlist_covers/" + name);
                return read(new FileInputStream(local), 4194304);
            }
        }
        URL url = new URL(link);
        String host = url.getHost();
        if (!"https".equals(url.getProtocol()) || url.getUserInfo() != null || url.getPort() != -1 ||
                !(host.endsWith(".ytimg.com") || host.endsWith(".googleusercontent.com") ||
                  host.endsWith(".ggpht.com") || host.equals("i.scdn.co") || host.equals("c.saavncdn.com"))) {
            throw new FileNotFoundException();
        }
        HttpsURLConnection conn = (HttpsURLConnection) url.openConnection();
        try {
            conn.setConnectTimeout(3000);
            conn.setReadTimeout(3000);
            conn.setInstanceFollowRedirects(false);
            if (conn.getResponseCode() != 200) throw new FileNotFoundException();
            return read(conn.getInputStream(), 4194304);
        } finally {
            conn.disconnect();
        }
    }

    private static byte[] read(InputStream source, int limit) throws Exception {
        try (InputStream in = source; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            int count;
            while ((count = in.read(buffer)) != -1) {
                if (out.size() + count > limit) throw new FileNotFoundException();
                out.write(buffer, 0, count);
            }
            return out.toByteArray();
        }
    }

    @Override public String getType(Uri uri) { return "image/jpeg"; }
    @Override public Cursor query(Uri uri, String[] p, String s, String[] a, String o) { return null; }
    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String s, String[] a) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues v, String s, String[] a) { throw new UnsupportedOperationException(); }
}
