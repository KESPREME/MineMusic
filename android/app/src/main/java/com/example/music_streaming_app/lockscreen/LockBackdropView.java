package com.example.music_streaming_app.lockscreen;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.Shader;
import android.view.View;
import android.view.animation.DecelerateInterpolator;

/** The wash, the cover over its top, and the shading that keeps the text readable. */
final class LockBackdropView extends View {
    private static final long SONG_FADE_MS = 300L;
    private static final long LYRICS_FADE_MS = 260L;
    private static final int GROUND = 0xFF111116;

    private final Paint bitmapPaint = new Paint(Paint.FILTER_BITMAP_FLAG);
    private final Paint topShade = new Paint();
    private final Paint bottomShade = new Paint();
    private final Rect target = new Rect();
    private LockArt current = LockArt.BLANK;
    private LockArt previous = LockArt.BLANK;
    private ValueAnimator songFade;
    private ValueAnimator coverFade;
    private float songProgress = 1f;
    /** 1 with the cover shown, 0 when the lyrics have taken its place. */
    private float coverShown = 1f;
    private boolean coverWanted = true;
    private boolean everShown;

    LockBackdropView(Context context) {
        super(context);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    /** The old picture stays until this one is ready; then one fades into the other. */
    void showArt(LockArt art) {
        if (art == current) return;
        if (songFade != null) songFade.cancel();
        previous = current;
        current = art;
        // The first picture is simply there: there is nothing to fade from.
        if (!everShown || !isShown()) {
            everShown = true;
            songProgress = 1f;
            previous = LockArt.BLANK;
            invalidate();
            return;
        }
        songProgress = 0f;
        songFade = animate(0f, 1f, SONG_FADE_MS, value -> songProgress = value);
    }

    void showCover(boolean shown, boolean animated) {
        if (shown == coverWanted) return;
        coverWanted = shown;
        if (coverFade != null) coverFade.cancel();
        final float to = shown ? 1f : 0f;
        if (!animated) {
            coverShown = to;
            invalidate();
            return;
        }
        coverFade = animate(coverShown, to, LYRICS_FADE_MS, value -> coverShown = value);
    }

    private interface Step {
        void to(float value);
    }

    /** Follows the system's animator scale, so "animations off" lands at once. */
    private ValueAnimator animate(float from, float to, long duration, Step step) {
        final ValueAnimator animator = ValueAnimator.ofFloat(from, to);
        animator.setDuration(duration);
        animator.setInterpolator(new DecelerateInterpolator());
        animator.addUpdateListener(a -> {
            step.to((float) a.getAnimatedValue());
            invalidate();
        });
        animator.start();
        return animator;
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldW, int oldH) {
        topShade.setShader(new LinearGradient(0, 0, 0, h * 0.3f,
                0x8C000000, 0x00000000, Shader.TileMode.CLAMP));
        bottomShade.setShader(new LinearGradient(0, h * 0.45f, 0, h,
                0x00000000, 0x99000000, Shader.TileMode.CLAMP));
    }

    @Override
    protected void onDraw(Canvas canvas) {
        final int width = getWidth();
        final int height = getHeight();
        canvas.drawColor(GROUND);
        final boolean fading = songProgress < 1f;
        target.set(0, 0, width, height);
        if (fading && previous.wash != null) draw(canvas, previous.wash, 1f);
        if (current.wash != null) {
            draw(canvas, current.wash, songProgress);
        } else if (fading && previous.wash != null) {
            // To no picture: the old wash leaves over the dark ground.
            bitmapPaint.setColor(GROUND);
            bitmapPaint.setAlpha(Math.round(255 * songProgress));
            canvas.drawRect(target, bitmapPaint);
        }
        if (coverShown > 0f) {
            if (fading && previous.cover != null) {
                placeCover(width, previous);
                draw(canvas, previous.cover, (1f - songProgress) * coverShown);
            }
            if (current.cover != null) {
                placeCover(width, current);
                draw(canvas, current.cover, songProgress * coverShown);
            }
        }
        canvas.drawRect(0, 0, width, height * 0.3f, topShade);
        canvas.drawRect(0, height * 0.45f, width, height, bottomShade);
    }

    private void placeCover(int width, LockArt art) {
        final int tall = Math.round(width * art.cover.getHeight() / (float) art.cover.getWidth());
        target.set(0, 0, width, tall);
    }

    private void draw(Canvas canvas, android.graphics.Bitmap bitmap, float alpha) {
        bitmapPaint.setAlpha(Math.round(255 * Math.max(0f, Math.min(1f, alpha))));
        canvas.drawBitmap(bitmap, null, target, bitmapPaint);
    }
}
