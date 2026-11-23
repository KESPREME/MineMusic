package com.ryanheise.just_audio.mix;

import android.content.Context;
import androidx.annotation.Nullable;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.audio.AudioSink;
import java.io.File;

/**
 * {@link DefaultRenderersFactory} whose audio sink is wrapped in a
 * {@link MixAudioSink}. This is the one hook AutoMix needs into just_audio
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
        return new MixAudioSink(sink, new File(context.getCacheDir(), "mixdump"));
    }
}
