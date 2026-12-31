package com.ryanheise.just_audio.mix;

import android.util.Log;
import androidx.annotation.Nullable;
import androidx.annotation.RequiresApi;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.exoplayer.audio.AudioOffloadSupport;
import androidx.media3.exoplayer.audio.AudioSink;
import androidx.media3.exoplayer.audio.ForwardingAudioSink;
import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;

/**
 * The AutoMix hook in ExoPlayer's audio path: a {@link ForwardingAudioSink} around the stock
 * {@code DefaultAudioSink}, and the state machine of docs/PLAN-automix-v2.md section 3.3.
 *
 * <p><b>With AutoMix mode off</b> (the default) this is a pure forwarder: every call reaches the
 * delegate untouched, so playback is byte-identical to stock just_audio. The same holds, for the
 * life of one stream configuration, for anything that is not 16-bit or float stereo PCM.
 *
 * <p><b>With AutoMix mode on</b> a stereo PCM configuration runs through a float pipeline at one
 * fixed output rate (the device's): input -> float -> [sample-rate conversion] -> a
 * {@link #fifoFramesFor FIFO} -> back to the input's encoding -> delegate. The AudioTrack is
 * configured once for that rate, so it is not re-created between songs of different rates, and
 * the FIFO's delay is constant, which is what lets the renderer's limiter lookahead start a mix
 * without shifting the audio: the FIFO holds exactly the frames the renderer's startup latency
 * would otherwise delay. In PASS the pipeline is lossless for 16-bit and float input at the
 * device rate.
 *
 * <pre>
 *   PASS --arm--> ARMED --first frame at/after takeoverMs--> RENDER   A's frames go through the
 *    ^                                                         |      MixRenderer; its output
 *    |                                                         |      (mix) replaces them
 *    |   renderer fed everything it needs ---------------------+
 *    |        |                                                |  A ended first
 *    |        v                                                v
 *    |      DROP  (A's tail is not played)                   TAIL   the renderer runs on alone
 *    |        |    A ended                                    |     while the next song's first
 *    |        v                                               |     buffer is held (handleBuffer
 *    +-- COLLECT <------------------------------------------+      returns false)
 *        read the next song's first frames, find the lag, crossfade 10 ms, back to PASS
 * </pre>
 *
 * <p>In DROP and COLLECT the renderer plays on: the incoming song alone, from the decoded region (the
 * RUNWAY). The player needs a second or more to get past what is left of A and have its own copy of
 * the next song decoded, the AudioTrack holds a third of one, and the difference used to be heard as the
 * song stopping dead after its mix. The splice happens wherever the runway has got to.
 *
 * <p>A renderer with a {@link MixRenderer#variableRate variable rate} plays A faster or slower than it
 * arrives: A's frames are pushed (input frames) and the mix pulled (output frames), so the two are
 * counted apart. Such a renderer produces nothing for its first ~150 ms of input while it buffers;
 * the player decodes far ahead of the AudioTrack, so nothing is heard of it.
 *
 * <p>Threading: everything runs on ExoPlayer's playback thread; {@link #arm} and
 * {@link #requestAbort} may be called from any thread and only leave a request that the playback
 * thread picks up at its next call.
 */
public final class MixAudioSink extends ForwardingAudioSink {
    private static final String TAG = "MixSink";

    /** Frames the pipeline handles at a time. */
    static final int BLOCK = 2048;
    /** The ramp-out of an aborted mix (never a hard cut) and the fade-in of the dry stream after it. */
    static final int ABORT_RAMP_MS = 120;
    static final int ABORT_FADE_IN_MS = 10;
    /** Splice search window and lag range at 48 kHz (scaled with the rate), and the crossfade. */
    static final int SPLICE_WINDOW_FRAMES_48K = 4096;
    /**
     * The player starts the incoming song on the first whole packet after the resume point, so its copy is up
     * to a packet behind, and a little more when the container rounds its timestamps: 20 ms of Opus, 23 ms
     * of AAC, 26 ms of MP3. (20 ms of range missed the lag now and then and joined the copies out of step.)
     */
    static final int SPLICE_LAG_FRAMES_48K = 1536;
    static final int SPLICE_CROSSFADE_MS = 10;
    /** A block that takes longer than this share of its own duration counts as an underrun. */
    static final double UNDERRUN_SHARE = 0.8;
    static final int UNDERRUN_LIMIT = 3;
    /** Below this correlation the two copies of the incoming song are not trusted to be aligned. */
    static final double MIN_CORRELATION = 0.2;
    /** From this correlation the two copies are the same audio and cross linearly. */
    static final double COHERENT_CORRELATION = 0.8;

    /** The renderer's startup latency (its limiter lookahead) in frames at {@code sampleRate}. */
    public static int fifoFramesFor(int sampleRate) {
        final int look = Math.max(8, (int) Math.round(1.5 * sampleRate / 1000.0));
        return 16 + look - 1;
    }

    enum State { PASS, ARMED, RENDER, TAIL, DROP, COLLECT }

    private final PcmDump dump;
    private final PcmDump renderDump;
    private final int deviceRate;
    @Nullable private final RateConverter.Factory converters;
    private int sessionId = C.AUDIO_SESSION_ID_UNSET;
    private volatile Format lastFormat;

    // ---- the configuration ---------------------------------------------------------------------
    private volatile boolean pipe;
    private volatile int outRate;
    private volatile int fifoL;
    private boolean floatPcm;
    @Nullable private Format outFormat;
    @Nullable private RateConverter conv;
    private ByteBuffer convIn;
    private ByteBuffer convOut;
    private FloatBuffer convInF;
    private FloatBuffer convOutF;
    private float[] convTmp;
    private final PcmFrames.Dither dither = new PcmFrames.Dither();

    // ---- output staging: `staged` is being filled, `pending` is what the delegate has been offered
    private ByteBuffer staged = newBytes(1 << 16);
    private ByteBuffer spare = newBytes(1 << 16);
    private ByteBuffer pending;
    private boolean pendingActive;
    private long stagedPtsUs;
    private long pendingPtsUs;
    private long emitIdx;
    private long anchorEmitIdx;
    private long anchorPtsUs;
    /** Where the frames offered to the delegate so far end, on the timestamps it was given; unset after a flush. */
    private long writtenEndUs = C.TIME_UNSET;
    /** A timestamp this far from {@link #writtenEndUs} is a jump (the delegate's own limit is 200 ms). */
    static final long JUMP_US = 100_000;
    // ---- the stream ----------------------------------------------------------------------------
    private float[] fifo = new float[0];
    private int fifoCount;
    private long streamOffsetUs;
    private long latestOffsetUs;
    private boolean needBase = true;
    private long contentIdx;
    private long baseIdx;
    private long baseMediaUs;
    private boolean endFlushed;
    private int fadeInRemaining;
    private int fadeInTotal;
    private final float[] blk = new float[2 * BLOCK];
    private final float[] one = new float[2];

