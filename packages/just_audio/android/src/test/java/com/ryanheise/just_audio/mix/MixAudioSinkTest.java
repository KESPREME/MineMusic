package com.ryanheise.just_audio.mix;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MimeTypes;
import androidx.media3.exoplayer.audio.AudioOffloadSupport;
import androidx.media3.exoplayer.audio.AudioSink;
import java.io.File;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.lang.reflect.Proxy;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;

/**
 * MixAudioSink is a pure forwarder until AutoMix or the dump is switched on
 * (docs/PLAN-automix-v2.md S1: playback with the hook in place must be
 * unchanged). Run with: cd android && gradlew :just_audio:testDebugUnitTest
 */
public class MixAudioSinkTest {

    /** One recorded delegate call. */
    private static final class Call {
        final String name;
        final Object[] args;

        Call(String name, Object[] args) {
            this.name = name;
            this.args = args;
        }
    }

    private final List<Call> calls = new ArrayList<>();
    private AudioOffloadSupport delegateOffload;
    private boolean delegateConsumesBuffers;
    private File dir;

    private final InvocationHandler recorder = (proxy, method, args) -> {
        calls.add(new Call(method.getName(), args == null ? new Object[0] : args));
        if (method.getName().equals("getFormatOffloadSupport")) return delegateOffload;
        if (method.getName().equals("handleBuffer") && delegateConsumesBuffers) {
            ByteBuffer buffer = (ByteBuffer) args[0];
            buffer.position(buffer.limit());
            return true;
        }
        Class<?> r = method.getReturnType();
        if (r == boolean.class) return false;
        if (r == int.class) return 0;
        if (r == long.class) return 0L;
        return null;
    };

    private AudioSink delegate() {
        return (AudioSink) Proxy.newProxyInstance(
                AudioSink.class.getClassLoader(), new Class<?>[] {AudioSink.class}, recorder);
    }

    @Before
    public void setUp() throws Exception {
        MixControl.setAutoMixMode(false);
        MixControl.setDump(false);
        delegateOffload = new AudioOffloadSupport.Builder().setIsFormatSupported(true).setIsGaplessSupported(true).build();
        dir = Files.createTempDirectory("mixdump-test").toFile();
    }

    @After
    public void tearDown() {
        MixControl.setAutoMixMode(false);
        MixControl.setDump(false);
        File[] files = dir.listFiles();
        if (files != null) for (File f : files) f.delete();
        dir.delete();
    }

    private static Object defaultFor(Class<?> type) {
        if (type == boolean.class) return false;
        if (type == int.class) return 0;
        if (type == long.class) return 0L;
        if (type == float.class) return 0f;
        if (type == double.class) return 0d;
        return null;
    }

    @Test
    public void passMode_forwardsEveryAudioSinkCallOnce() throws Exception {
        MixAudioSink sink = new MixAudioSink(delegate(), dir);
        int checked = 0;
        for (Method m : AudioSink.class.getMethods()) {
            if (Modifier.isStatic(m.getModifiers())) continue;
            Object[] args = new Object[m.getParameterTypes().length];
            for (int i = 0; i < args.length; i++) args[i] = defaultFor(m.getParameterTypes()[i]);
            calls.clear();
            m.invoke(sink, args);
            assertEquals(m.getName() + " must reach the delegate exactly once", 1, calls.size());
            assertEquals(m.getName(), calls.get(0).name);
            assertArrayEquals(m.getName() + " arguments must be untouched", args, calls.get(0).args);
            checked++;
        }
        // AudioSink has about 30 methods; a handful would mean the loop lost them.
        assertTrue("checked " + checked, checked >= 25);
    }

    @Test
    public void passMode_returnsTheDelegatesAnswers() throws Exception {
        MixAudioSink sink = new MixAudioSink(delegate(), dir);
        assertFalse(sink.isEnded());
        assertSame(delegateOffload, sink.getFormatOffloadSupport(null));
    }

