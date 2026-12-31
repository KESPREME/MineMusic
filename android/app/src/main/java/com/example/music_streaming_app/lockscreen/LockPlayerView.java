package com.example.music_streaming_app.lockscreen;

import android.content.Context;
import android.graphics.Typeface;
import android.os.Build;
import android.text.TextUtils;
import android.text.format.DateFormat;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.VelocityTracker;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.ViewGroup;
import android.view.animation.DecelerateInterpolator;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.SeekBar;
import android.widget.Space;
import android.widget.TextView;

import com.example.music_streaming_app.R;

import java.util.Date;
import java.util.Locale;

/**
 * The player's face: clock, song, scrubber and transport over the backdrop, and the swipe up that
 * leaves it. It holds no playback state; {@link LockScreenActivity} tells it what to show.
 */
final class LockPlayerView extends FrameLayout {
    interface Actions {
        void previous();

        void playPause();

        void next();

        void seekTo(long ms);

        void toggleLyrics();

        void leave();
    }

    private static final float COMMIT_DP = 110f;
    private static final float COMMIT_DP_PER_S = 900f;
    private static final long SETTLE_MS = 220L;

    final LockBackdropView backdrop;
    final LockLyricsView lyrics;
    private final Actions actions;
    private final LinearLayout column;
    private final TextView date;
    private final TextView clock;
    private final TextView title;
    private final TextView artist;
    private final SeekBar seek;
    private final TextView elapsed;
    private final TextView remaining;
    private final ImageButton playPause;
    private final ImageButton lyricsButton;
    private final int slop;
    private boolean seeking;
    private boolean lyricsOpen;
    private long durationMs;
    private float downX;
    private float downY;
    private boolean swiping;
    private boolean left;
    private VelocityTracker velocity;

    LockPlayerView(Context context, Actions actions) {
        super(context);
        this.actions = actions;
        slop = ViewConfiguration.get(context).getScaledTouchSlop();

        backdrop = new LockBackdropView(context);
        addView(backdrop, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        column = new LinearLayout(context);
        column.setOrientation(LinearLayout.VERTICAL);
        addView(column, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        date = text(face("SemiBold"), 17, 0xE6FFFFFF);
        date.setGravity(Gravity.CENTER_HORIZONTAL);
        column.addView(date, row());

        clock = text(face("Bold"), 0, 0xFFFFFFFF);
        // In dp, not sp: it is already as large as text gets, and must not push the buttons off.
        clock.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 80);
        clock.setIncludeFontPadding(false);
        clock.setFontFeatureSettings("tnum");
        clock.setGravity(Gravity.CENTER_HORIZONTAL);
        column.addView(clock, row());

        lyrics = new LockLyricsView(context, face("Bold"));
        lyrics.setPadding(dp(28), 0, dp(28), 0);
        lyrics.setAlpha(0f);
        lyrics.setVisibility(INVISIBLE);
        column.addView(lyrics, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));

        title = text(face("ExtraBold"), 24, 0xFFFFFFFF);
        artist = text(face("Medium"), 17, 0xB3FFFFFF);
        for (TextView line : new TextView[] {title, artist}) {
            line.setSingleLine(true);
            line.setEllipsize(TextUtils.TruncateAt.END);
            line.setTextDirection(TEXT_DIRECTION_FIRST_STRONG);
            line.setTextAlignment(TEXT_ALIGNMENT_TEXT_START);
            line.setPadding(dp(28), 0, dp(28), 0);
            column.addView(line, row());
        }

        seek = new SeekBar(context);
        // Time runs left to right whatever the language of the phone.
        seek.setLayoutDirection(LAYOUT_DIRECTION_LTR);
        seek.setProgressDrawable(context.getDrawable(R.drawable.lock_seek_track));
        seek.setThumb(context.getDrawable(R.drawable.lock_seek_thumb));
        seek.setBackground(null);
        seek.setSplitTrack(false);
        seek.setPadding(dp(28), 0, dp(28), 0);
        seek.setContentDescription(context.getString(R.string.lock_position));
        seek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar bar, int progress, boolean fromUser) {
                if (!fromUser) return;
                showTimes(progress);
                // A screen reader's step never starts a drag: act on it at once.
                if (!seeking) actions.seekTo(progress);
            }

            @Override
            public void onStartTrackingTouch(SeekBar bar) {
                seeking = true;
            }

