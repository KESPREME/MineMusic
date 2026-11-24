package com.example.music_streaming_app;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertTrue;
import static org.junit.Assert.fail;
import static org.junit.Assume.assumeTrue;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.Locale;

import org.junit.Before;
import org.junit.Test;

/**
 * The network itself, on the PC, with the desktop build of ONNX Runtime. It runs ONLY when the model
 * files are there:
 *
 * <pre>
 *   BEAT_THIS_MODELS  a folder with logmel.onnx and beat_this_small0.onnx  (D:\Projects\am_ref\models)
 *   BEAT_THIS_AUDIO   a WAV (PCM16) of a 128 BPM 4-on-the-floor mix        (D:\Projects\am_ref\audio.wav)
 *   BEAT_THIS_OUT     where to write the logits for the Dart host test     (D:\Projects\am_ref\out)
 * </pre>
 *
 * With the variables unset the tests are skipped (CI has no models). What the logits MEAN (beats, a
 * tempo, a confidence, a match against the kicks) is Dart's to check, in
 * test/beat_this_host_test.dart, which reads what this writes. What is checked here is that the
 * pipeline of this app (resample, log-mel, chunked network) produces a logit track of the right
 * shape that has a positive peak at nearly every beat of a signal whose beats are known.
 */
public class BeatThisIntegrationTest {
    private File models;
    private File audioWav;
    private File out;

    @Before
    public void setUp() {
        final String m = System.getenv("BEAT_THIS_MODELS");
        assumeTrue("BEAT_THIS_MODELS not set", m != null && !m.isEmpty());
        models = new File(m);
        assumeTrue(new File(models, "logmel.onnx").isFile());
        assumeTrue(new File(models, "beat_this_small0.onnx").isFile());
        final String a = System.getenv("BEAT_THIS_AUDIO");
        audioWav = a == null || a.isEmpty() ? null : new File(a);
        final String o = System.getenv("BEAT_THIS_OUT");
        out = o == null || o.isEmpty() ? null : new File(o);
        if (out != null) out.mkdirs();
    }

    private BeatThisAnalyzer analyzer() {
        return new BeatThisAnalyzer(new File(models, "logmel.onnx"), new File(models, "beat_this_small0.onnx"));
    }

    // ---- the DJ mix --------------------------------------------------------------------------------

    @Test
    public void djMix_hasALogitPeakAtEveryBeat() throws Exception {
        assumeTrue("BEAT_THIS_AUDIO not set", audioWav != null && audioWav.isFile());
        final Wav wav = Wav.read(audioWav);
        final float[] mono = toMono22k(wav);
        final double seconds = mono.length / 22050.0;

        final BeatThisAnalyzer a = analyzer();
        try {
            // The first run opens the sessions; the second is what an analysis costs.
            a.analyze(mono, mono.length, null);
            final long t0 = System.nanoTime();
            final BeatThisAnalyzer.Result r = a.analyze(mono, mono.length, null);
            final long ms = (System.nanoTime() - t0) / 1_000_000;
            note("audio.wav " + String.format(Locale.ROOT, "%.1f", seconds) + " s, " + mono.length
                    + " samples; analyze " + ms + " ms (logmel " + r.logmelMs + " ms, network " + r.modelMs
                    + " ms, " + r.chunks + " chunks), host PC, 2 intra-op threads. Device time: not measured.");

            // 50 frames per second, give or take a frame of padding.
            assertEquals(seconds * 50, r.beat.length, 3);
            assertEquals(r.beat.length, r.downbeat.length);
            // 128 BPM over 42.7 s is 91 beats; the network finds the pulse over most of it (the
            // reference numpy run finds 84 beats and 21 bars).
            final int peaks = pooledPeaks(r.beat);
            assertTrue("beat peaks " + peaks, peaks >= 70 && peaks <= 100);
            final int bars = pooledPeaks(r.downbeat);
            assertTrue("downbeat peaks " + bars, bars >= 15 && bars <= 28);
            dump("audio", r);
        } finally {
            a.close();
        }
    }

