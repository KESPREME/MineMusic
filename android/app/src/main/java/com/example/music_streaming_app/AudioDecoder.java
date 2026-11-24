package com.example.music_streaming_app;

import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.ShortBuffer;

/**
 * Decodes an audio file (any container/codec the platform plays: AAC in MP4,
 * Opus in WebM, MP3, FLAC...) to 16-bit PCM at a low sample rate, for analysis
 * only. Nothing here is heard.
 *
 * Mono at 11 025 Hz is 22 KB per second of audio: four minutes of music is
 * about 5 MB, and everything AutoMix measures (the level envelope, the beat,
 * where the music stops) survives that rate. Stereo doubles that, and is what
 * the loudness meter needs: BS.1770 sums the power of the two channels, which
 * a mono downmix cannot reproduce (it read up to 3 dB low on wide mixes). The
 * decoder does the rate conversion itself, so only the small result crosses
 * into Dart.
 *
 * Runs on the caller's thread; the plugin calls it from a background thread.
 */
final class AudioDecoder {
    private AudioDecoder() {}

    /** Thrown for anything that means "this file cannot be analysed". */
    static final class DecodeException extends Exception {
        DecodeException(String message) { super(message); }
        DecodeException(String message, Throwable cause) { super(message, cause); }
    }

    /**
     * @param path        a file path
     * @param outRate     the sample rate to produce, Hz
     * @param maxSeconds  stop after this much audio (a guard against a runaway file)
     * @param outChannels 1 for a mono mix-down, 2 for interleaved left/right
     *                    (a mono source is written to both)
     * @return little-endian 16-bit samples
     */
    static byte[] decodeToPcm16(String path, int outRate, int maxSeconds, int outChannels)
            throws DecodeException {
        return decodeToPcm16(path, outRate, maxSeconds, outChannels, 0);
    }

