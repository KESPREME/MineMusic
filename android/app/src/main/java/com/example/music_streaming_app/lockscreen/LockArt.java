package com.example.music_streaming_app.lockscreen;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffXfermode;
import android.graphics.Rect;
import android.graphics.Shader;

/**
 * What one song looks like behind the player, made once, off the main thread: the cover with its
 * lower half melting away, and a small blurred, darkened wash of the same picture.
 */
final class LockArt {
    private static final int WASH_SIZE = 48;
    private static final int BLUR_RADIUS = 6;
    private static final int BLUR_PASSES = 3;
    /** How much of the picture's light the wash keeps, so white text reads on any cover. */
    private static final float WASH_LIGHT = 0.42f;
    /** Where the cover starts to melt, as a share of its height. */
    private static final float MELT_FROM = 0.5f;

    /** For a song with no picture: the view's own dark ground. */
    static final LockArt BLANK = new LockArt(null, null);

    final Bitmap cover;
    final Bitmap wash;

    private LockArt(Bitmap cover, Bitmap wash) {
        this.cover = cover;
        this.wash = wash;
    }

    /** Reads a picture no larger than about {@code width} needs; null when it cannot be read. */
    static Bitmap decode(String path, int width) {
        final BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(path, options);
        if (options.outWidth <= 0 || options.outHeight <= 0) return null;
        int sample = 1;
        final int shortSide = Math.min(options.outWidth, options.outHeight);
        while (shortSide / (sample * 2) >= width) sample *= 2;
        options.inJustDecodeBounds = false;
        options.inSampleSize = sample;
        return BitmapFactory.decodeFile(path, options);
    }

    static LockArt from(Bitmap source, int coverWidth, int coverHeight) {
        final Bitmap cover = Bitmap.createBitmap(coverWidth, coverHeight, Bitmap.Config.ARGB_8888);
        final Canvas canvas = new Canvas(cover);
        final Paint smooth = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
        canvas.drawBitmap(source, centreCrop(source, coverWidth, coverHeight),
                new Rect(0, 0, coverWidth, coverHeight), smooth);
        final Paint melt = new Paint();
        melt.setShader(new LinearGradient(0, 0, 0, coverHeight,
                new int[] {0xFF000000, 0xFF000000, 0x8C000000, 0x00000000},
                new float[] {0f, MELT_FROM, 0.78f, 1f}, Shader.TileMode.CLAMP));
        melt.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.DST_IN));
        canvas.drawRect(0, 0, coverWidth, coverHeight, melt);
        return new LockArt(cover, washOf(source));
    }

    private static Rect centreCrop(Bitmap source, int width, int height) {
        final float wanted = width / (float) height;
        int w = source.getWidth();
        int h = source.getHeight();
        if (w / (float) h > wanted) {
            w = Math.round(h * wanted);
        } else {
            h = Math.round(w / wanted);
        }
        final int left = (source.getWidth() - w) / 2;
        final int top = (source.getHeight() - h) / 2;
        return new Rect(left, top, left + w, top + h);
    }

    private static Bitmap washOf(Bitmap source) {
        final Bitmap small = Bitmap.createBitmap(WASH_SIZE, WASH_SIZE, Bitmap.Config.ARGB_8888);
        final Canvas canvas = new Canvas(small);
        canvas.drawColor(0xFF000000);
        canvas.drawBitmap(source, null, new Rect(0, 0, WASH_SIZE, WASH_SIZE),
                new Paint(Paint.FILTER_BITMAP_FLAG));
        final int[] pixels = new int[WASH_SIZE * WASH_SIZE];
        small.getPixels(pixels, 0, WASH_SIZE, 0, 0, WASH_SIZE, WASH_SIZE);
        final int[] other = new int[pixels.length];
        for (int pass = 0; pass < BLUR_PASSES; pass++) {
            boxBlur(pixels, other, 1, WASH_SIZE);
            boxBlur(other, pixels, WASH_SIZE, 1);
        }
        for (int i = 0; i < pixels.length; i++) {
            final int c = pixels[i];
            pixels[i] = 0xFF000000
                    | (Math.round(((c >> 16) & 0xFF) * WASH_LIGHT) << 16)
                    | (Math.round(((c >> 8) & 0xFF) * WASH_LIGHT) << 8)
                    | Math.round((c & 0xFF) * WASH_LIGHT);
        }
        small.setPixels(pixels, 0, WASH_SIZE, 0, 0, WASH_SIZE, WASH_SIZE);
        return small;
    }

    /** One direction of a box blur: {@code step} walks along a line, {@code stride} to the next. */
    private static void boxBlur(int[] from, int[] to, int step, int stride) {
        final int window = BLUR_RADIUS * 2 + 1;
        for (int line = 0; line < WASH_SIZE; line++) {
            final int start = line * stride;
            for (int at = 0; at < WASH_SIZE; at++) {
                int r = 0;
                int g = 0;
                int b = 0;
                for (int k = -BLUR_RADIUS; k <= BLUR_RADIUS; k++) {
                    final int c = from[start + Math.max(0, Math.min(WASH_SIZE - 1, at + k)) * step];
                    r += (c >> 16) & 0xFF;
                    g += (c >> 8) & 0xFF;
                    b += c & 0xFF;
                }
                to[start + at * step] = 0xFF000000
                        | ((r / window) << 16) | ((g / window) << 8) | (b / window);
            }
        }
    }
}