    @Test
    public void passMode_handleBufferPassesTheSameBufferThrough() throws Exception {
        MixAudioSink sink = new MixAudioSink(delegate(), dir);
        ByteBuffer buffer = ByteBuffer.allocate(64).order(ByteOrder.LITTLE_ENDIAN);
        sink.handleBuffer(buffer, 1234L, 3);
        assertEquals(1, calls.size());
        assertSame(buffer, calls.get(0).args[0]);
        assertEquals(1234L, calls.get(0).args[1]);
        assertEquals(3, calls.get(0).args[2]);
        assertEquals("pass mode must not move the buffer", 0, buffer.position());
        assertEquals(0, dir.list().length);
    }

    @Test
    public void autoMixMode_reportsOffloadUnsupported_andForcesOffloadOff() throws Exception {
        MixAudioSink sink = new MixAudioSink(delegate(), dir);

        MixControl.setAutoMixMode(true);
        AudioOffloadSupport support = sink.getFormatOffloadSupport(null);
        assertFalse(support.isFormatSupported);
        assertEquals("the delegate is not even asked", 0, calls.size());

        sink.setOffloadMode(AudioSink.OFFLOAD_MODE_ENABLED_GAPLESS_REQUIRED);
        assertEquals(1, calls.size());
        assertEquals("setOffloadMode", calls.get(0).name);
        assertEquals(AudioSink.OFFLOAD_MODE_DISABLED, calls.get(0).args[0]);
    }

    @Test
    public void autoMixOff_offloadRequestsGoThroughUnchanged() throws Exception {
        MixAudioSink sink = new MixAudioSink(delegate(), dir);

        sink.setOffloadMode(AudioSink.OFFLOAD_MODE_ENABLED_GAPLESS_REQUIRED);
        assertEquals(AudioSink.OFFLOAD_MODE_ENABLED_GAPLESS_REQUIRED, calls.get(0).args[0]);

        MixControl.setAutoMixMode(true);
        MixControl.setAutoMixMode(false);
        calls.clear();
        assertTrue(sink.getFormatOffloadSupport(null).isFormatSupported);
        assertEquals(1, calls.size());
    }

    @Test
    public void registersBySessionId_andLeavesOnRelease() {
        MixAudioSink sink = new MixAudioSink(delegate(), dir);
        assertNull(MixControl.sinkFor(41));

        sink.setAudioSessionId(41);
        assertSame(sink, MixControl.sinkFor(41));
        assertEquals("the id still reaches the delegate (effects bind to it)", 41, calls.get(0).args[0]);

        sink.setAudioSessionId(42);
        assertNull(MixControl.sinkFor(41));
        assertSame(sink, MixControl.sinkFor(42));

        sink.release();
        assertNull(MixControl.sinkFor(42));
        assertEquals("release still reaches the delegate", "release", calls.get(calls.size() - 1).name);
    }

    @Test
    public void aLaterSinkOnTheSameSession_isNotUnregisteredByTheEarlierOne() {
        MixAudioSink first = new MixAudioSink(delegate(), dir);
        MixAudioSink second = new MixAudioSink(delegate(), dir);
        first.setAudioSessionId(50);
        second.setAudioSessionId(50);
        first.release();
        assertSame(second, MixControl.sinkFor(50));
        second.release();
    }

    private static Format pcm16(int sampleRate, int channels) {
        return new Format.Builder()
                .setSampleMimeType(MimeTypes.AUDIO_RAW)
                .setSampleRate(sampleRate)
                .setChannelCount(channels)
                .setPcmEncoding(C.ENCODING_PCM_16BIT)
                .build();
    }