    // ---- click tracks -------------------------------------------------------------------------------

    @Test
    public void clickTrack128_atThreeOffsets() throws Exception {
        final BeatThisAnalyzer a = analyzer();
        try {
            for (double offset : new double[] {0.30, 0.55, 0.83}) {
                final double beatSec = 60.0 / 128;
                final float[] x = clickTrack(22050, 30, 128, offset);
                final BeatThisAnalyzer.Result r = a.analyze(x, x.length, null);
                final int ms = (int) Math.round(offset * 1000);
                final int expected = (int) Math.floor((30 - offset) / beatSec);
                final int peaks = pooledPeaks(r.beat);
                assertTrue("offset " + ms + ": " + peaks + " beat peaks for " + expected + " clicks",
                        peaks >= expected * 0.8 && peaks <= expected * 1.2);
                dump("click_" + ms, r);
                writeTruth("click_" + ms, offset, beatSec, 30);
            }
        } finally {
            a.close();
        }
    }

    @Test
    public void barTrack128_atThreeOffsets() throws Exception {
        final BeatThisAnalyzer a = analyzer();
        try {
            for (double offset : new double[] {0.30, 0.55, 0.83}) {
                final double beatSec = 60.0 / 128;
                final float[] x = barTrack(22050, 30, 128, offset);
                final BeatThisAnalyzer.Result r = a.analyze(x, x.length, null);
                final int ms = (int) Math.round(offset * 1000);
                final int expected = (int) Math.floor((30 - offset) / beatSec);
                final int peaks = pooledPeaks(r.beat);
                assertTrue("offset " + ms + ": " + peaks + " beat peaks for " + expected + " beats",
                        peaks >= expected * 0.8 && peaks <= expected * 1.2);
                dump("bars_" + ms, r);
                writeTruth("bars_" + ms, offset, beatSec, 30);
            }
        } finally {
            a.close();
        }
    }

    // ---- behaviour ---------------------------------------------------------------------------------------

    @Test
    public void stopCheckEndsARunBetweenSteps() throws Exception {
        final float[] x = clickTrack(22050, 90, 120, 0.2);
        final BeatThisAnalyzer a = analyzer();
        try {
            final int[] asked = {0};
            try {
                a.analyze(x, x.length, () -> ++asked[0] >= 3 ? "busy" : null);
                fail("should have stopped");
            } catch (BeatThisAnalyzer.StoppedException e) {
                assertEquals("busy", e.reason);
            }
            assertEquals(3, asked[0]);
            // And the analyzer is fine afterwards.
            assertNotNull(a.analyze(x, x.length, null));
        } finally {
            a.close();
        }
    }

    @Test
    public void sessionsOpenLazilyAndCloseOnRequest() throws Exception {
        final BeatThisAnalyzer a = analyzer();
        assertFalse(a.isOpen());
        final float[] x = clickTrack(22050, 10, 120, 0.2);
        a.analyze(x, x.length, null);
        assertTrue(a.isOpen());
        a.close();
        assertFalse(a.isOpen());
        a.analyze(x, x.length, null);
        assertTrue("it opens again when it is needed", a.isOpen());
        a.close();
    }

    @Test(expected = BeatThisAnalyzer.LoadException.class)
    public void aFileThatIsNotAModelIsALoadError() throws Exception {
        final File junk = File.createTempFile("junk", ".onnx");
        junk.deleteOnExit();
        Files.write(junk.toPath(), "this is not an onnx model".getBytes(StandardCharsets.UTF_8));
        final BeatThisAnalyzer a = new BeatThisAnalyzer(junk, junk);
        try {
            a.analyze(new float[22050 * 3], 22050 * 3, null);
        } finally {
            a.close();
        }
    }

    // ---- helpers -----------------------------------------------------------------------------------------

