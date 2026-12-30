package com.example.music_streaming_app.lockscreen;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Typeface;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextPaint;
import android.util.TypedValue;
import android.view.View;
import android.view.animation.DecelerateInterpolator;

/** The current lines: the one being sung bright, its neighbours quiet, eased from line to line. */
final class LockLyricsView extends View {
    private static final long ADVANCE_MS = 340L;
    private static final float QUIET = 0.34f;
    /** Where the current line sits, as a share of the view's height. */
    private static final float FOCUS = 0.3f;
    private static final String BREAK = "\u2022 \u2022 \u2022";

    private final TextPaint paint = new TextPaint(TextPaint.ANTI_ALIAS_FLAG);
    private LyricLines lines = LyricLines.EMPTY;
    private StaticLayout[] layouts;
    private float[] tops;
    private int index = -1;
    private int previousIndex = -1;
    private float scroll;
    private float progress = 1f;
    private ValueAnimator advance;

    LockLyricsView(Context context, Typeface face) {
        super(context);
        paint.setTypeface(face);
        paint.setColor(0xFFFFFFFF);
        paint.setTextSize(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 26,
                getResources().getDisplayMetrics()));
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
    }

    void setLines(LyricLines next) {
        if (next == lines) return;
        lines = next;
        layouts = null;
        index = -1;
        previousIndex = -1;
        progress = 1f;
        if (advance != null) advance.cancel();
        setContentDescription(null);
        invalidate();
    }

    void setIndex(int next, boolean animated) {
        if (next == index && layouts != null) return;
        final boolean built = layouts != null;
        if (advance != null) advance.cancel();
        previousIndex = index;
        index = next;
        setContentDescription(next >= 0 && next < lines.size() ? lines.get(next).text : null);
        if (!built) {
            build();
            if (layouts == null) return;
        }
        final float target = targetScroll();
        if (!animated || !built || !isShown()) {
            scroll = target;
            progress = 1f;
            invalidate();
            return;
        }
        final float from = scroll;
        progress = 0f;
        advance = ValueAnimator.ofFloat(0f, 1f);
        advance.setDuration(ADVANCE_MS);
        advance.setInterpolator(new DecelerateInterpolator());
        advance.addUpdateListener(a -> {
            progress = (float) a.getAnimatedValue();
            scroll = from + (target - from) * progress;
            invalidate();
        });
        advance.start();
    }

    /** Ends a movement where it was going, when the screen stops. */
    void settle() {
        if (advance != null) advance.end();
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldW, int oldH) {
        layouts = null;
    }

    private void build() {
        final int width = getWidth() - getPaddingLeft() - getPaddingRight();
        if (width <= 0 || lines.isEmpty()) return;
        layouts = new StaticLayout[lines.size()];
        tops = new float[lines.size()];
        final float space = paint.getTextSize() * 0.7f;
        float top = 0;
        for (int i = 0; i < lines.size(); i++) {
            final LyricLines.Line line = lines.get(i);
            final String text = line.gap ? BREAK : line.text;
            layouts[i] = new StaticLayout(text, paint, width, Layout.Alignment.ALIGN_NORMAL,
                    1.08f, 0f, false);
            tops[i] = top;
            top += layouts[i].getHeight() + space;
        }
        scroll = targetScroll();
    }

    private float targetScroll() {
        if (tops == null || tops.length == 0) return 0;
        return tops[Math.max(0, Math.min(tops.length - 1, index))] - getHeight() * FOCUS;
    }

    @Override
    protected void onDraw(Canvas canvas) {
        if (layouts == null) build();
        if (layouts == null) return;
        final float height = getHeight();
        final float edge = paint.getTextSize() * 1.6f;
        for (int i = 0; i < layouts.length; i++) {
            final float y = tops[i] - scroll;
            final int tall = layouts[i].getHeight();
            if (y + tall < 0) continue;
            if (y > height) break;
            float alpha = QUIET;
            if (i == index) alpha = QUIET + (1f - QUIET) * progress;
            else if (i == previousIndex) alpha = 1f - (1f - QUIET) * progress;
            // Lines leave the top and bottom edges softly instead of being cut.
            final float middle = y + Math.min(tall, edge) / 2f;
            alpha *= Math.max(0f, Math.min(1f, Math.min(middle / edge, (height - middle) / edge)));
            paint.setAlpha(Math.round(255 * alpha));
            canvas.save();
            canvas.translate(getPaddingLeft(), y);
            layouts[i].draw(canvas);
            canvas.restore();
        }
        paint.setAlpha(255);
    }
}
