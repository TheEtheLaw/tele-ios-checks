package com.ethan.link;

import java.io.Closeable;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.ByteBuffer;
import java.security.GeneralSecurityException;
import java.util.Arrays;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * (4.72) A phone's screen on its way to the TV (Tele's "Show my screen"), and what the TV says back, on a line of its own. The phone asks for it
 * with a signed request (/screen), which gives the port and both sides a number for this once; the line's keys come of the pair's own key and
 * those two. Every part is encrypted and can't be changed or sent twice (AES-GCM, counted): a phone's screen shows all that's on it.
 *
 * <p>A part: its length (4 bytes), then, encrypted, what it is (1 byte), its moment on the phone's clock (8 bytes, microseconds) and what's in
 * it. The iPhone's Swift writes the same. Plain Java.
 */
public final class ScreenWire {
    public static final int VERSION = 1;
    /** The phone's parts: what a decoder starts from (codec 1, width 2, height 2, Annex B); a picture (1: whole in itself, Annex B); the sound's kind
     *  (kind 1, rate 4, samples a packet 2); a packet of it; its own screen off (1), the one app it shows left for another (2; 4.81), or
     *  back (0); it's over; still here (said when a second went by with nothing else: a screen that doesn't move sends nothing). */
    public static final int START = 1, PICTURE = 2, SOUND = 3, PACKET = 4, RESTS = 5, BYE = 6, HERE = 7;
    /** The TV's: a whole picture, please (its decoder starts anew); closed on the TV; it's on the TV's screen now; send at most this many bits a second. */
    public static final int WHOLE = 1, CLOSED = 2, SEEN = 3, SLOWER = 4;
    public static final int H264 = 1, HEVC = 2;
    /** No part is bigger. */
    public static final int MOST = 8 << 20;

    private ScreenWire() { }

    /** One way's key: {@code phone}: the phone's parts. */
    public static byte[] key(byte[] pair, String phoneNonce, String tvNonce, boolean phone) {
        byte[] k = PhoneWire.hmac(pair, PhoneWire.utf8("tele screen " + VERSION + "|" + phoneNonce + "|" + tvNonce));
        return phone ? Arrays.copyOf(k, 16) : Arrays.copyOfRange(k, 16, 32);
    }

    /** Writes parts. One thread at a time. */
    public static final class Out implements Closeable {
        private final OutputStream to;
        private final SecretKeySpec key;
        private final Cipher gcm;
        private long count;
        private byte[] buf = new byte[64 << 10];

        public Out(OutputStream to, byte[] key) throws IOException {
            this.to = to;
            this.key = new SecretKeySpec(key, "AES");
            gcm = gcm();
        }

        public synchronized void part(int type, long atUs, byte[] head, byte[] b, int off, int n) throws IOException {
            int h = head == null ? 0 : head.length, all = 9 + h + n;
            if (all > MOST) throw new IOException("too much for one part");
            byte[] plain = new byte[9 + h];
            ByteBuffer.wrap(plain).put((byte) type).putLong(atUs);
            if (h > 0) System.arraycopy(head, 0, plain, 9, h);
            if (buf.length < 4 + all + 16) buf = new byte[4 + all + 16 + (all >> 1)];
            ByteBuffer.wrap(buf).putInt(all);
            try {
                gcm.init(Cipher.ENCRYPT_MODE, key, new GCMParameterSpec(128, nonce(count++)));
                gcm.updateAAD(buf, 0, 4);
                int at = 4;
                at += gcm.update(plain, 0, plain.length, buf, at);
                at += n > 0 ? gcm.doFinal(b, off, n, buf, at) : gcm.doFinal(buf, at);
                if (at != 4 + all + 16) throw new IOException("a part came out wrong");
                to.write(buf, 0, at);
                to.flush();
            } catch (GeneralSecurityException e) {
                throw new IOException(e);
            }
        }

        public void part(int type, long atUs, byte[] head) throws IOException {
            part(type, atUs, head, new byte[0], 0, 0);
        }

        @Override public void close() throws IOException {
            to.close();
        }
    }

    /** One part, read. */
    public static final class Part {
        public int type;
        public long atUs;
        /** What's in it: {@code n} bytes at {@code off} (used again for the next). */
        public byte[] b;
        public int off, n;
    }

    public static final class In {
        private final InputStream from;
        private final SecretKeySpec key;
        private final Cipher gcm;
        private long count;
        private byte[] coded = new byte[64 << 10], plain = new byte[64 << 10];
        private final Part part = new Part();

        public In(InputStream from, byte[] key) throws IOException {
            this.from = from;
            this.key = new SecretKeySpec(key, "AES");
            gcm = gcm();
        }

        /** The next part (it waits for it); an IOException: the line's over, or what came isn't from the other side. */
        public Part next() throws IOException {
            byte[] h = new byte[4];
            fully(h, 4);
            int all = ByteBuffer.wrap(h).getInt();
            if (all < 9 || all > MOST) throw new IOException("not a part");
            if (coded.length < all + 16) {
                coded = new byte[all + 16 + (all >> 1)];
                plain = new byte[coded.length];
            }
            fully(coded, all + 16);
            try {
                gcm.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(128, nonce(count++)));
                gcm.updateAAD(h, 0, 4);
                int got = gcm.doFinal(coded, 0, all + 16, plain, 0);
                if (got != all) throw new IOException("a part came out wrong");
            } catch (GeneralSecurityException e) {
                throw new IOException("not from the other side");
            }
            part.type = plain[0];
            part.atUs = ByteBuffer.wrap(plain, 1, 8).getLong();
            part.b = plain;
            part.off = 9;
            part.n = all - 9;
            return part;
        }

        private void fully(byte[] b, int n) throws IOException {
            for (int at = 0; at < n; ) {
                int k = from.read(b, at, n - at);
                if (k < 0) throw new EOFException();
                at += k;
            }
        }
    }

    private static Cipher gcm() throws IOException {
        try {
            return Cipher.getInstance("AES/GCM/NoPadding");
        } catch (GeneralSecurityException e) {
            throw new IOException(e);
        }
    }

    private static byte[] nonce(long n) {
        return ByteBuffer.allocate(12).putInt(0).putLong(n).array();
    }
}
