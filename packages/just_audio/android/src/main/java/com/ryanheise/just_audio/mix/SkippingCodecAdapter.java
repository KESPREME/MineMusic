package com.ryanheise.just_audio.mix;

import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Bundle;
import android.os.Handler;
import android.os.PersistableBundle;
import android.view.Surface;
import androidx.annotation.Nullable;
import androidx.annotation.RequiresApi;
import androidx.media3.common.C;
import androidx.media3.decoder.CryptoInfo;
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter;
import java.nio.ByteBuffer;
import java.util.ArrayDeque;

/**
 * A codec that can be told not to decode a packet. A mix ends where the plan says, often many seconds
 * before the outgoing song does; the player still has to get through the rest of that song to reach
 * the incoming one, and decoding it only for the sink to drop it took 5 s for 11 s of music on a
 * OnePlus 13R, with a third of a second in the AudioTrack: the song stuttered after the mix.
 *
 * <p>A skipped packet never reaches the codec: its input buffer is handed out again for the next one.
 * The LAST skipped packet of a stream does go in, before whatever follows it: MediaCodecRenderer tells
 * where one song ends by the timestamp of its last queued packet coming out of the decoder.
 *
 * <p>With nothing to skip every call goes straight through. Used on the playback thread only.
 */
final class SkippingCodecAdapter implements MediaCodecAdapter {
    /** Says which packets need not be decoded. */
    interface Policy {
        long KEEP = Long.MIN_VALUE;

        /** {@link #KEEP}, or the stream the packet about to be queued belongs to when it can be skipped. */
        long skippedStream(long presentationTimeUs);
    }

    private final MediaCodecAdapter codec;
    private final Policy policy;
    private final ArrayDeque<Integer> free = new ArrayDeque<>();

    private int heldIndex = C.INDEX_UNSET;
    private int heldOffset;
    private int heldSize;
    private long heldTimeUs;
    private int heldFlags;
    private long heldStream;

    SkippingCodecAdapter(MediaCodecAdapter codec, Policy policy) {
        this.codec = codec;
        this.policy = policy;
    }

    @Override
    public int dequeueInputBufferIndex() {
        final Integer index = free.poll();
        return index != null ? index : codec.dequeueInputBufferIndex();
    }

    @Override
    public void queueInputBuffer(int index, int offset, int size, long presentationTimeUs, int flags) {
        final boolean end = (flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0;
        final long stream = end || size == 0 ? Policy.KEEP : policy.skippedStream(presentationTimeUs);
        if (stream == Policy.KEEP) {
            queueHeld();
            codec.queueInputBuffer(index, offset, size, presentationTimeUs, flags);
            return;
        }
        if (heldIndex != C.INDEX_UNSET) {
            if (heldStream == stream) free.add(heldIndex);
            else queueHeld();
        }
        heldIndex = index;
        heldOffset = offset;
        heldSize = size;
        heldTimeUs = presentationTimeUs;
        heldFlags = flags;
        heldStream = stream;
    }

    private void queueHeld() {
        if (heldIndex == C.INDEX_UNSET) return;
        final int index = heldIndex;
        heldIndex = C.INDEX_UNSET;
        codec.queueInputBuffer(index, heldOffset, heldSize, heldTimeUs, heldFlags);
    }

    @Override
    public void queueSecureInputBuffer(int index, int offset, CryptoInfo info, long presentationTimeUs, int flags) {
        queueHeld();
        codec.queueSecureInputBuffer(index, offset, info, presentationTimeUs, flags);
    }

    /** The codec takes all its buffers back. */
    private void forget() {
        free.clear();
        heldIndex = C.INDEX_UNSET;
    }

    @Override
    public void flush() {
        forget();
        codec.flush();
    }

    @Override
    public void release() {
        forget();
        codec.release();
    }

    // ---- as they are -----------------------------------------------------------------------------

    @Override
    public int dequeueOutputBufferIndex(MediaCodec.BufferInfo bufferInfo) {
        return codec.dequeueOutputBufferIndex(bufferInfo);
    }

    @Override
    public MediaFormat getOutputFormat() {
        return codec.getOutputFormat();
    }

    @Nullable
    @Override
    public ByteBuffer getInputBuffer(int index) {
        return codec.getInputBuffer(index);
    }

    @Nullable
    @Override
    public ByteBuffer getOutputBuffer(int index) {
        return codec.getOutputBuffer(index);
    }

    @Override
    public void releaseOutputBuffer(int index, boolean render) {
        codec.releaseOutputBuffer(index, render);
    }

    @Override
    public void releaseOutputBuffer(int index, long renderTimeStampNs) {
        codec.releaseOutputBuffer(index, renderTimeStampNs);
    }

    @Override
    public void setOnFrameRenderedListener(OnFrameRenderedListener listener, Handler handler) {
        codec.setOnFrameRenderedListener(listener, handler);
    }

    @Override
    public boolean registerOnBufferAvailableListener(OnBufferAvailableListener listener) {
        return codec.registerOnBufferAvailableListener(listener);
    }

    @Override
    public void setOutputSurface(Surface surface) {
        codec.setOutputSurface(surface);
    }

    @Override
    public void setParameters(Bundle params) {
        codec.setParameters(params);
    }

    @Override
    public void setVideoScalingMode(@C.VideoScalingMode int scalingMode) {
        codec.setVideoScalingMode(scalingMode);
    }

    @Override
    public boolean needsReconfiguration() {
        return codec.needsReconfiguration();
    }

    @Override
    @RequiresApi(26)
    public PersistableBundle getMetrics() {
        return codec.getMetrics();
    }
}