    /**
     * @param startMs where in the song to start, ms: the decoder seeks to the sync sample before it and
     *                drops what comes before it, so the first sample written is the one at {@code startMs}
     *                (a tail of the song, for a first-pass analysis). 0 reads from the start.
     */
    static byte[] decodeToPcm16(String path, int outRate, int maxSeconds, int outChannels, long startMs)
            throws DecodeException {
        final boolean stereo = outChannels >= 2;
        final long startUs = Math.max(0L, startMs) * 1000L;
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec codec = null;
        try {
            extractor.setDataSource(path);

            int track = -1;
            MediaFormat format = null;
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat f = extractor.getTrackFormat(i);
                String mime = f.getString(MediaFormat.KEY_MIME);
                if (mime != null && mime.startsWith("audio/")) {
                    track = i;
                    format = f;
                    break;
                }
            }
            if (track < 0 || format == null) throw new DecodeException("no audio track");
            extractor.selectTrack(track);
            if (startUs > 0) extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC);

            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME));
            codec.configure(format, null, null, 0);
            codec.start();

            int srcRate = format.containsKey(MediaFormat.KEY_SAMPLE_RATE)
                    ? format.getInteger(MediaFormat.KEY_SAMPLE_RATE) : 44100;
            int channels = format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)
                    ? format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) : 2;

            ByteBuffer out = ByteBuffer.allocate(Math.max(1, outRate * 2 * (stereo ? 2 : 1) * 120));
            out.order(ByteOrder.LITTLE_ENDIAN);

            // Box-filter resampler: average every input sample that falls into
            // one output sample. Cheap, and plenty for an analysis signal.
            double step = (double) outRate / srcRate;
            double pos = 0.0;
            double sumL = 0.0;
            double sumR = 0.0;
            int n = 0;
            long maxOut = (long) outRate * maxSeconds;
            long produced = 0;

            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            boolean inputDone = false;
            boolean outputDone = false;
            long idleSpins = 0;

            while (!outputDone && produced < maxOut) {
                if (!inputDone) {
                    int inIndex = codec.dequeueInputBuffer(10_000);
                    if (inIndex >= 0) {
                        ByteBuffer in = codec.getInputBuffer(inIndex);
                        int size = in == null ? -1 : extractor.readSampleData(in, 0);
                        if (size < 0) {
                            codec.queueInputBuffer(inIndex, 0, 0, 0,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            inputDone = true;
                        } else {
                            codec.queueInputBuffer(inIndex, 0, size,
                                    extractor.getSampleTime(), 0);
                            extractor.advance();
                        }
                    }
                }

                int outIndex = codec.dequeueOutputBuffer(info, 10_000);
                if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    MediaFormat of = codec.getOutputFormat();
                    if (of.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                        srcRate = of.getInteger(MediaFormat.KEY_SAMPLE_RATE);
                        step = (double) outRate / srcRate;
                    }
                    if (of.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                        channels = of.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                    }
                } else if (outIndex >= 0) {
                    idleSpins = 0;
                    ByteBuffer buf = codec.getOutputBuffer(outIndex);
                    if (buf != null && info.size > 0) {
                        buf.position(info.offset);
                        buf.limit(info.offset + info.size);
                        ShortBuffer shorts = buf.order(ByteOrder.nativeOrder()).asShortBuffer();
                        int frames = shorts.remaining() / Math.max(1, channels);
                        for (int f = 0; f < frames; f++) {
                            // Channels 0 and 1 are left and right; anything past
                            // them (a surround file) is skipped, and a mono file
                            // feeds both sides.
                            int l = shorts.get();
                            int r = channels >= 2 ? shorts.get() : l;
                            for (int c = 2; c < channels; c++) shorts.get();
                            // Before the start the caller asked for (the seek lands on the sync sample before it).
                            if (startUs > 0 && info.presentationTimeUs + (long) (f * 1_000_000.0 / srcRate) < startUs) continue;
                            sumL += l;
                            sumR += r;
                            n++;
                            pos += step;
                            if (pos >= 1.0) {
                                pos -= 1.0;
                                if (out.remaining() < 4) out = grow(out);
                                if (stereo) {
                                    out.putShort((short) Math.round(sumL / n));
                                    out.putShort((short) Math.round(sumR / n));
                                } else {
                                    out.putShort((short) Math.round((sumL + sumR) / (2.0 * n)));
                                }
                                produced++;
                                sumL = 0.0;
                                sumR = 0.0;
                                n = 0;
                            }
                        }
                    }
                    codec.releaseOutputBuffer(outIndex, false);
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        outputDone = true;
                    }
                } else if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    // Nothing ready yet. A decoder that never produces is stuck:
                    // give up rather than spin forever.
                    if (inputDone && ++idleSpins > 500) {
                        throw new DecodeException("decoder stalled");
                    }
                }
            }

            byte[] result = new byte[out.position()];
            out.flip();
            out.get(result);
            return result;
        } catch (IOException | IllegalStateException | IllegalArgumentException e) {
            throw new DecodeException("decode failed: " + e.getMessage(), e);
        } finally {
            if (codec != null) {
                try { codec.stop(); } catch (Exception ignored) {}
                try { codec.release(); } catch (Exception ignored) {}
            }
            extractor.release();
        }
    }

    /** Mono float samples and how many of them are valid. */
    static final class MonoFloat {
        final float[] samples;
        final int length;

        MonoFloat(float[] samples, int length) {
            this.samples = samples;
            this.length = length;
        }
    }

    /**
     * The second profile, for the beat network: the file as MONO float at [outRate] Hz (the two
     * channels averaged, then a proper low-pass resample, see {@link StreamResampler}). The first
     * profile ({@link #decodeToPcm16}, the one tempo, loudness and the cues are measured on) is
     * untouched.
     *
     * <p>Four minutes at 22 050 Hz is 21 MB of float. Stops after [maxSeconds] of OUTPUT audio.
     */
    static MonoFloat decodeToMonoFloat(String path, int outRate, int maxSeconds) throws DecodeException {
        MediaExtractor extractor = new MediaExtractor();
        MediaCodec codec = null;
        try {
            extractor.setDataSource(path);

            int track = -1;
            MediaFormat format = null;
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat f = extractor.getTrackFormat(i);
                String mime = f.getString(MediaFormat.KEY_MIME);
                if (mime != null && mime.startsWith("audio/")) {
                    track = i;
                    format = f;
                    break;
                }
            }
            if (track < 0 || format == null) throw new DecodeException("no audio track");
            extractor.selectTrack(track);

            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME));
            codec.configure(format, null, null, 0);
            codec.start();

            int srcRate = format.containsKey(MediaFormat.KEY_SAMPLE_RATE)
                    ? format.getInteger(MediaFormat.KEY_SAMPLE_RATE) : 44100;
            int channels = format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)
                    ? format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) : 2;
            boolean floatPcm = false;

            final long maxOut = (long) outRate * maxSeconds;
            final float[][] acc = {new float[outRate * 30]};
            final int[] accLen = {0};
            final StreamResampler.Sink sink = (samples, count) -> {
                if (accLen[0] + count > acc[0].length) {
                    acc[0] = java.util.Arrays.copyOf(acc[0], Math.max(accLen[0] + count, acc[0].length * 2));
                }
                System.arraycopy(samples, 0, acc[0], accLen[0], count);
                accLen[0] += count;
            };
            StreamResampler resampler = new StreamResampler(srcRate, outRate);
            float[] block = new float[8192];

            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            boolean inputDone = false;
            boolean outputDone = false;
            long idleSpins = 0;

            while (!outputDone && accLen[0] < maxOut) {
                if (!inputDone) {
                    int inIndex = codec.dequeueInputBuffer(10_000);
                    if (inIndex >= 0) {
                        ByteBuffer in = codec.getInputBuffer(inIndex);
                        int size = in == null ? -1 : extractor.readSampleData(in, 0);
                        if (size < 0) {
                            codec.queueInputBuffer(inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM);
                            inputDone = true;
                        } else {
                            codec.queueInputBuffer(inIndex, 0, size, extractor.getSampleTime(), 0);
                            extractor.advance();
                        }
                    }
                }

                int outIndex = codec.dequeueOutputBuffer(info, 10_000);
                if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    MediaFormat of = codec.getOutputFormat();
                    if (of.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                        channels = of.getInteger(MediaFormat.KEY_CHANNEL_COUNT);
                    }
                    if (android.os.Build.VERSION.SDK_INT >= 24 && of.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                        floatPcm = of.getInteger(MediaFormat.KEY_PCM_ENCODING)
                                == android.media.AudioFormat.ENCODING_PCM_FLOAT;
                    }
                    if (of.containsKey(MediaFormat.KEY_SAMPLE_RATE)
                            && of.getInteger(MediaFormat.KEY_SAMPLE_RATE) != srcRate) {
                        resampler.finish(sink);
                        srcRate = of.getInteger(MediaFormat.KEY_SAMPLE_RATE);
                        resampler = new StreamResampler(srcRate, outRate);
                    }
                } else if (outIndex >= 0) {
                    idleSpins = 0;
                    ByteBuffer buf = codec.getOutputBuffer(outIndex);
                    if (buf != null && info.size > 0) {
                        buf.position(info.offset);
                        buf.limit(info.offset + info.size);
                        buf.order(ByteOrder.nativeOrder());
                        final int ch = Math.max(1, channels);
                        final java.nio.FloatBuffer floats = floatPcm ? buf.asFloatBuffer() : null;
                        final ShortBuffer shorts = floatPcm ? null : buf.asShortBuffer();
                        final int frames = (floatPcm ? floats.remaining() : shorts.remaining()) / ch;
                        int n = 0;
                        for (int f = 0; f < frames; f++) {
                            // Channels 0 and 1 are left and right; a mono file is both; more are skipped.
                            float l;
                            float r;
                            if (floatPcm) {
                                l = floats.get();
                                r = ch >= 2 ? floats.get() : l;
                                for (int c = 2; c < ch; c++) floats.get();
                            } else {
                                l = shorts.get() / 32768f;
                                r = ch >= 2 ? shorts.get() / 32768f : l;
                                for (int c = 2; c < ch; c++) shorts.get();
                            }
                            block[n++] = 0.5f * (l + r);
                            if (n == block.length) {
                                resampler.push(block, n, sink);
                                n = 0;
                            }
                        }
                        if (n > 0) resampler.push(block, n, sink);
                    }
                    codec.releaseOutputBuffer(outIndex, false);
                    if ((info.flags & MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        outputDone = true;
                    }
                } else if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (inputDone && ++idleSpins > 500) {
                        throw new DecodeException("decoder stalled");
                    }
                }
            }
            resampler.finish(sink);
            return new MonoFloat(acc[0], (int) Math.min(accLen[0], maxOut));
        } catch (IOException | IllegalStateException | IllegalArgumentException e) {
            throw new DecodeException("decode failed: " + e.getMessage(), e);
        } finally {
            if (codec != null) {
                try { codec.stop(); } catch (Exception ignored) {}
                try { codec.release(); } catch (Exception ignored) {}
            }
            extractor.release();
        }
    }
    private static ByteBuffer grow(ByteBuffer old) {
        ByteBuffer bigger = ByteBuffer.allocate(old.capacity() * 2);
        bigger.order(ByteOrder.LITTLE_ENDIAN);
        old.flip();
        bigger.put(old);
        return bigger;
    }
}