            @Override
            public void onStopTrackingTouch(SeekBar bar) {
                seeking = false;
                actions.seekTo(bar.getProgress());
            }
        });
        column.addView(seek, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, dp(48)));

        final LinearLayout times = new LinearLayout(context);
        times.setLayoutDirection(LAYOUT_DIRECTION_LTR);
        times.setPadding(dp(28), 0, dp(28), 0);
        elapsed = text(face("Medium"), 13, 0x99FFFFFF);
        remaining = text(face("Medium"), 13, 0x99FFFFFF);
        remaining.setGravity(Gravity.RIGHT);
        for (TextView time : new TextView[] {elapsed, remaining}) {
            time.setFontFeatureSettings("tnum");
            times.addView(time, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        }
        column.addView(times, row());

        final LinearLayout transport = new LinearLayout(context);
        transport.setLayoutDirection(LAYOUT_DIRECTION_LTR);
        transport.setGravity(Gravity.CENTER_VERTICAL);
        transport.setPadding(dp(20), dp(4), dp(20), 0);
        lyricsButton = button(R.drawable.lock_ic_lyrics, R.string.lock_show_lyrics, 48, 12,
                v -> actions.toggleLyrics());
        lyricsButton.setBackground(context.getDrawable(R.drawable.lock_chip));
        lyricsButton.setImageTintList(context.getColorStateList(R.color.lock_chip_icon));
        lyricsButton.setVisibility(INVISIBLE);
        playPause = button(R.drawable.lock_ic_play, R.string.lock_play, 72, 14,
                v -> actions.playPause());
        transport.addView(lyricsButton, new LinearLayout.LayoutParams(dp(48), dp(48)));
        transport.addView(new Space(context), new LinearLayout.LayoutParams(0, 0, 1f));
        transport.addView(button(R.drawable.lock_ic_previous, R.string.lock_previous, 56, 10,
                v -> actions.previous()), new LinearLayout.LayoutParams(dp(56), dp(56)));
        transport.addView(new Space(context), new LinearLayout.LayoutParams(0, 0, 0.4f));
        transport.addView(playPause, new LinearLayout.LayoutParams(dp(72), dp(72)));
        transport.addView(new Space(context), new LinearLayout.LayoutParams(0, 0, 0.4f));
        transport.addView(button(R.drawable.lock_ic_next, R.string.lock_next, 56, 10,
                v -> actions.next()), new LinearLayout.LayoutParams(dp(56), dp(56)));
        transport.addView(new Space(context), new LinearLayout.LayoutParams(0, 0, 1f));
        // Balances the lyrics button, so play sits in the middle.
        transport.addView(new Space(context), new LinearLayout.LayoutParams(dp(48), 0));
        column.addView(transport, row());

        final ImageButton handle = button(R.drawable.lock_handle, R.string.lock_close, 48, 0,
                v -> actions.leave());
        handle.setScaleType(ImageView.ScaleType.CENTER);
        final LinearLayout.LayoutParams handleAt = new LinearLayout.LayoutParams(dp(160), dp(48));
        handleAt.gravity = Gravity.CENTER_HORIZONTAL;
        column.addView(handle, handleAt);
    }

    // ── What is shown ─────────────────────────────────────────────────────

    void setSong(String songTitle, String songArtist) {
        setIfChanged(title, songTitle);
        setIfChanged(artist, songArtist);
    }

    void setPlaying(boolean playing) {
        final int icon = playing ? R.drawable.lock_ic_pause : R.drawable.lock_ic_play;
        if (playPause.getTag() != null && (int) playPause.getTag() == icon) return;
        playPause.setTag(icon);
        playPause.setImageResource(icon);
        playPause.setContentDescription(getContext().getString(
                playing ? R.string.lock_pause : R.string.lock_play));
    }

    void setPosition(long positionMs, long totalMs) {
        if (totalMs != durationMs) {
            durationMs = totalMs;
            seek.setMax((int) Math.max(0, totalMs));
            seek.setEnabled(totalMs > 0);
        }
        if (seeking) return;
        seek.setProgress((int) Math.max(0, Math.min(positionMs, totalMs)));
        showTimes(seek.getProgress());
    }

    private void showTimes(long positionMs) {
        final String at = time(positionMs);
        setIfChanged(elapsed, at);
        setIfChanged(remaining, durationMs > 0 ? "-" + time(durationMs - positionMs) : "");
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            seek.setStateDescription(getContext().getString(R.string.lock_position_of,
                    at, time(durationMs)));
        }
    }

    private static String time(long ms) {
        final long seconds = Math.max(0, ms) / 1000;
        if (seconds >= 3600) {
            return String.format(Locale.US, "%d:%02d:%02d",
                    seconds / 3600, seconds / 60 % 60, seconds % 60);
        }
        return String.format(Locale.US, "%d:%02d", seconds / 60, seconds % 60);
    }

    void showClock() {
        final Date now = new Date();
        final Locale locale = Locale.getDefault();
        setIfChanged(date, DateFormat.format(
                DateFormat.getBestDateTimePattern(locale, "EEEEdMMMM"), now).toString());
        setIfChanged(clock, DateFormat.format(
                DateFormat.is24HourFormat(getContext()) ? "HH:mm" : "h:mm", now).toString());
    }

    void setLyricsAvailable(boolean available) {
        lyricsButton.setVisibility(available ? VISIBLE : INVISIBLE);
    }

    /** Swaps the cover for the lines, or back. */
    void setLyricsOpen(boolean open, boolean animated) {
        if (open == lyricsOpen) return;
        lyricsOpen = open;
        lyricsButton.setSelected(open);
        lyricsButton.setContentDescription(getContext().getString(
                open ? R.string.lock_hide_lyrics : R.string.lock_show_lyrics));
        backdrop.showCover(!open, animated);
        lyrics.animate().cancel();
        if (open) lyrics.setVisibility(VISIBLE);
        lyrics.animate()
                .alpha(open ? 1f : 0f)
                .setDuration(animated ? 260L : 0L)
                .withEndAction(() -> {
                    if (!lyricsOpen) lyrics.setVisibility(INVISIBLE);
                });
    }

    void setInsets(int top, int bottom, int side) {
        column.setPadding(side, top + dp(20), side, bottom + dp(4));
    }

    // ── Swipe up ──────────────────────────────────────────────────────────

    /** Back to rest, for a player that is brought forward again. */
    void reset() {
        left = false;
        swiping = false;
        column.animate().cancel();
        column.setTranslationY(0);
        column.setAlpha(1f);
    }

    @Override
    public boolean onInterceptTouchEvent(MotionEvent event) {
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                begin(event);
                break;
            case MotionEvent.ACTION_MOVE:
                final float up = downY - event.getRawY();
                if (!seeking && up > slop && up > Math.abs(event.getRawX() - downX) * 1.2f) {
                    swiping = true;
                }
                break;
            default:
                break;
        }
        if (velocity != null) velocity.addMovement(event);
        return swiping;
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        // The first touch was already counted on its way past onInterceptTouchEvent.
        if (velocity != null && event.getActionMasked() != MotionEvent.ACTION_DOWN) {
            velocity.addMovement(event);
        }
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_MOVE:
                final float up = downY - event.getRawY();
                if (!swiping && up > slop && up > Math.abs(event.getRawX() - downX) * 1.2f) {
                    swiping = true;
                }
                if (swiping) drag(Math.max(0, up));
                break;
            case MotionEvent.ACTION_UP:
                if (swiping) release(Math.max(0, downY - event.getRawY()));
                break;
            case MotionEvent.ACTION_CANCEL:
                if (swiping) release(0);
                break;
            default:
                break;
        }
        return true;
    }

    private void begin(MotionEvent event) {
        downX = event.getRawX();
        downY = event.getRawY();
        swiping = false;
        column.animate().cancel();
        if (velocity != null) velocity.recycle();
        velocity = VelocityTracker.obtain();
    }

    private void drag(float up) {
        column.setTranslationY(-up);
        column.setAlpha(Math.max(0.2f, 1f - up / Math.max(1, getHeight()) * 1.5f));
    }

    private void release(float up) {
        swiping = false;
        float speed = 0;
        if (velocity != null) {
            velocity.computeCurrentVelocity(1000);
            speed = -velocity.getYVelocity();
            velocity.recycle();
            velocity = null;
        }
        final float density = getResources().getDisplayMetrics().density;
        final boolean commit = !left
                && (up >= COMMIT_DP * density || (up > slop && speed >= COMMIT_DP_PER_S * density));
        column.animate()
                .translationY(commit ? -getHeight() : 0f)
                .alpha(commit ? 0f : 1f)
                .setDuration(SETTLE_MS)
                .setInterpolator(new DecelerateInterpolator())
                .withEndAction(commit ? (Runnable) actions::leave : null);
        left = commit;
    }

    // ── Building blocks ───────────────────────────────────────────────────

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    /** The app's own face, from the copy Flutter bundles. */
    private Typeface face(String weight) {
        try {
            return Typeface.createFromAsset(getContext().getAssets(),
                    "flutter_assets/assets/google_fonts/PlusJakartaSans-" + weight + ".ttf");
        } catch (RuntimeException e) {
            return Typeface.DEFAULT_BOLD;
        }
    }

    private TextView text(Typeface face, int sp, int color) {
        final TextView view = new TextView(getContext());
        view.setTypeface(face);
        if (sp > 0) view.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        view.setTextColor(color);
        return view;
    }

    private static void setIfChanged(TextView view, String value) {
        if (!TextUtils.equals(view.getText(), value)) view.setText(value);
    }

    private static LinearLayout.LayoutParams row() {
        return new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    private ImageButton button(int icon, int label, int size, int padding, OnClickListener tap) {
        final ImageButton button = new ImageButton(getContext());
        button.setImageResource(icon);
        button.setContentDescription(getContext().getString(label));
        final TypedValue ripple = new TypedValue();
        getContext().getTheme().resolveAttribute(
                android.R.attr.selectableItemBackgroundBorderless, ripple, true);
        button.setBackgroundResource(ripple.resourceId);
        button.setScaleType(ImageView.ScaleType.FIT_CENTER);
        button.setPadding(dp(padding), dp(padding), dp(padding), dp(padding));
        button.setMinimumWidth(dp(size));
        button.setMinimumHeight(dp(size));
        button.setOnClickListener(tap);
        return button;
    }
}
