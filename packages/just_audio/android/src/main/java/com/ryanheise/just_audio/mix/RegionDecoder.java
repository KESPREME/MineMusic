package com.ryanheise.just_audio.mix;

import android.media.AudioFormat;
import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import java.io.IOException;
import java.nio.ByteBuffer;

/**
 * Decodes the region of the incoming song a mix needs: from {@code cueMs} for {@code regionMs},
 * as float32 stereo at the sink's output rate (docs/PLAN-automix-v2.md section 3.5). MediaExtractor
 * plus MediaCodec, on the caller's worker thread; local files only (a streamed song is refused
 * upstream, plan risk R11). Not the analysis decoder: that one box-filters to 11 kHz and is for
 * measuring, this one is heard.
 */
final class RegionDecoder {
    /** The decoder starts this much before the cue: codecs need a frame of history to be exact. */
    private static final long PRE_ROLL_US = 100_000;
    private static final long DEQUEUE_US = 10_000;

    private RegionDecoder() {}

    /** Why a region could not be made; {@link #reason} is a short code the app logs and reports. */
    static final class MixException extends Exception {
        final String reason;

        MixException(String reason, String message) {
            super(message);
            this.reason = reason;
        }

        MixException(String reason, String message, Throwable cause) {
            super(message, cause);
            this.reason = reason;
        }
    }

    static final class Region {
        final ByteBuffer buffer;
        final int frames;

        Region(ByteBuffer buffer, int frames) {
            this.buffer = buffer;
            this.frames = frames;
        }
    }

    /**
     * @param outRate the sink's output rate
     * @param converters makes the sample-rate converter when the file's rate differs
     * @param deadlineNanos {@link System#nanoTime} after which the decode gives up ("timeout")
     */
    static Region decode(String path, long cueMs, long regionMs, int outRate, RateConverter.Factory converters,
                         long deadlineNanos) throws MixException {
        final int targetFrames = (int) Math.round(regionMs * outRate / 1000.0);
        final MediaExtractor extractor = new MediaExtractor();
        MediaCodec codec = null;
        RateConverter conv = null;
        try {
            extractor.setDataSource(path);
            int track = -1;
            MediaFormat format = null;
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                final MediaFormat f = extractor.getTrackFormat(i);
                final String mime = f.getString(MediaFormat.KEY_MIME);
                if (mime != null && mime.startsWith("audio/")) {
                    track = i;
                    format = f;
                    break;
                }
            }
            if (track < 0) throw new MixException("decode", "no audio track");
            extractor.selectTrack(track);
            final long cueUs = cueMs * 1000L;
            extractor.seekTo(Math.max(0, cueUs - PRE_ROLL_US), MediaExtractor.SEEK_TO_PREVIOUS_SYNC);

            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME));
            codec.configure(format, null, null, 0);
            codec.start();

            int srcRate = format.containsKey(MediaFormat.KEY_SAMPLE_RATE)
                    ? format.getInteger(MediaFormat.KEY_SAMPLE_RATE) : 44100;
            int channels = format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)
                    ? format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) : 2;
            boolean floatPcm = false;
            RegionAssembler assembler = null;

            final MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            boolean inputDone = false;
            boolean outputDone = false;
            int idleSpins = 0;
            while (!outputDone) {
                if (System.nanoTime() > deadlineNanos) throw new MixException("timeout", "region decode took too long");
                // Every free input buffer is filled before an output is waited for: with one packet in and
                // one out per turn the software decoder was never given two packets to work on.
                while (!inputDone) {
                    final int inIndex = codec.dequeueInputBuffer(0);
                    if (inIndex < 0) break;
                    final ByteBuffer in = codec.getInputBuffer(inIndex);
                    final int size = in == null ? -1 : extractor.readSampleData(in, 0);
                    if (size < 0) {
                        codec.queueInputBuffer(inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                        inputDone = true;
                    } else {
                        codec.queueInputBuffer(inIndex, 0, size, extractor.getSampleTime(), 0);
                        extractor.advance();
                    }
                }

                final int outIndex = codec.dequeueOutputBuffer(info, DEQUEUE_US);
                if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    final MediaFormat of = codec.getOutputFormat();
                    if (of.containsKey(MediaFormat.KEY_SAMPLE_RATE)) srcRate = of.getInteger(MediaFormat.KEY_SAMPLE_RATE);
                    if (of.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) channels = of.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                    floatPcm = of.containsKey(MediaFormat.KEY_PCM_ENCODING)
                            && of.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT;
                    assembler = null; // rebuilt below for the (possibly new) output format
                } else if (outIndex >= 0) {
                    idleSpins = 0;
                    final ByteBuffer buf = codec.getOutputBuffer(outIndex);
                    if (buf != null && info.size > 0) {
                        if (channels < 1 || channels > 2) {
                            throw new MixException("format", "incoming song has " + channels + " channels");
                        }
                        if (assembler == null) {
                            if (conv != null) conv.close();
                            conv = null;
                            if (srcRate != outRate) {
                                conv = converters == null ? null : converters.create(srcRate, outRate);
                                if (conv == null) throw new MixException("format", "cannot convert " + srcRate + " Hz");
                            }
                            assembler = new RegionAssembler(srcRate, outRate, channels, floatPcm, cueUs, targetFrames, conv);
                        }
                        assembler.offer(buf, info.offset, info.size, info.presentationTimeUs);
                    }
                    codec.releaseOutputBuffer(outIndex, false);
                    if (assembler != null && assembler.full()) break;
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outputDone = true;
                } else if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (inputDone && ++idleSpins > 500) throw new MixException("decode", "decoder stalled");
                }
            }
            if (assembler == null) throw new MixException("decode", "the song has no audio at the cue");
            assembler.finish();
            return new Region(assembler.buffer(), assembler.frames());
        } catch (IOException | IllegalStateException | IllegalArgumentException e) {
            throw new MixException("decode", "decode failed: " + e.getMessage(), e);
        } finally {
            if (codec != null) {
                try { codec.stop(); } catch (Exception ignored) { /* released below */ }
                try { codec.release(); } catch (Exception ignored) { /* nothing to do */ }
            }
            extractor.release();
            if (conv != null) conv.close();
        }
    }
}
