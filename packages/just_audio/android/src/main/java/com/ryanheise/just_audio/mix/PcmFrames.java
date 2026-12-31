package com.ryanheise.just_audio.mix;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * Conversions between the PCM the sink is handed (16-bit or float32, little endian) and the
 * interleaved stereo floats the mix pipeline works in. Round trips of 16-bit audio are exact: a
 * 16-bit value is a float with 24 bits to spare.
 */
final class PcmFrames {
    private PcmFrames() {}

    static final float SCALE = 32768f;

    /**
     * Reads {@code frames} stereo frames starting at the buffer's position (the position is not
     * moved). {@code src} must hold at least {@code frames * bytesPerFrame} bytes there.
     */
    static void toFloat(ByteBuffer src, boolean isFloat, float[] dst, int dstFrame, int frames) {
        final ByteBuffer b = src.duplicate().order(ByteOrder.LITTLE_ENDIAN);
        int p = src.position();
        int o = 2 * dstFrame;
        if (isFloat) {
            for (int i = 0; i < 2 * frames; i++) {
                dst[o++] = b.getFloat(p);
                p += 4;
            }
        } else {
            for (int i = 0; i < 2 * frames; i++) {
                dst[o++] = b.getShort(p) / SCALE;
                p += 2;
            }
        }
    }

    /**
     * Appends {@code frames} stereo frames to {@code dst} (little endian, at its position, which
     * moves). 16-bit output rounds to nearest, with TPDF dither of +-1 LSB when {@code dither}
     * is not null (its state advances).
     */
    static void fromFloat(float[] src, int srcFrame, int frames, boolean toFloat, ByteBuffer dst, Dither dither) {
        final ByteBuffer b = dst.order(ByteOrder.LITTLE_ENDIAN);
        int i = 2 * srcFrame;
        if (toFloat) {
            for (int k = 0; k < 2 * frames; k++) b.putFloat(src[i++]);
            return;
        }
        for (int k = 0; k < 2 * frames; k++) {
            double v = src[i++] * (double) SCALE;
            if (dither != null) v += dither.next();
            long q = Math.round(v);
            if (q > 32767) q = 32767;
            if (q < -32768) q = -32768;
            b.putShort((short) q);
        }
    }

    /** TPDF dither in 16-bit LSBs, a fixed-seed xorshift (the same bits every run). */
    static final class Dither {
        private int s = 0x9E3779B9;

        private double u() {
            s ^= s << 13;
            s ^= s >>> 17;
            s ^= s << 5;
            return (s & 0xFFFFFFFFL) * (1.0 / 4294967296.0);
        }

        double next() {
            return u() + u() - 1.0;
        }
    }
}