    // ---- the mix --------------------------------------------------------------------------------
    private volatile State state = State.PASS;
    private final AtomicReference<MixArm> armRequest = new AtomicReference<>();
    private volatile String abortRequest;
    @Nullable private MixArm armed;
    private long takeoverIdx = Long.MIN_VALUE;
    private long takeoverFrameForLog;
    private boolean aEnded;
    private ByteBuffer rA;
    private ByteBuffer rOut;
    private FloatBuffer rAF;
    private FloatBuffer rOutF;
    private final float[] rBlock = new float[2 * BLOCK];
    private boolean variableRate;
    /** A frames pushed into a variable-rate renderer: INPUT frames. */
    private long rPushed;
    /** Output frames the renderer is asked for, and has produced: the FIFO's worth, the mix, the splice's. */
    private long rOutLimit;
    private long rQ;
    private int mixFrames;
    private int extFrames;
    private int spliceWindow;
    private int spliceLag;
    private int spliceFade;
    private float[] ext = new float[0];
    private int extCount;
    private float[] eStore = new float[0];
    private int eCount;
    private long eBaseIdx;
    private long ePtsUs;
    private boolean eBaseSet;
    private long mixEmitted;
    private long handoffFrames;
    private boolean handoffSent;
    private boolean ramping;
    private int rampLen;
    private int rampPos;
    private String rampReason;
    private int underruns;
    /** Frames of the incoming song alone played after the mix, and how many there can be. */
    private int runwayOut;
    private int runwayMax;
    // When the mix was rendered to its end, when the incoming song's first frames came, and how many
    // buffers they took: what lies between them and the splice is silence once the AudioTrack runs dry.
    private long renderedNs;
    private long collectNs;
    private int collected;
    /** Media time of the incoming song before which its frames are not played; TIME_UNSET = play all. */
    private long clipStartUs = C.TIME_UNSET;

    /** The offset of the incoming song's stream, once its first packet has been asked about. */
    private long nextOffsetUs = C.TIME_UNSET;
    private long prerollFrames;
    private int foundLag;
    private double foundCorrelation;
    private boolean spliceDone;
    private boolean renderDumping;
    private boolean renderDumpDraining;
    private NanoClock clock = System::nanoTime;

    /** Test seam for the underrun watch. */
    interface NanoClock {
        long nanos();
    }

    /** A sink that keeps each input's rate (no conversion). */
    public MixAudioSink(AudioSink delegate, @Nullable File dumpDir) {
        this(delegate, dumpDir, 0, null);
    }

    /**
     * @param dumpDir where the debug dump goes; null disables the dump for this sink.
     * @param deviceRate the fixed output rate in AutoMix mode, or 0 to keep each input's own rate.
     * @param converters makes sample-rate converters; null means none (a stream whose rate differs
     *     from {@code deviceRate} then bypasses the pipeline and cannot be mixed).
     */
    public MixAudioSink(AudioSink delegate, @Nullable File dumpDir, int deviceRate,
                        @Nullable RateConverter.Factory converters) {
        super(delegate);
        this.dump = new PcmDump(dumpDir);
        this.renderDump = new PcmDump(dumpDir == null ? null : new File(dumpDir, "render"));
        this.deviceRate = deviceRate;
        this.converters = converters;
    }

    private static ByteBuffer newBytes(int capacity) {
        return ByteBuffer.allocateDirect(capacity).order(ByteOrder.LITTLE_ENDIAN);
    }

    // ================================================================================================
    // AudioSink: offload, session, configuration
    // ================================================================================================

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
            renderDump.setSessionId(audioSessionId);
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
        final boolean wantPipe = MixControl.isAutoMixMode() && isMixable(inputFormat);
        if (!wantPipe) {
            if (pipe) leavePipe("configuration");
            super.configure(inputFormat, specifiedBufferSize, outputChannels);
            return;
        }

        final int rate = deviceRate > 0 ? deviceRate : inputFormat.sampleRate;
        RateConverter next = null;
        if (inputFormat.sampleRate != rate) {
            next = converters == null ? null : converters.create(inputFormat.sampleRate, rate);
            if (next == null) {
                // Cannot convert: this stream plays as it is, and mixes are refused for it.
                if (pipe) leavePipe("configuration");
                super.configure(inputFormat, specifiedBufferSize, outputChannels);
                return;
            }
        }
        if (pipe) {
            // A new song inside the pipeline: its predecessor's converter tail still belongs to it.
            finishConverter();
        }
        closeConverter();
        conv = next;
        final boolean newFloat = inputFormat.pcmEncoding == C.ENCODING_PCM_FLOAT;
        // Staged bytes are in the old encoding. (What the delegate already holds finishes under the old
        // configuration: it switches only at the start of its next buffer.)
        if (newFloat != floatPcm) staged.clear();
        if (!pipe) streamOffsetUs = latestOffsetUs;
        floatPcm = newFloat;
        if (conv != null) allocConverterBuffers();