    /** Local maxima above zero within +-3 frames: what the reference postprocessing starts from. */
    private static int pooledPeaks(float[] l) {
        int n = 0;
        for (int i = 0; i < l.length; i++) {
            if (!(l[i] > 0)) continue;
            boolean max = true;
            for (int k = Math.max(0, i - 3); k <= Math.min(l.length - 1, i + 3) && max; k++) {
                if (l[k] > l[i]) max = false;
            }
            // Plateaus count once.
            if (max && !(i > 0 && l[i - 1] == l[i])) n++;
        }
        return n;
    }

    /** A kick (60 Hz, 80 ms decay) and a click on every beat; every 4th is louder and has a chord. */
    static float[] clickTrack(int rate, double seconds, double bpm, double offsetSec) {
        final float[] x = new float[(int) (rate * seconds)];
        final double beat = 60.0 / bpm;
        int k = 0;
        for (double t = offsetSec; t < seconds - 0.2; t += beat, k++) {
            final int at = (int) Math.round(t * rate);
            final boolean accent = k % 4 == 0;
            final double gain = accent ? 0.9 : 0.5;
            for (int j = 0; j < rate / 5 && at + j < x.length; j++) {
                final double tt = (double) j / rate;
                double v = gain * Math.sin(2 * Math.PI * 60 * tt) * Math.exp(-tt / 0.08);
                if (j < rate / 1000) v += gain * 0.6 * (j % 2 == 0 ? 1 : -1);
                if (accent) {
                    v += 0.25 * Math.exp(-tt / 0.12)
                            * (Math.sin(2 * Math.PI * 220 * tt) + Math.sin(2 * Math.PI * 277.2 * tt)
                            + Math.sin(2 * Math.PI * 329.6 * tt));
                }
                x[at + j] += (float) v;
            }
        }
        return x;
    }

    /**
     * A bar-structured pattern: kick on 1 and 3, a noise snare on 2 and 4, a hat between the beats,
     * and on every bar line a chord (a different one each bar, four in turn) over its bass root.
     * What a bare accented click lacks, and what tells a downbeat from a beat.
     */
    static float[] barTrack(int rate, double seconds, double bpm, double offsetSec) {
        final double[][] chords = {
            {220, 261.6, 329.6}, {174.6, 220, 261.6}, {261.6, 329.6, 392}, {196, 246.9, 293.7}};
        final float[] x = new float[(int) (rate * seconds)];
        final java.util.Random rng = new java.util.Random(5);
        final double beat = 60.0 / bpm;
        final int n = (int) Math.round(beat * rate);
        int k = 0;
        for (double t = offsetSec; t < seconds - 0.3; t += beat, k++) {
            final int at = (int) Math.round(t * rate);
            final int bi = k % 4;
            final double[] chord = chords[(k / 4) % 4];
            for (int j = 0; j < n && at + j < x.length; j++) {
                final double tt = (double) j / rate;
                double v = 0;
                if (bi == 0 || bi == 2) v += 0.8 * Math.sin(2 * Math.PI * 60 * tt) * Math.exp(-tt / 0.08);
                else v += 0.5 * (rng.nextGaussian()) * Math.exp(-tt / 0.05);
                if (j < 200) v += 0.1 * rng.nextGaussian();
                if (j >= n / 2 && j < n / 2 + 300) v += 0.12 * rng.nextGaussian() * Math.exp(-(j - n / 2) / 60.0);
                if (bi == 0) {
                    for (double f : chord) v += 0.18 * Math.sin(2 * Math.PI * f * tt) * Math.exp(-tt / 0.6);
                    v += 0.5 * Math.sin(2 * Math.PI * chord[0] / 4 * tt) * Math.exp(-tt / 0.3);
                }
                x[at + j] += (float) v;
            }
        }
        return x;
    }

