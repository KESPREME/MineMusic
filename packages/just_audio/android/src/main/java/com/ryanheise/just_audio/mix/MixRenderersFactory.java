package com.ryanheise.just_audio.mix;

import android.content.Context;
import android.media.AudioManager;
import android.os.Handler;
import androidx.annotation.Nullable;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.Renderer;
import androidx.media3.exoplayer.audio.AudioRendererEventListener;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector;
import java.io.File;
import java.util.ArrayList;

/**
 * {@link DefaultRenderersFactory} whose audio sink is wrapped in a
 * {@link MixAudioSink} and whose audio renderer is a {@link MixAudioRenderer}. This is the one hook AutoMix needs into just_audio
 * (AudioPlayer.ensurePlayerInitialized); everything else about the renderers is
 * stock.
 */
public final class MixRenderersFactory extends DefaultRenderersFactory {
    public MixRenderersFactory(Context context) {
        super(context);
    }

    @Nullable
    @Override
    protected AudioSink buildAudioSink(
            Context context, boolean enableFloatOutput, boolean enableAudioTrackPlaybackParams) {
        AudioSink sink = super.buildAudioSink(context, enableFloatOutput, enableAudioTrackPlaybackParams);
        if (sink == null) return null;
        return new MixAudioSink(sink, new File(context.getCacheDir(), "mixdump"), deviceOutputRate(context),
                RateConverter.NATIVE);
    }

    @Override
    protected void buildAudioRenderers(Context context, @ExtensionRendererMode int extensionRendererMode,
                                       MediaCodecSelector mediaCodecSelector, boolean enableDecoderFallback,
                                       AudioSink audioSink, Handler eventHandler,
                                       AudioRendererEventListener eventListener, ArrayList<Renderer> out) {
        if (!(audioSink instanceof MixAudioSink)) {
            super.buildAudioRenderers(context, extensionRendererMode, mediaCodecSelector, enableDecoderFallback,
                    audioSink, eventHandler, eventListener, out);
            return;
        }
        // (The extension decoders the stock factory looks for are not in this app.)
        out.add(new MixAudioRenderer(context, getCodecAdapterFactory(), mediaCodecSelector, enableDecoderFallback,
                eventHandler, eventListener, (MixAudioSink) audioSink));
    }

    /**
     * The rate the device's mixer runs at, which AutoMix mode keeps the AudioTrack on so it is never
     * re-created between songs. 0 (keep each song's rate) if the platform does not say.
     */
    static int deviceOutputRate(Context context) {
        try {
            final AudioManager am = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
            final String rate = am == null ? null : am.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE);
            final int hz = rate == null ? 0 : Integer.parseInt(rate.trim());
            return hz >= 8000 && hz <= 192000 ? hz : 0;
        } catch (RuntimeException e) {
            return 0;
        }
    }
}