        final int newL = fifoFramesFor(rate);
        if (!pipe || newL != fifoL || rate != outRate) {
            // First stream, or the output rate moved: restart the pipeline (a mix cannot span it).
            if (pipe) abortNow("rate-changed");
            fifoL = newL;
            fifo = new float[2 * newL];
            fifoCount = 0;
        }
        outRate = rate;
        outFormat = inputFormat.buildUpon().setSampleRate(rate).setChannelCount(2).build();
        pipe = true;
        endFlushed = false;
        needBase = true;
        super.configure(outFormat, specifiedBufferSize, outputChannels);
    }

    private static boolean isMixable(@Nullable Format f) {
        return f != null
                && MimeTypes.AUDIO_RAW.equals(f.sampleMimeType)
                && f.channelCount == 2
                && f.sampleRate > 0
                && (f.pcmEncoding == C.ENCODING_PCM_16BIT || f.pcmEncoding == C.ENCODING_PCM_FLOAT);
    }

    @Override
    public void setOutputStreamOffsetUs(long outputStreamOffsetUs) {
        // Remembered even before the first configuration: ExoPlayer may announce it first.
        latestOffsetUs = outputStreamOffsetUs;
        if (pipe && outputStreamOffsetUs != streamOffsetUs) {
            streamOffsetUs = outputStreamOffsetUs;
            onStreamBoundary();
        }
        super.setOutputStreamOffsetUs(outputStreamOffsetUs);
    }

    @Override
    public void handleDiscontinuity() {
        if (MixControl.isDump()) {
            dump.onEvent("discontinuity");
        }
        if (pipe) onStreamBoundary();
        super.handleDiscontinuity();
    }

    /**
     * Whether the stream with this offset is the outgoing song after its mix: everything still to come of
     * it is dropped here, so its packets need not be decoded. Playback thread.
     */
    boolean isDropping(long streamOffsetUs) {
        return state == State.DROP && !aEnded && streamOffsetUs == latestOffsetUs;
    }

    /**
     * What a clip needs decoded ahead of its start, us: an Opus decoder settles in 80 ms, and every other
     * codec here in less.
     */
    static final long DECODE_LEAD_US = 100_000;

    /**
     * Whether the packet at {@code timeUs} of the stream with this offset comes before what the mix leaves
     * of the incoming song. A clip is read from the seek point before its start, which in a WebM file is
     * up to 10 s earlier, and decoding all of that takes longer than the runway lasts. Playback thread.
     */
    boolean isBeforeResume(long timeUs, long streamOffsetUs) {
        final MixArm a = armed;
        if (a == null || !pipe || streamOffsetUs == C.TIME_UNSET) return false;
        if (!aEnded && streamOffsetUs == this.streamOffsetUs) return false;
        // The first stream after the outgoing song is the incoming one. With little of it left the song
        // after it is read before the splice is done, and that one starts from its own beginning.
        if (nextOffsetUs == C.TIME_UNSET) nextOffsetUs = streamOffsetUs;
        return streamOffsetUs == nextOffsetUs && timeUs - streamOffsetUs < resumeUs(a) - DECODE_LEAD_US;
    }

    /** The rate of the buffers coming in, before any conversion. */
    private int inputRate() {
        final Format f = lastFormat;
        return f != null && f.sampleRate > 0 ? f.sampleRate : Math.max(1, outRate);
    }

    private static long resumeUs(MixArm a) {
        return Math.round(a.resumeMs * 1000);
    }

    /** The next buffers belong to another item (or the stream jumped). */
    private void onStreamBoundary() {
        needBase = true;
        switch (state) {
            case PASS:
                break;
            case ARMED:
                abortNow("stream-changed");
                break;
            default:
                aEnded = true;
        }
    }

    // ================================================================================================
    // AudioSink: data
    // ================================================================================================

    @Override
    public boolean handleBuffer(ByteBuffer buffer, long presentationTimeUs, int encodedAccessUnitCount)
            throws InitializationException, WriteException {
        if (!pipe) {
            // Output staged before the pipeline was left is still owed, and goes first.
            if (pendingActive || staged.position() > 0) {
                if (!tryWrite()) return false;
            }
            writtenEndUs = C.TIME_UNSET; // the delegate is fed directly now: its own clock rules
            if (!MixControl.isDump()) {
                return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount);
            }
            int start = buffer.position();
            boolean done = super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount);
            dump.record(buffer, start, buffer.position(), presentationTimeUs, done);
            return done;
        }

        // What we already owe the delegate goes first, and nothing new is taken until it is in. Except on
        // the runway: that keeps the delegate full on purpose, and what comes in is not played as it is.
        if (!tryWrite() && state != State.DROP && state != State.COLLECT) return false;
        applyRequests();

        if (aEnded) {
            if (state == State.RENDER) state = State.TAIL;
            if (state == State.TAIL && !pumpTail()) return false;
            if (state == State.DROP) enterCollect();
        }
        if (state == State.COLLECT && canSplice()) {
            // Enough of the player's copy is in; it waits here until the delegate has taken the runway.
            maybeSplice();
            if (state == State.COLLECT || !tryWrite()) return false;
        }
        if (clipStartUs != C.TIME_UNSET) {
            final int skipped = skipToClipStart(buffer, presentationTimeUs);
            if (!buffer.hasRemaining()) {
                pumpRunway();
                return true;
            }
            presentationTimeUs += skipped * 1_000_000L / inputRate();
        }
        if (state == State.COLLECT) {
            final int start = buffer.position();
            collect(buffer, presentationTimeUs);
            if (MixControl.isDump()) {
                dump.record(buffer, start, buffer.position(), presentationTimeUs, true);
            }
            maybeSplice();
            tryWrite();
            pumpRunway();
            return true;
        }

        // An ordinary buffer of the song that is playing.
        if (needBase) {
            setBase(presentationTimeUs);
        }
        final int start = buffer.position();
        consume(buffer);
        if (MixControl.isDump()) {
            dump.record(buffer, start, buffer.position(), presentationTimeUs, true);
        }
        tryWrite();
        pumpRunway();
        return true;
    }

    /** Sets the media-time origin of the segment that starts with this buffer. */
    private void setBase(long ptsUs) {
        needBase = false;
        baseIdx = contentIdx;
        baseMediaUs = ptsUs - streamOffsetUs;
        // The oldest frame in the FIFO is fifoCount frames before this buffer in time.
        anchorEmitIdx = emitIdx;
        anchorPtsUs = ptsUs - framesToUs(fifoCount);
        if (state == State.ARMED && armed != null) resolveTakeover();
    }

    private long framesToUs(long frames) {
        return outRate <= 0 ? 0 : frames * 1_000_000L / outRate;
    }

    /** Takes all of {@code buffer}: convert, resample, and route the frames through the pipeline. */
    private void consume(ByteBuffer buffer) {
        final int bytesPerFrame = floatPcm ? 8 : 4;
        int frames = buffer.remaining() / bytesPerFrame;
        final ByteBuffer view = buffer.duplicate();
        int pos = buffer.position();
        while (frames > 0) {
            final int n = Math.min(frames, BLOCK);
            view.position(pos);
            if (conv == null) {
                PcmFrames.toFloat(view, floatPcm, blk, 0, n);
                routeBlock(blk, 0, n);
            } else {
                final int out = convert(view, n);
                if (out < 0) {
                    abortNow("converter");
                } else {
                    routeConverted(out);
                }
            }
            pos += n * bytesPerFrame;
            frames -= n;
        }
        buffer.position(buffer.limit());
    }

    /** Pushes {@code n} input frames at {@code view}'s position through the converter. */
    private int convert(ByteBuffer view, int n) {
        PcmFrames.toFloat(view, floatPcm, convTmp, 0, n);
        convInF.clear();
        convInF.put(convTmp, 0, 2 * n);
        return conv.process(convIn, n, convOut, convOut.capacity() / 8);
    }

    /** Frames the converter wrote into convOut go through the pipeline in BLOCK-sized pieces. */
    private void routeConverted(int frames) {
        int done = 0;
        while (done < frames) {
            final int n = Math.min(BLOCK, frames - done);
            convOutF.clear();
            convOutF.position(2 * done);
            convOutF.get(blk, 0, 2 * n);
            routeBlock(blk, 0, n);
            done += n;
        }
    }

    // ---- routing ----------------------------------------------------------------------------------

    private void routeBlock(float[] x, int off, int n) {
        while (n > 0) {
            int done;
            switch (state) {
                case PASS:
                    passBlock(x, off, n);
                    done = n;
                    break;
                case ARMED: {
                    if (takeoverIdx == Long.MIN_VALUE) {
                        passBlock(x, off, n);
                        done = n;
                        break;
                    }
                    final long rel = takeoverIdx - contentIdx;
                    if (rel >= n) {
                        passBlock(x, off, n);
                        done = n;
                    } else if (rel > 0) {
                        passBlock(x, off, (int) rel);
                        done = (int) rel;
                    } else {
                        startRender();
                        continue; // RENDER now, or PASS if it could not start
                    }
                    break;
                }
                case RENDER:
                    renderChunk(x, off, n);
                    done = n;
                    break;
                default: // DROP (and anything else that is not A's audio): not played
                    done = n;
            }
            contentIdx += done;
            off += done;
            n -= done;
        }
    }

    /** PASS: the FIFO delays everything by fifoL frames. */
    private void passBlock(float[] x, int off, int n) {
        final int l = fifoL;
        if (fadeInRemaining > 0) {
            applyFadeIn(x, off, n);
        }
        final boolean dith = conv != null;
        final int needOut = Math.max(0, fifoCount + n - l);
        final int fromFifo = Math.min(fifoCount, needOut);
        final int fromX = needOut - fromFifo;
        if (fromFifo > 0) emit(fifo, 0, fromFifo, 1f, dith);
        if (fromX > 0) emit(x, off, fromX, 1f, dith);
        // New FIFO = what is left of the old one, then the tail of x.
        final int keepOld = fifoCount - fromFifo;
        if (fromFifo > 0 && keepOld > 0) System.arraycopy(fifo, 2 * fromFifo, fifo, 0, 2 * keepOld);
        final int tailFrames = n - fromX;
        System.arraycopy(x, 2 * (off + fromX), fifo, 2 * keepOld, 2 * tailFrames);
        fifoCount = keepOld + tailFrames;
    }

    private void applyFadeIn(float[] x, int off, int n) {
        final int k = Math.min(n, fadeInRemaining);
        for (int i = 0; i < k; i++) {
            final float g = (float) (fadeInTotal - fadeInRemaining + i + 1) / fadeInTotal;
            x[2 * (off + i)] *= g;
            x[2 * (off + i) + 1] *= g;
        }
        fadeInRemaining -= k;
    }

    // ---- ARMED -> RENDER ---------------------------------------------------------------------------

    private void resolveTakeover() {
        final MixArm a = armed;
        if (a == null) return;
        final double targetUs = a.takeoverMs * 1000.0;
        // The first content frame whose media time is at or after the takeover.
        final long idx = baseIdx + (long) Math.ceil((targetUs - baseMediaUs) * outRate / 1_000_000.0);
        // Set before the check: a mix refused as late must log its own takeover frame, not the one
        // the previous mix left behind.
        takeoverFrameForLog = idx;
        if (idx < contentIdx) {
            abortNow("late");
            return;
        }
        takeoverIdx = idx;
    }

    private void startRender() {
        final MixArm a = armed;
        if (a == null) {
            state = State.PASS;
            return;
        }
        if (fifoCount != fifoL || a.renderer.latencyFrames() != fifoL) {
            abortNow(fifoCount != fifoL ? "late" : "latency");
            return;
        }
        mixFrames = a.renderer.mixFrames();
        spliceWindow = scaled(SPLICE_WINDOW_FRAMES_48K);
        spliceLag = scaled(SPLICE_LAG_FRAMES_48K);
        spliceFade = (int) Math.round(SPLICE_CROSSFADE_MS * outRate / 1000.0);
        extFrames = spliceWindow + spliceLag;
        rOutLimit = (long) fifoL + mixFrames + extFrames;
        variableRate = a.renderer.variableRate();
        rPushed = 0;
        rQ = 0;
        mixEmitted = 0;
        ext = new float[2 * (extFrames + BLOCK)];
        runwayOut = 0;
        runwayMax = a.renderer.runwayFrames();
        extCount = 0;
        eCount = 0;
        eBaseSet = false;
        handoffFrames = Math.round(a.handoffMs * outRate / 1000.0);
        handoffSent = false;
        ramping = false;
        underruns = 0;
        renderedNs = 0;
        collectNs = 0;
        collected = 0;
        foundLag = 0;
        foundCorrelation = 0;
        spliceDone = false;
        aEnded = false;
        if (rA == null) {
            rA = newDirectNative(8 * BLOCK);
            rOut = newDirectNative(8 * BLOCK);
            rAF = rA.asFloatBuffer();
            rOutF = rOut.asFloatBuffer();
        }
        // The FIFO holds the frames just before the takeover: they play first, and the renderer's
        // first fifoL outputs (its limiter delay line, still empty) are discarded.
        emit(fifo, 0, fifoCount, 1f, conv != null);
        fifoCount = 0;
        state = State.RENDER;
        if (MixControl.isDump() && outFormat != null) {
            renderDump.onConfigure(outFormat);
            renderDumping = true;
            renderDumpDraining = false;
        }
        final Map<String, Object> info = new HashMap<>();
        info.put("takeoverFrame", takeoverFrameForLog);
        info.put("mixFrames", mixFrames);
        info.put("sampleRate", outRate);
        raiseFor(a, MixEvent.STARTED, null, info);
    }

    private static ByteBuffer newDirectNative(int capacity) {
        return ByteBuffer.allocateDirect(capacity).order(ByteOrder.nativeOrder());
    }

    private int scaled(int framesAt48k) {
        return (int) Math.round(framesAt48k * (outRate / 48000.0));
    }

    // ---- RENDER ------------------------------------------------------------------------------------

    /** Feeds A frames to the renderer (as many as it still needs); the rest are dropped. */
    private void renderChunk(float[] x, int off, int n) {
        if (variableRate) {
            pushChunk(x, off, n);
            return;
        }
        final int feed = (int) Math.min(n, rOutLimit - rQ);
        int done = 0;
        while (done < feed) {
            final int k = Math.min(BLOCK, feed - done);
            final int result = renderBlock(x, off + done, k);
            if (result != RB_OK) {
                // The mix is over. A block the renderer failed on was not consumed, and what was not
                // fed yet never will be: both play as they are.
                final int from = result == RB_FAILED ? done : done + k;
                if (state == State.PASS && n - from > 0) passBlock(x, off + from, n - from);
                return;
            }
            done += k;
        }
        dropWhenDone();
    }

    private void dropWhenDone() {
        if (rQ >= rOutLimit && state == State.RENDER) {
            // The renderer has everything it needs; what is left of A is not played.
            state = State.DROP;
            renderedNs = System.nanoTime();
        }
    }

    /** {@link #renderChunk} for a variable rate: push what is still wanted, pull all that is ready. */
    private void pushChunk(float[] x, int off, int n) {
        int done = 0;
        while (done < n && state == State.RENDER && rQ < rOutLimit) {
            final long wanted = armed.renderer.neededInput(rOutLimit - rQ) - rPushed;
            final int k = (int) Math.min(Math.min(BLOCK, n - done), wanted);
            if (k <= 0 || !push(x, off + done, k)) {
                abortNow("error");
                break;
            }
            done += k;
            if (pullReady() != RB_OK) break;
        }
        // The mix failed or finished its abort ramp: what was not pushed plays as it is.
        if (state == State.PASS && n - done > 0) passBlock(x, off + done, n - done);
        dropWhenDone();
    }

    /** {@code x} null = silence. */
    private boolean push(@Nullable float[] x, int off, int n) {
        if (x != null) {
            rAF.clear();
            rAF.put(x, 2 * off, 2 * n);
        }
        rPushed += n;
        return armed.renderer.push(x != null ? rA : null, n);
    }

    /** Pulls everything a variable-rate renderer can make from what it has. */
    private int pullReady() {
        while (rQ < rOutLimit) {
            final MixArm arm = armed;
            if (arm == null) return RB_FAILED;
            // The first output also primes the stretcher, once, with the AudioTrack still full.
            final boolean priming = rQ == 0;
            final long t0 = clock.nanos();
            final int got = arm.renderer.pull(rOut, (int) Math.min(BLOCK, rOutLimit - rQ));
            final long elapsed = clock.nanos() - t0;
            if (got < 0) {
                abortNow("error");
                return RB_FAILED;
            }
            if (got == 0) break;
            rOutF.clear();
            rOutF.get(rBlock, 0, 2 * got);
            routeRendered(got);
            if (ramping && rampPos >= rampLen) {
                finishRamp();
                return RB_DONE;
            }
            if (!priming) watchUnderrun(elapsed, got);
        }
        return RB_OK;
    }

    /** A block of {@code frames} OUTPUT frames that took {@code elapsed} ns. */
    private void watchUnderrun(long elapsed, int frames) {
        if (elapsed > UNDERRUN_SHARE * frames * 1e9 / outRate) {
            underruns++;
            if (underruns >= UNDERRUN_LIMIT && !ramping) abortMix("underrun");
        }
    }

    private static final int RB_OK = 0;      // rendered; the mix goes on
    private static final int RB_DONE = 1;    // rendered, and the abort ramp ended with it
    private static final int RB_FAILED = 2;  // not rendered: the mix is over

    /**
     * Runs one block through the renderer ({@code a} null = silence) and routes its output.
     * Returns one of RB_OK, RB_DONE (the block was consumed and the mix ended) or RB_FAILED (it was not).
     */
    private int renderBlock(@Nullable float[] a, int off, int n) {
        final MixArm arm = armed;
        if (arm == null) return RB_FAILED;
        if (a != null) {
            rAF.clear();
            rAF.put(a, 2 * off, 2 * n);
        }
        final long t0 = clock.nanos();
        final boolean ok = arm.renderer.process(a != null ? rA : null, rOut, n);
        final long elapsed = clock.nanos() - t0;
        if (!ok) {
            abortNow("error");
            return RB_FAILED;
        }
        rOutF.clear();
        rOutF.get(rBlock, 0, 2 * n);
        routeRendered(n);
        if (ramping && rampPos >= rampLen) {
            finishRamp();
            return RB_DONE;
        }
        watchUnderrun(elapsed, n);
        return RB_OK;
    }

    /** Output frames rQ .. rQ+n of the renderer: skip the delay line, play the mix, keep the rest. */
    private void routeRendered(int n) {
        final long l = fifoL;
        final long mixEnd = l + mixFrames;
        for (int i = 0; i < n; i++) {
            final long q = rQ + i;
            if (q < l) continue;
            if (q < mixEnd) {
                emitMixFrame(i);
            } else if (2 * extCount < ext.length) {
                ext[2 * extCount] = rBlock[2 * i];
                ext[2 * extCount + 1] = rBlock[2 * i + 1];
                extCount++;
            }
        }
        rQ += n;
    }

    /** One frame of the mix into the output, through the abort ramp when there is one. */
    private void emitMixFrame(int i) {
        float g = 1f;
        if (ramping) {
            g = rampPos >= rampLen ? 0f : (float) (0.5 + 0.5 * Math.cos(Math.PI * rampPos / rampLen));
            rampPos++;
        }
        emit(rBlock, i, 1, g, false);
        mixEmitted++;
        if (!handoffSent && mixEmitted >= handoffFrames && armed != null) {
            handoffSent = true;
            raiseFor(armed, MixEvent.HANDOFF, null, null);
        }
    }

    /** A ended before the renderer was done: it runs on alone while the next song's buffer waits. */
    private boolean pumpTail() throws InitializationException, WriteException {
        while (state == State.TAIL && rQ < rOutLimit) {
            final int n = (int) Math.min(BLOCK, rOutLimit - rQ);
            if (variableRate) {
                // Silence for what the next block still lacks, then everything that is ready.
                final long wanted = armed.renderer.neededInput(n) - rPushed;
                final long before = rQ;
                if (wanted > 0 && !push(null, 0, (int) Math.min(BLOCK, wanted))) {
                    abortNow("error");
                    break;
                }
                if (pullReady() != RB_OK) break;
                if (wanted <= 0 && rQ == before) {
                    abortNow("error"); // it has all it asked for and renders nothing
                    break;
                }
            } else if (renderBlock(null, 0, n) != RB_OK) {
                break;
            }
            if (!tryWrite()) return false;
        }
        if (state == State.TAIL) {
            state = State.DROP;
            renderedNs = System.nanoTime();
        }
        return true;
    }

    // ---- the runway --------------------------------------------------------------------------------

    /**
     * After the mix, until the splice: plays the incoming song from the renderer for as long as the
     * delegate takes it, always keeping the splice's own frames in {@link #ext}. Called with every
     * buffer and every time the player asks for the position, for there are no buffers while it gets the
     * next song ready.
     */
    private void pumpRunway() throws InitializationException, WriteException {
        while (state == State.DROP || state == State.COLLECT) {
            if (!tryWrite()) return;
            if (state == State.COLLECT && canSplice()) {
                maybeSplice();
                return;
            }
            final int n = Math.min(BLOCK, runwayMax - runwayOut);
            if (n <= 0 || extCount < extFrames) return;
            if (!renderExt(n)) return;
            emit(ext, 0, n, 1f, false);
            extCount -= n;
            System.arraycopy(ext, 2 * n, ext, 0, 2 * extCount);
            runwayOut += n;
        }
    }

    /** {@code n} more frames of the incoming song alone, onto the end of {@link #ext}. */
    private boolean renderExt(int n) {
        rOutLimit += n;
        while (rQ < rOutLimit) {
            if (!variableRate) {
                if (renderBlock(null, 0, n) != RB_OK) return false;
                continue;
            }
            final long before = rQ;
            final long wanted = armed.renderer.neededInput(rOutLimit - rQ) - rPushed;
            if (wanted > 0 && !push(null, 0, (int) Math.min(BLOCK, wanted))) {
                abortNow("error");
                return false;
            }
            if (pullReady() != RB_OK) return false;
            if (wanted <= 0 && rQ == before) {
                abortNow("error");
                return false;
            }
        }
        return armed != null;
    }

    @Override
    public long getCurrentPositionUs(boolean sourceEnded) {
        if (pipe && (state == State.DROP || state == State.COLLECT)) {
            try {
                pumpRunway();
            } catch (InitializationException | WriteException e) {
                // The delegate reports it again with the next buffer, where the player handles it.
            }
        }
        return super.getCurrentPositionUs(sourceEnded);
    }

    // ---- RESUME ------------------------------------------------------------------------------------

    /** Whether enough of the player's copy is in to splice where the runway has got to. */
    private boolean canSplice() {
        return eCount >= runwayOut + spliceWindow + 2 * spliceLag;
    }

    private void enterCollect() {
        state = State.COLLECT;
        eCount = 0;
        eBaseSet = false;
        eBaseIdx = contentIdx;
        prerollFrames = 0;
        clipStartUs = armed != null && armed.resumeMs > 0 ? resumeUs(armed) : C.TIME_UNSET;
        final int needed = spliceWindow + 2 * spliceLag;
        if (eStore.length < 2 * (needed + BLOCK)) {
            eStore = new float[2 * (needed + BLOCK)];
        }
    }

    /**
     * Takes the frames before {@link #clipStartUs} off the front of a buffer: the player was asked for the
     * song from there, and what comes before it has been heard in the mix. Returns how many it took. The
     * first frame that stays ends it, so nothing later in the stream is ever touched.
     */
    private int skipToClipStart(ByteBuffer buffer, long ptsUs) {
        final int bytesPerFrame = floatPcm ? 8 : 4;
        final int frames = buffer.remaining() / bytesPerFrame;
        final long aheadUs = clipStartUs - (ptsUs - streamOffsetUs);
        final long wanted = aheadUs <= 0 ? 0 : (aheadUs * inputRate() + 500_000) / 1_000_000L;
        final int skip = (int) Math.min(frames, wanted);
        buffer.position(buffer.position() + skip * bytesPerFrame);
        prerollFrames += skip;
        if (skip < frames) clipStartUs = C.TIME_UNSET;
        return skip;
    }

    /** The incoming song's own frames, kept until there are enough to find the lag. */
    private void collect(ByteBuffer buffer, long ptsUs) {
        if (!eBaseSet) {
            eBaseSet = true;
            ePtsUs = ptsUs;
            collectNs = System.nanoTime();
        }
        collected++;
        final int bytesPerFrame = floatPcm ? 8 : 4;
        int frames = buffer.remaining() / bytesPerFrame;
        final ByteBuffer view = buffer.duplicate();
        int pos = buffer.position();
        while (frames > 0) {
            final int n = Math.min(frames, BLOCK);
            view.position(pos);
            if (conv == null) {
                PcmFrames.toFloat(view, floatPcm, blk, 0, n);
                appendE(blk, n);
            } else {
                final int out = convert(view, n);
                if (out < 0) {
                    abortNow("converter");
                    break;
                }
                int done = 0;
                while (done < out) {
                    final int k = Math.min(BLOCK, out - done);
                    convOutF.clear();
                    convOutF.position(2 * done);
                    convOutF.get(blk, 0, 2 * k);
                    appendE(blk, k);
                    done += k;
                }
            }
            pos += n * bytesPerFrame;
            frames -= n;
        }
        buffer.position(buffer.limit());
    }

    private void appendE(float[] x, int n) {
        if (state != State.COLLECT) {
            // The mix was abandoned while this buffer was being read: it is ordinary audio.
            if (needBase) setBase(ePtsUs);
            routeBlock(x, 0, n);
            return;
        }
        if (2 * (eCount + n) > eStore.length) {
            eStore = Arrays.copyOf(eStore, Math.max(2 * (eCount + n), eStore.length * 2));
        }
        System.arraycopy(x, 0, eStore, 2 * eCount, 2 * n);
        eCount += n;
        contentIdx += n;
    }

    /**
     * Once the incoming song's first frames are in and nothing of the mix is still waiting for the
     * delegate: find the lag, play the head of what the renderer made, crossfade onto the player's
     * copy, and hand the rest of it to PASS.
     */
    private void maybeSplice() throws InitializationException, WriteException {
        if (state != State.COLLECT) return;
        if (!canSplice()) return;
        if (!tryWrite() || staged.position() > 0) return; // the next call tries again

        final MixSplice.Lag lag = MixSplice.findLag(ext, spliceLag, eStore, runwayOut + spliceLag, spliceWindow, spliceLag);
        foundLag = lag.correlation >= MIN_CORRELATION ? lag.lag : 0;
        foundCorrelation = lag.correlation;
        final boolean coherent = lag.correlation >= COHERENT_CORRELATION;

        // From here on the frames carry the incoming song's own timeline.
        anchorEmitIdx = emitIdx;
        anchorPtsUs = ePtsUs + framesToUs(runwayOut + foundLag);

        emit(ext, 0, spliceLag, 1f, false);
        final float[] fade = new float[2 * spliceFade];
        MixSplice.crossfade(ext, spliceLag, eStore, runwayOut + spliceLag + foundLag, fade, 0, spliceFade, coherent);
        emit(fade, 0, spliceFade, 1f, false);
        final int next = runwayOut + spliceLag + spliceFade + foundLag;
        spliceDone = true;

        // The player's copy continues from here; the FIFO starts empty, as after a takeover.
        final float[] rest = eStore;
        final int restFrames = Math.max(0, eCount - next);
        final long afterE = contentIdx;
        finishMix("done");
        fifoCount = 0;
        eStore = new float[0];
        eCount = 0;
        needBase = false;
        baseIdx = eBaseIdx;
        baseMediaUs = ePtsUs - streamOffsetUs;
        contentIdx = afterE - restFrames; // routeBlock counts the rest again
        int done = 0;
        while (done < restFrames) {
            final int n = Math.min(BLOCK, restFrames - done);
            System.arraycopy(rest, 2 * (next + done), blk, 0, 2 * n);
            routeBlock(blk, 0, n);
            done += n;
        }
    }

    // ================================================================================================
    // Requests from other threads, aborts, events
    // ================================================================================================

    /** What a mix would run at on this sink. */
    static final class ArmInfo {
        final int sampleRate;
        final boolean pcm16;
        final int latencyFrames;

        ArmInfo(int sampleRate, boolean pcm16, int latencyFrames) {
            this.sampleRate = sampleRate;
            this.pcm16 = pcm16;
            this.latencyFrames = latencyFrames;
        }
    }

    /** The rate, output encoding and renderer latency a mix needs here, or null when it cannot take one now. */
    @Nullable
    ArmInfo armInfo() {
        if (!pipe || state != State.PASS || outRate <= 0) return null;
        return new ArmInfo(outRate, !floatPcm, fifoL);
    }

    /** Offers an armed mix (any thread). False when this sink cannot take it now. */
    boolean arm(MixArm a) {
        if (!pipe || state != State.PASS || a.sampleRate != outRate || a.renderer.latencyFrames() != fifoL) {
            return false;
        }
        return armRequest.compareAndSet(null, a);
    }

    /** Asks for the mix to be abandoned (any thread); applied at the next call from the player. */
    void requestAbort(String reason) {
        abortRequest = reason == null ? "abort" : reason;
    }

    private void applyRequests() {
        final MixArm a = armRequest.getAndSet(null);
        if (a != null) {
            if (state == State.PASS && pipe) {
                armed = a;
                nextOffsetUs = C.TIME_UNSET;
                takeoverIdx = Long.MIN_VALUE;
                state = State.ARMED;
                if (!needBase) resolveTakeover();
            } else {
                a.renderer.close();
                Log.i(TAG, "mix " + a.id + " type=" + a.type + " refused: sink is " + state + (pipe ? "" : ", no pipeline")
                        + " outcome=busy");
                raiseFor(a, MixEvent.ABORTED, "busy", null);
            }
        }
        final String why = abortRequest;
        if (why != null) {
            abortRequest = null;
            abortMix(why);
        }
    }

    /**
     * Abandons the mix, gently: while it is still audible (RENDER, TAIL) its output ramps out over
     * 120 ms and the dry stream fades in afterwards; before or after that it simply stops.
     */
    private void abortMix(String reason) {
        if (state == State.RENDER || state == State.TAIL) {
            if (!ramping) {
                ramping = true;
                rampLen = Math.max(1, (int) Math.round(ABORT_RAMP_MS * outRate / 1000.0));
                rampPos = 0;
                rampReason = reason;
            }
            return;
        }
        abortNow(reason);
    }

    /** The ramp-out is over: the renderer is released and the dry stream fades back in. */
    private void finishRamp() {
        final String reason = rampReason == null ? "abort" : rampReason;
        rampReason = null;
        finishMix(reason);
    }

    /** Stops the mix at once. */
    private void abortNow(String reason) {
        if (state != State.PASS) finishMix(reason);
    }

    /** Releases the renderer and goes back to PASS, raising done or aborted and logging the mix. */
    private void finishMix(String outcome) {
        final MixArm a = armed;
        final State was = state;
        state = State.PASS;
        armed = null;
        takeoverIdx = Long.MIN_VALUE;
        aEnded = false;
        ramping = false;
        if (renderDumping) {
            // A finished mix is dumped up to the splice: the file closes once that has been written.
            if ("done".equals(outcome)) {
                renderDumpDraining = true;
            } else {
                renderDump.close();
                renderDumping = false;
            }
        }
        if (a == null) return;
        final boolean done = "done".equals(outcome);
        if (!done && (was == State.RENDER || was == State.TAIL)) {
            // The dry stream picks up where the mix left off: from silence, so without a step.
            fadeInTotal = Math.max(1, (int) Math.round(ABORT_FADE_IN_MS * outRate / 1000.0));
            fadeInRemaining = fadeInTotal;
        }
        double limiterDb = 0;
        boolean exhausted = false;
        try {
            limiterDb = a.renderer.deepestGainDb();
            exhausted = a.renderer.regionExhausted();
        } catch (RuntimeException ignored) {
            // the log line is a luxury
        }
        a.renderer.close();
        final Map<String, Object> info = new HashMap<>();
        info.put("takeoverFrame", takeoverFrameForLog);
        info.put("lagFrames", foundLag);
        info.put("correlation", foundCorrelation);
        info.put("limiterDb", limiterDb);
        info.put("underruns", underruns);
        info.put("regionExhausted", exhausted);
        info.put("emittedFrames", mixEmitted);
        info.put("spliced", spliceDone);
        Log.i(TAG, "mix " + a.id + " type=" + a.type + " takeoverFrame=" + takeoverFrameForLog
                + " resumeLag=" + foundLag + " (corr " + String.format(Locale.US, "%.3f", foundCorrelation) + ")"
                + " limiterDb=" + String.format(Locale.US, "%.2f", limiterDb)
                + (renderedNs == 0 || collectNs == 0 ? "" : " tailMs=" + (collectNs - renderedNs) / 1_000_000L
                        + " collectMs=" + (System.nanoTime() - collectNs) / 1_000_000L + "/" + collected + " runwayMs=" + framesToUs(runwayOut) / 1000)
                + " prerollMs=" + prerollFrames * 1000L / inputRate()
                + " underruns=" + underruns + " region=" + (exhausted ? "exhausted" : "ok")
                + " from=" + was + " outcome=" + outcome);
        raiseFor(a, done ? MixEvent.DONE : MixEvent.ABORTED, done ? null : outcome, info);
    }

    private void raiseFor(MixArm a, String type, @Nullable String reason, @Nullable Map<String, Object> info) {
        MixControl.emit(new MixEvent(type, sessionId, a.id, reason, info));
    }

    // ================================================================================================
    // Output
    // ================================================================================================

    /** Appends {@code frames} frames of x (times gain) to the output in the stream's encoding. */
    private void emit(float[] x, int frame, int frames, float gain, boolean dith) {
        if (frames <= 0) return;
        final int bytes = frames * (floatPcm ? 8 : 4);
        if (staged.position() == 0) stagedPtsUs = ptsFor(emitIdx);
        if (staged.remaining() < bytes) {
            final ByteBuffer bigger = newBytes(Math.max(staged.capacity() * 2, staged.position() + bytes));
            staged.flip();
            bigger.put(staged);
            staged = bigger;
        }
        final PcmFrames.Dither d = dith && !floatPcm ? dither : null;
        if (gain != 1f) {
            for (int i = 0; i < frames; i++) {
                one[0] = x[2 * (frame + i)] * gain;
                one[1] = x[2 * (frame + i) + 1] * gain;
                PcmFrames.fromFloat(one, 0, 1, floatPcm, staged, d);
            }
        } else {
            PcmFrames.fromFloat(x, frame, frames, floatPcm, staged, d);
        }
        emitIdx += frames;
    }

    private long ptsFor(long idx) {
        return anchorPtsUs + (idx - anchorEmitIdx) * 1_000_000L / Math.max(1, outRate);
    }

    private boolean owed() {
        return pendingActive || staged.position() > 0;
    }

    /**
     * The delegate checks every buffer's timestamp against where the frames it was given so far end,
     * and a jump over 200 ms is an UnexpectedDiscontinuityException (non-fatal, but it is an error in
     * the log) unless it was told {@link AudioSink#handleDiscontinuity()} since the last buffer. ExoPlayer
     * says that when the next item starts, which is when its first buffer reaches this sink, but the
     * sink's output runs behind its input (the mix's tail, the incoming song's collected head), so the
     * jump reaches the delegate later and the notice has been spent on a buffer that was not the jump.
     * So the jump is announced here, right before the first buffer after it.
     */
    private void announceJump(int bytes) {
        if (writtenEndUs != C.TIME_UNSET && Math.abs(pendingPtsUs - writtenEndUs) > JUMP_US) {
            super.handleDiscontinuity();
        }
        writtenEndUs = pendingPtsUs + framesToUs(bytes / (floatPcm ? 8 : 4));
    }

    /** Offers staged output to the delegate. True when nothing is owed any more. */
    private boolean tryWrite() throws InitializationException, WriteException {
        for (;;) {
            if (!pendingActive) {
                if (staged.position() == 0) {
                    if (renderDumpDraining) {
                        renderDump.close();
                        renderDumping = false;
                        renderDumpDraining = false;
                    }
                    return true;
                }
                final ByteBuffer ready = staged;
                ready.flip();
                staged = spare;
                staged.clear();
                spare = null;
                pending = ready;
                pendingPtsUs = stagedPtsUs;
                pendingActive = true;
                announceJump(ready.remaining());
            }
            final int start = pending.position();
            super.handleBuffer(pending, pendingPtsUs, 1);
            if (renderDumping) {
                renderDump.record(pending, start, pending.position(), pendingPtsUs, !pending.hasRemaining());
            }
            if (pending.hasRemaining()) return false;
            pending.clear();
            spare = pending;
            pending = null;
            pendingActive = false;
        }
    }

    // ================================================================================================
    // AudioSink: the rest
    // ================================================================================================

    @Override
    public void playToEndOfStream() throws WriteException {
        if (!pipe) {
            super.playToEndOfStream();
            return;
        }
        try {
            applyRequests();
            if (state == State.RENDER) state = State.TAIL;
            if (state == State.TAIL && !pumpTail()) return;
            if (state == State.DROP || state == State.COLLECT) {
                // The stream ends before the incoming song arrives (a re-created decoder, the last
                // item): the mix is over at its own end, nothing is spliced.
                finishMix("done");
            }
            if (!endFlushed) {
                endFlushed = true;
                finishConverter();
                emit(fifo, 0, fifoCount, 1f, conv != null);
                fifoCount = 0;
            }
            if (!tryWrite()) return;
        } catch (InitializationException e) {
            throw new WriteException(-1, lastFormat, false);
        }
        super.playToEndOfStream();
    }

    /** Whether this sink does anything but pass audio through: a mix is armed, rendering or winding up. */
    boolean isMixActive() {
        return state != State.PASS || armRequest.get() != null;
    }

    @Override
    public boolean isEnded() {
        if (owed()) return false;
        return super.isEnded();
    }

    @Override
    public boolean hasPendingData() {
        if (owed()) return true;
        return super.hasPendingData();
    }

    @Override
    public void flush() {
        if (MixControl.isDump()) {
            dump.onEvent("flush");
        }
        resetStream("flush");
        super.flush();
    }

    @Override
    public void reset() {
        dump.close();
        resetStream("reset");
        pipe = false;
        super.reset();
    }

    @Override
    public void release() {
        MixControl.unregister(sessionId, this);
        dump.close();
        renderDump.close();
        resetStream("release");
        closeConverter();
        super.release();
    }

    /** Called by {@link MixControl#setDump} on every live sink. */
    void onDumpSwitched(boolean on) {
        dump.onSwitched(on);
        renderDump.onSwitched(on);
        Format format = lastFormat;
        if (on && format != null) {
            dump.onConfigure(format);
        }
    }

    /** A flush or a reset: whatever was in flight is gone. */
    private void resetStream(String reason) {
        abortNow(reason);
        final MixArm a = armRequest.getAndSet(null);
        if (a != null) {
            a.renderer.close();
            raiseFor(a, MixEvent.ABORTED, reason, null);
        }
        abortRequest = null;
        staged.clear();
        if (pending != null) {
            pending.clear();
            spare = pending;
            pending = null;
        }
        if (spare == null) spare = newBytes(1 << 16);
        pendingActive = false;
        fifoCount = 0;
        fadeInRemaining = 0;
        emitIdx = 0;
        anchorEmitIdx = 0;
        anchorPtsUs = 0;
        writtenEndUs = C.TIME_UNSET;
        clipStartUs = C.TIME_UNSET;
        nextOffsetUs = C.TIME_UNSET;
        needBase = true;
        endFlushed = false;
        aEnded = false;
        if (conv != null) conv.reset();
    }

    /** The pipeline is being left (AutoMix off, or a stream it cannot handle): nothing is lost. */
    private void leavePipe(String reason) {
        try {
            finishConverter();
            abortNow(reason);
            emit(fifo, 0, fifoCount, 1f, conv != null);
            fifoCount = 0;
            tryWrite();
        } catch (InitializationException | WriteException e) {
            staged.clear();
        }
        closeConverter();
        pipe = false;
    }

    private void allocConverterBuffers() {
        convIn = newDirectNative(8 * BLOCK);
        convInF = convIn.asFloatBuffer();
        final int cap = Math.max(conv.maxOutputFrames(BLOCK), conv.maxOutputFrames(conv.latencyInputFrames())) + 16;
        convOut = newDirectNative(8 * cap);
        convOutF = convOut.asFloatBuffer();
        convTmp = new float[2 * BLOCK];
    }

    /** The converter's tail (what it still holds back) belongs to the stream that is ending. */
    private void finishConverter() {
        if (conv == null) return;
        final int n = conv.flush(convOut, convOut.capacity() / 8);
        if (n > 0) routeConverted(n);
        conv.reset();
    }

    private void closeConverter() {
        if (conv != null) conv.close();
        conv = null;
    }

    // ---- test hooks --------------------------------------------------------------------------------

    State stateForTest() {
        return state;
    }

    int fifoFrames() {
        return fifoL;
    }

    void setClockForTest(NanoClock clock) {
        this.clock = clock;
    }
}