    @Test
    public void dump_writesWhatTheSinkAccepted_withFormatAndPts() throws Exception {
        delegateConsumesBuffers = true;
        MixAudioSink sink = new MixAudioSink(delegate(), dir);
        sink.setAudioSessionId(7);

        MixControl.setDump(true);
        sink.configure(pcm16(48000, 2), 0, null);
        byte[] pcm = new byte[4096];
        for (int i = 0; i < pcm.length; i++) pcm[i] = (byte) i;
        assertTrue(sink.handleBuffer(ByteBuffer.wrap(pcm), 1000L, 1));
        assertTrue(sink.handleBuffer(ByteBuffer.wrap(pcm, 0, 1024), 22333L, 1));
        MixControl.setDump(false); // closes the file and writes the sidecar

        File pcmFile = new File(dir, "7-0.pcm");
        File json = new File(dir, "7-0.json");
        assertTrue(pcmFile.exists());
        assertEquals(4096 + 1024, pcmFile.length());
        byte[] written = Files.readAllBytes(pcmFile.toPath());
        assertEquals((byte) 5, written[5]);
        assertEquals("second buffer starts after the first", pcm[0], written[4096]);

        String text = new String(Files.readAllBytes(json.toPath()), StandardCharsets.UTF_8);
        assertTrue(text, text.contains("\"sampleRate\":48000"));
        assertTrue(text, text.contains("\"channelCount\":2"));
        assertTrue(text, text.contains("\"encoding\":\"pcm16\""));
        assertTrue(text, text.contains("\"totalBytes\":5120"));
        assertTrue(text, text.contains("\"capped\":false"));
        assertTrue(text, text.contains("[1000,0,4096,0]"));
        assertTrue(text, text.contains("[22333,4096,1024,0]"));
    }

    @Test
    public void dump_isOffByDefault_andNeverCreatesFiles() throws Exception {
        delegateConsumesBuffers = true;
        MixAudioSink sink = new MixAudioSink(delegate(), dir);
        sink.configure(pcm16(48000, 2), 0, null);
        sink.handleBuffer(ByteBuffer.allocate(4096), 0L, 1);
        assertEquals(0, dir.list().length);
    }

    @Test
    public void dump_stopsAtItsCap() throws Exception {
        delegateConsumesBuffers = true;
        MixAudioSink sink = new MixAudioSink(delegate(), dir);
        sink.setAudioSessionId(8);
        MixControl.setDump(true);
        // 100 Hz mono 16-bit: the 60 s cap is 12 000 bytes.
        sink.configure(pcm16(100, 1), 0, null);
        for (int i = 0; i < 10; i++) {
            sink.handleBuffer(ByteBuffer.allocate(2000), i * 1000L, 1);
        }
        MixControl.setDump(false);

        assertEquals(12000, new File(dir, "8-0.pcm").length());
        String text = new String(Files.readAllBytes(new File(dir, "8-0.json").toPath()), StandardCharsets.UTF_8);
        assertTrue(text, text.contains("\"capped\":true"));
        assertEquals("nothing more is opened after the cap", 2, dir.list().length);
    }

    @Test
    public void dump_ignoresEncodedInput() throws Exception {
        delegateConsumesBuffers = true;
        MixAudioSink sink = new MixAudioSink(delegate(), dir);
        MixControl.setDump(true);
        sink.configure(new Format.Builder().setSampleMimeType(MimeTypes.AUDIO_AC3).setSampleRate(48000).setChannelCount(2).build(), 0, null);
        sink.handleBuffer(ByteBuffer.allocate(2048), 0L, 1);
        MixControl.setDump(false);
        assertEquals("passthrough data is not PCM", 0, dir.list().length);
    }

    @Test
    public void dump_failuresNeverReachPlayback() throws Exception {
        delegateConsumesBuffers = true;
        File notADirectory = new File(dir, "file");
        assertTrue(notADirectory.createNewFile());
        MixAudioSink sink = new MixAudioSink(delegate(), new File(notADirectory, "sub"));
        MixControl.setDump(true);
        sink.configure(pcm16(48000, 2), 0, null);
        assertTrue(sink.handleBuffer(ByteBuffer.allocate(512), 0L, 1));
        MixControl.setDump(false);
        assertNotNull(sink);
    }
}
