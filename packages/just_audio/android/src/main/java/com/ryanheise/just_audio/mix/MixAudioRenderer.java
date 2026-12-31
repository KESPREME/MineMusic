package com.ryanheise.just_audio.mix;

import android.content.Context;
import android.os.Handler;
import androidx.annotation.Nullable;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.exoplayer.ExoPlaybackException;
import androidx.media3.exoplayer.audio.AudioRendererEventListener;
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer;
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter;
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector;
import androidx.media3.exoplayer.source.MediaSource;

/**
 * The stock audio renderer, except that what is left of a song after its mix is not decoded, nor what the
 * next one has before the place it goes on from (see {@link SkippingCodecAdapter}). It knows which song the packets being READ belong to; the
 * {@link MixAudioSink} knows which song it is dropping.
 */
final class MixAudioRenderer extends MediaCodecAudioRenderer {
    /** The offset of the stream whose packets are being read; each item in the player has its own. */
    private static final class Reading {
        long offsetUs = C.TIME_UNSET;
    }

    private final Reading reading;

    MixAudioRenderer(Context context, MediaCodecAdapter.Factory codecs, MediaCodecSelector selector,
                     boolean enableDecoderFallback, @Nullable Handler handler,
                     @Nullable AudioRendererEventListener listener, MixAudioSink sink) {
        this(context, codecs, selector, enableDecoderFallback, handler, listener, sink, new Reading());
    }

    private MixAudioRenderer(Context context, MediaCodecAdapter.Factory codecs, MediaCodecSelector selector,
                             boolean enableDecoderFallback, @Nullable Handler handler,
                             @Nullable AudioRendererEventListener listener, MixAudioSink sink, Reading reading) {
        super(context,
                configuration -> new SkippingCodecAdapter(codecs.createAdapter(configuration),
                        timeUs -> sink.isDropping(reading.offsetUs) || sink.isBeforeResume(timeUs, reading.offsetUs)
                                ? reading.offsetUs : SkippingCodecAdapter.Policy.KEEP),
                selector, enableDecoderFallback, handler, listener, sink);
        this.reading = reading;
    }

    @Override
    protected void onStreamChanged(Format[] formats, long startPositionUs, long offsetUs,
                                   MediaSource.MediaPeriodId mediaPeriodId) throws ExoPlaybackException {
        reading.offsetUs = offsetUs;
        super.onStreamChanged(formats, startPositionUs, offsetUs, mediaPeriodId);
    }
}
