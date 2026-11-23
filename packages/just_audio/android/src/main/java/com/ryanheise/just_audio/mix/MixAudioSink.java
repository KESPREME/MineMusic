package com.ryanheise.just_audio.mix;

import androidx.annotation.Nullable;
import androidx.annotation.RequiresApi;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.exoplayer.audio.AudioOffloadSupport;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.ForwardingAudioSink;
import java.io.File;
import java.nio.ByteBuffer;

/**
 * The AutoMix hook in ExoPlayer's audio path: a {@link ForwardingAudioSink}
 * around the stock {@code DefaultAudioSink}.
 *
 * <p>This is the PASS mode of the sink state machine in docs/PLAN-automix-v2.md
 * section 3.3 and the only mode in P1a. Every call is forwarded untouched, so
 * with AutoMix off playback is byte-identical to stock just_audio (gapless,
 * start latency, offload, equalizer effects bound to the audio session id).
 * The deviations, all inert until switched on in {@link MixControl}:
 *
 * <ul>
 *   <li>AutoMix mode: {@link #getFormatOffloadSupport} answers "unsupported"
 *       and {@link #setOffloadMode} forces {@code OFFLOAD_MODE_DISABLED}, so
 *       ExoPlayer decodes to PCM (offloaded audio is compressed and never
 *       reaches a PCM sink). Takes effect at the next configuration.
 *   <li>Registers itself in {@link MixControl} by audio session id, so a later
 *       arm/renderer call can find the sink of a given player.
 *   <li>Dump: copies what {@code handleBuffer} accepted to disk (see
 *       {@link PcmDump}); one volatile read per buffer when off.
 * </ul>
 */
public final class MixAudioSink extends ForwardingAudioSink {
    private final PcmDump dump;
    private int sessionId = C.AUDIO_SESSION_ID_UNSET;
    private volatile Format lastFormat;

    /** @param dumpDir where the debug dump goes; null disables the dump for this sink. */
    public MixAudioSink(AudioSink delegate, @Nullable File dumpDir) {
        super(delegate);
        this.dump = new PcmDump(dumpDir);
    }

    @Override
    public AudioOffloadSupport getFormatOffloadSupport(Format format) {
        if (MixControl.isAutoMixMode()) {
            return AudioOffloadSupport.DEFAULT_UNSUPPORTED;
        }
        return super.getFormatOffloadSupport(format);
    }

    @Override
    @RequiresApi(29)
    public void setOffloadMode(@OffloadMode int offloadMode) {
        super.setOffloadMode(MixControl.isAutoMixMode() ? AudioSink.OFFLOAD_MODE_DISABLED : offloadMode);
    }

    @Override
    public void setAudioSessionId(int audioSessionId) {
        if (audioSessionId != sessionId) {
            MixControl.unregister(sessionId, this);
            sessionId = audioSessionId;
            if (audioSessionId != C.AUDIO_SESSION_ID_UNSET) {
                MixControl.register(audioSessionId, this);
            }
            dump.setSessionId(audioSessionId);
        }
        super.setAudioSessionId(audioSessionId);
    }

    @Override
    public void configure(Format inputFormat, int specifiedBufferSize, @Nullable int[] outputChannels)
            throws ConfigurationException {
        lastFormat = inputFormat;
        if (MixControl.isDump()) {
            dump.onConfigure(inputFormat);
        }
        super.configure(inputFormat, specifiedBufferSize, outputChannels);
    }

    @Override
    public boolean handleBuffer(ByteBuffer buffer, long presentationTimeUs, int encodedAccessUnitCount)
            throws InitializationException, WriteException {
        if (!MixControl.isDump()) {
            return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount);
        }
        int start = buffer.position();
        boolean done = super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount);
        dump.record(buffer, start, buffer.position(), presentationTimeUs, done);
        return done;
    }

    @Override
    public void handleDiscontinuity() {
        if (MixControl.isDump()) {
            dump.onEvent("discontinuity");
        }
        super.handleDiscontinuity();
    }

    @Override
    public void flush() {
        if (MixControl.isDump()) {
            dump.onEvent("flush");
        }
        super.flush();
    }

    @Override
    public void reset() {
        dump.close();
        super.reset();
    }

    @Override
    public void release() {
        MixControl.unregister(sessionId, this);
        dump.close();
        super.release();
    }

    /** Called by {@link MixControl#setDump} on every live sink. */
    void onDumpSwitched(boolean on) {
        dump.onSwitched(on);
        Format format = lastFormat;
        if (on && format != null) {
            dump.onConfigure(format);
        }
    }
}
