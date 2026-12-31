package com.ethan.homeremote;

import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * Just enough of protobuf's wire format for Android TV's remote protocol: writing and reading the few messages it
 * has (polo.proto and remotemessage.proto, as androidtvremote2 has them), each sent with its length in front.
 * Like protobuf itself, zeros and empty strings aren't written (a message field always is, even empty).
 */
final class Proto {
    private Proto() { }

    /** A message being written. */
    static final class Out {
        private final ByteArrayOutputStream b = new ByteArrayOutputStream();

        Out num(int field, long v) {
            if (v != 0) {
                tag(field, 0);
                varint(v);
            }
            return this;
        }

        Out bool(int field, boolean v) {
            return num(field, v ? 1 : 0);
        }

        Out str(int field, String s) {
            return s == null || s.isEmpty() ? this : bytes(field, s.getBytes(StandardCharsets.UTF_8));
        }

        Out bytes(int field, byte[] v) {
            if (v != null && v.length > 0) {
                tag(field, 2);
                varint(v.length);
                b.write(v, 0, v.length);
            }
            return this;
        }

        Out msg(int field, Out m) {
            byte[] v = m.bytes();
            tag(field, 2);
            varint(v.length);
            b.write(v, 0, v.length);
            return this;
        }

        byte[] bytes() {
            return b.toByteArray();
        }

        private void tag(int field, int wire) {
            varint(((long) field << 3) | wire);
        }

        private void varint(long v) {
            while ((v & ~0x7FL) != 0) {
                b.write((int) ((v & 0x7F) | 0x80));
                v >>>= 7;
            }
            b.write((int) v);
        }
    }

    /** A message read: its fields by number (numbers as Long, the rest as bytes). */
    static final class In {
        private final Map<Integer, List<Object>> fields = new HashMap<>();

        static In parse(byte[] data) throws IOException {
            In m = new In();
            int[] at = {0};
            while (at[0] < data.length) {
                long key = varint(data, at);
                int field = (int) (key >>> 3), wire = (int) (key & 7);
                Object v;
                if (wire == 0) {
                    v = varint(data, at);
                } else if (wire == 2) {
                    long n = varint(data, at);
                    if (n < 0 || at[0] + n > data.length) throw new IOException("bad length");
                    byte[] x = new byte[(int) n];
                    System.arraycopy(data, at[0], x, 0, (int) n);
                    at[0] += (int) n;
                    v = x;
                } else if (wire == 1 || wire == 5) {
                    int n = wire == 1 ? 8 : 4;
                    if (at[0] + n > data.length) throw new IOException("bad fixed field");
                    long x = 0;
                    for (int i = n - 1; i >= 0; i--) x = (x << 8) | (data[at[0] + i] & 0xFF);
                    at[0] += n;
                    v = x;
                } else {
                    throw new IOException("wire type " + wire);
                }
                m.fields.computeIfAbsent(field, k -> new ArrayList<>()).add(v);
            }
            return m;
        }

        boolean has(int field) {
            return fields.containsKey(field);
        }

        long num(int field) {
            List<Object> l = fields.get(field);
            Object v = l == null ? null : l.get(l.size() - 1);
            return v instanceof Long ? (Long) v : 0;
        }

        boolean bool(int field) {
            return num(field) != 0;
        }

        byte[] raw(int field) {
            List<Object> l = fields.get(field);
            Object v = l == null ? null : l.get(l.size() - 1);
            return v instanceof byte[] ? (byte[]) v : new byte[0];
        }

        String str(int field) {
            return new String(raw(field), StandardCharsets.UTF_8);
        }

        /** A message field (empty if it isn't there). */
        In msg(int field) throws IOException {
            return parse(raw(field));
        }

        private static long varint(byte[] d, int[] at) throws IOException {
            long v = 0;
            for (int shift = 0; shift < 64; shift += 7) {
                if (at[0] >= d.length) throw new IOException("varint cut off");
                int b = d[at[0]++] & 0xFF;
                v |= (long) (b & 0x7F) << shift;
                if ((b & 0x80) == 0) return v;
            }
            throw new IOException("varint too long");
        }
    }

    /** Sends one message: its length (a varint), then it. */
    static void write(OutputStream out, Out m) throws IOException {
        byte[] b = m.bytes();
        ByteArrayOutputStream f = new ByteArrayOutputStream(b.length + 5);
        long n = b.length;
        while ((n & ~0x7FL) != 0) {
            f.write((int) ((n & 0x7F) | 0x80));
            n >>>= 7;
        }
        f.write((int) n);
        f.write(b, 0, b.length);
        out.write(f.toByteArray());
        out.flush();
    }

    /** Reads one message (its length, then it); at most 1 MB. */
    static byte[] read(InputStream in) throws IOException {
        long n = 0;
        for (int shift = 0; ; shift += 7) {
            int b = in.read();
            if (b < 0) throw new EOFException("closed");
            n |= (long) (b & 0x7F) << shift;
            if ((b & 0x80) == 0) break;
            if (shift > 28) throw new IOException("length too long");
        }
        if (n > (1 << 20)) throw new IOException("message too long");
        byte[] m = new byte[(int) n];
        int got = 0;
        while (got < n) {
            int k = in.read(m, got, (int) n - got);
            if (k < 0) throw new EOFException("closed");
            got += k;
        }
        return m;
    }
}