    private void writeTruth(String name, double offset, double beatSec, double seconds) throws IOException {
        if (out == null) return;
        final StringBuilder beats = new StringBuilder();
        final StringBuilder downs = new StringBuilder();
        int k = 0;
        for (double t = offset; t < seconds - 0.2; t += beatSec, k++) {
            if (beats.length() > 0) beats.append(',');
            beats.append(Math.round(t * 1000));
            if (k % 4 == 0) {
                if (downs.length() > 0) downs.append(',');
                downs.append(Math.round(t * 1000));
            }
        }
        Files.write(new File(out, name + ".truth").toPath(),
                (beats + "\n" + downs + "\n").getBytes(StandardCharsets.UTF_8));
    }

    /** name.logits: int32 n, n float32 beat, n float32 downbeat, little endian. */
    private void dump(String name, BeatThisAnalyzer.Result r) throws IOException {
        if (out == null) return;
        final ByteBuffer b = ByteBuffer.allocate(4 + 8 * r.beat.length).order(ByteOrder.LITTLE_ENDIAN);
        b.putInt(r.beat.length);
        for (float v : r.beat) b.putFloat(v);
        for (float v : r.downbeat) b.putFloat(v);
        try (FileOutputStream f = new FileOutputStream(new File(out, name + ".logits"))) {
            f.write(b.array());
        }
    }

    private void note(String line) throws IOException {
        System.out.println("BEAT_THIS: " + line);
        if (out == null) return;
        Files.write(new File(out, "timing.txt").toPath(), (line + "\n").getBytes(StandardCharsets.UTF_8));
    }

    private static float[] toMono22k(Wav wav) {
        final float[] mono = new float[wav.frames];
        for (int i = 0; i < wav.frames; i++) {
            float s = 0;
            for (int c = 0; c < wav.channels; c++) s += wav.samples[i * wav.channels + c];
            mono[i] = s / wav.channels;
        }
        final StreamResampler r = new StreamResampler(wav.rate, BeatThisAnalyzer.SAMPLE_RATE);
        final float[][] acc = {new float[(int) (mono.length * 22050L / wav.rate) + 100]};
        final int[] len = {0};
        final StreamResampler.Sink sink = (s, n) -> {
            System.arraycopy(s, 0, acc[0], len[0], n);
            len[0] += n;
        };
        for (int i = 0; i < mono.length; i += 8192) {
            r.push(Arrays.copyOfRange(mono, i, Math.min(mono.length, i + 8192)), Math.min(8192, mono.length - i), sink);
        }
        r.finish(sink);
        return Arrays.copyOf(acc[0], len[0]);
    }

    /** A minimal PCM16 WAV reader. */
    static final class Wav {
        int rate;
        int channels;
        int frames;
        float[] samples;

        static Wav read(File f) throws IOException {
            try (RandomAccessFile raf = new RandomAccessFile(f, "r")) {
                final byte[] all = new byte[(int) raf.length()];
                raf.readFully(all);
                final ByteBuffer b = ByteBuffer.wrap(all).order(ByteOrder.LITTLE_ENDIAN);
                if (b.getInt(0) != 0x46464952 || b.getInt(8) != 0x45564157) throw new IOException("not a WAV");
                final Wav w = new Wav();
                int pos = 12;
                int bits = 16;
                while (pos + 8 <= all.length) {
                    final int id = b.getInt(pos);
                    final int size = b.getInt(pos + 4);
                    if (id == 0x20746d66) { // "fmt "
                        w.channels = b.getShort(pos + 10);
                        w.rate = b.getInt(pos + 12);
                        bits = b.getShort(pos + 22);
                    } else if (id == 0x61746164) { // "data"
                        if (bits != 16) throw new IOException("only PCM16");
                        final int n = Math.min(size, all.length - pos - 8) / 2;
                        w.frames = n / w.channels;
                        w.samples = new float[w.frames * w.channels];
                        for (int i = 0; i < w.samples.length; i++) {
                            w.samples[i] = b.getShort(pos + 8 + 2 * i) / 32768f;
                        }
                        return w;
                    }
                    pos += 8 + size + (size & 1);
                }
                throw new IOException("no data chunk");
            }
        }
    }
}
