package com.ethan.link;

import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Base64;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * The phone link's wire, shared by Home (on the TVs), Home Remote (on a phone) and the tests: how they find each
 * other, how a phone pairs with a TV, and how the TV knows a request came from a phone it paired with.
 *
 * <p>Pairing is SPAKE2 (RFC 9382) on P-256 with the code the TV shows. Both sides end up with the same key only
 * if the phone was given the TV's code, and nothing that crosses the Wi-Fi lets anyone try codes away from the
 * TV: each try needs the TV, which takes three per code. The two points SPAKE2 needs are made from a hash
 * (try-and-increment), so nobody knows how they relate to the curve's base point. After pairing, every request
 * the phone makes carries an HMAC over what it asks, when, and a one-time nonce, and since 4.82 it's encrypted as
 * well, and the TV's answer too ({@link #sealAsk}). Plain Java (no Android).
 */
public final class PhoneWire {
    /** What the TVs advertise on the Wi-Fi (DNS-SD), and the port they try first (then up to 9 more). */
    public static final String SERVICE = "_ethanhome._tcp";
    public static final int PORT = 8791;
    /** This wire's version (in /hello and the advert). */
    public static final int VERSION = 1;
    /** The pairing code's length (digits). */
    public static final int CODE_DIGITS = 6;
    /** How far apart the phone's clock and the TV's may be. */
    public static final long SKEW_MS = 5 * 60_000L;
    /** The signed headers. */
    public static final String H_PHONE = "X-Phone", H_TIME = "X-Time", H_NONCE = "X-Nonce", H_SIGN = "X-Sign";

    private static final SecureRandom RANDOM = new SecureRandom();

    // ---- P-256 (FIPS 186-4, D.1.2.3) ----
    static final BigInteger P = hex("ffffffff00000001000000000000000000000000ffffffffffffffffffffffff");
    static final BigInteger A = P.subtract(BigInteger.valueOf(3));
    static final BigInteger B = hex("5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b");
    static final BigInteger N = hex("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551");
    static final BigInteger[] G = {hex("6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296"),
            hex("4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5")};
    /** SPAKE2's M (the phone's) and N (the TV's): points from a hash, so nobody knows their discrete logs. */
    static final BigInteger[] PM = hashToPoint("ethan-home phone link M"), PN = hashToPoint("ethan-home phone link N");
    private static final String LABEL = "ethan-home-phone-v1";

    private PhoneWire() { }

    // ---------------------------------------------------------------- pairing (SPAKE2)

    /** What a finished pairing gives one side: the shared key, this side's confirmation, and the other's to expect. */
    public static final class Keys {
        public final byte[] key;
        public final String mine, theirs;

        Keys(byte[] key, String mine, String theirs) {
            this.key = key;
            this.mine = mine;
            this.theirs = theirs;
        }
    }

    /** One side of one pairing try: the phone (SPAKE2's A) or the TV (B), with the code. Made fresh for each try. */
    public static final class Pake {
        private final boolean phone;
        private final BigInteger w, x;
        /** What this side sends the other. */
        public final String share;

        public Pake(boolean phone, String code) {
            this.phone = phone;
            w = codeScalar(code);
            x = scalar();
            share = encode(add(mul(x, G), mul(w, phone ? PM : PN)));
        }

        /** The keys, from the other side's share; null if that isn't a point on the curve (or is the point at infinity). */
        public Keys finish(String theirs, String phoneId, String tvId) {
            BigInteger[] t = decode(theirs);
            if (t == null) return null;
            BigInteger[] k = mul(x, add(t, neg(mul(w, phone ? PN : PM))));
            if (k == null) return null;
            String pA = phone ? share : theirs, pB = phone ? theirs : share;
            byte[] tt = transcript(phoneId, tvId, pA, pB, encode(k), w);
            byte[] ka = sha256(tt);
            String cA = b64(hmac(hmac(ka, utf8("confirm phone")), tt)), cB = b64(hmac(hmac(ka, utf8("confirm tv")), tt));
            return new Keys(hmac(ka, utf8("key")), phone ? cA : cB, phone ? cB : cA);
        }
    }

    /** A fresh pairing code: {@link #CODE_DIGITS} random digits. */
    public static String newCode() {
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < CODE_DIGITS; i++) b.append((char) ('0' + RANDOM.nextInt(10)));
        return b.toString();
    }

    /** What the user typed, as a code: its digits, or null if it isn't {@link #CODE_DIGITS} of them. */
    public static String cleanCode(String typed) {
        if (typed == null) return null;
        String d = typed.replaceAll("[^0-9]", "");
        return d.length() == CODE_DIGITS ? d : null;
    }

    static BigInteger codeScalar(String code) {
        BigInteger w = new BigInteger(1, sha256(utf8(LABEL + "|code|" + code))).mod(N);
        return w.signum() == 0 ? BigInteger.ONE : w;
    }

    private static BigInteger scalar() {
        while (true) {
            BigInteger k = new BigInteger(256, RANDOM);
            if (k.signum() > 0 && k.compareTo(N) < 0) return k;
        }
    }

    /** RFC 9382's transcript: each part with its length (8 bytes, little-endian) in front. */
    private static byte[] transcript(String phoneId, String tvId, String pA, String pB, String k, BigInteger w) {
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        for (byte[] part : new byte[][]{utf8(LABEL), utf8(phoneId), utf8(tvId), unb64(pA), unb64(pB), unb64(k), fixed(w)}) {
            long n = part.length;
            for (int i = 0; i < 8; i++) o.write((int) (n >>> (8 * i)) & 0xFF);
            o.write(part, 0, part.length);
        }
        return o.toByteArray();
    }

    // ---------------------------------------------------------------- the curve

    /** p + q (null is the point at infinity). */
    static BigInteger[] add(BigInteger[] p, BigInteger[] q) {
        if (p == null) return q;
        if (q == null) return p;
        BigInteger l;
        if (p[0].equals(q[0])) {
            if (!p[1].equals(q[1]) || p[1].signum() == 0) return null;
            l = p[0].multiply(p[0]).multiply(BigInteger.valueOf(3)).add(A).multiply(p[1].shiftLeft(1).modInverse(P)).mod(P);
        } else {
            l = q[1].subtract(p[1]).multiply(q[0].subtract(p[0]).mod(P).modInverse(P)).mod(P);
        }
        BigInteger x = l.multiply(l).subtract(p[0]).subtract(q[0]).mod(P);
        BigInteger y = l.multiply(p[0].subtract(x)).subtract(p[1]).mod(P);
        return new BigInteger[]{x, y};
    }

    /** k · p. */
    static BigInteger[] mul(BigInteger k, BigInteger[] p) {
        PhoneSums.Mul o = PhoneSums.other;
        BigInteger[] done = o == null || p == null ? null : o.mul(k, p);
        if (done != null) return done;
        BigInteger[] r = null;
        for (int i = k.bitLength() - 1; i >= 0; i--) {
            r = add(r, r);
            if (k.testBit(i)) r = add(r, p);
        }
        return r;
    }

    static BigInteger[] neg(BigInteger[] p) {
        return p == null ? null : new BigInteger[]{p[0], p[1].signum() == 0 ? p[1] : P.subtract(p[1])};
    }

    static boolean onCurve(BigInteger[] p) {
        if (p == null || p[0].signum() < 0 || p[1].signum() < 0 || p[0].compareTo(P) >= 0 || p[1].compareTo(P) >= 0) return false;
        return p[1].multiply(p[1]).mod(P).equals(p[0].pow(3).add(A.multiply(p[0])).add(B).mod(P));
    }

    /** A point from a hash: the first x (from SHA-256 of the label and a counter) that's on the curve, with even y. */
    static BigInteger[] hashToPoint(String label) {
        for (int i = 0; ; i++) {
            BigInteger x = new BigInteger(1, sha256(utf8(label + "#" + i))).mod(P);
            BigInteger rhs = x.pow(3).add(A.multiply(x)).add(B).mod(P);
            BigInteger y = rhs.modPow(P.add(BigInteger.ONE).shiftRight(2), P); // p = 3 (mod 4)
            if (y.multiply(y).mod(P).equals(rhs)) return new BigInteger[]{x, y.testBit(0) ? P.subtract(y) : y};
        }
    }

    /** Uncompressed (04, x, y), base64url. */
    static String encode(BigInteger[] p) {
        byte[] out = new byte[65];
        out[0] = 4;
        System.arraycopy(fixed(p[0]), 0, out, 1, 32);
        System.arraycopy(fixed(p[1]), 0, out, 33, 32);
        return b64(out);
    }

    /** A point from {@link #encode}, or null if it isn't one on the curve. */
    static BigInteger[] decode(String s) {
        byte[] b = unb64(s);
        if (b == null || b.length != 65 || b[0] != 4) return null;
        BigInteger[] p = {new BigInteger(1, java.util.Arrays.copyOfRange(b, 1, 33)), new BigInteger(1, java.util.Arrays.copyOfRange(b, 33, 65))};
        return onCurve(p) ? p : null;
    }

    private static byte[] fixed(BigInteger v) {
        byte[] b = v.toByteArray(), out = new byte[32];
        int n = Math.min(32, b.length);
        System.arraycopy(b, b.length - n, out, 32 - n, n);
        return out;
    }

    // ---------------------------------------------------------------- signed requests

    /** The signature over one request: HMAC-SHA256 of its method, path, time, nonce and its body's SHA-256. */
    public static String sign(byte[] key, String method, String path, long time, String nonce, byte[] body) {
        String msg = method + "\n" + path + "\n" + time + "\n" + nonce + "\n" + hexOf(sha256(body == null ? new byte[0] : body));
        return b64(hmac(key, utf8(msg)));
    }

    /** A one-time nonce for a request. */
    public static String nonce() {
        byte[] b = new byte[16];
        RANDOM.nextBytes(b);
        return b64(b);
    }

    /** A new id (a phone's or a TV's): 16 random bytes, hex. */
    public static String newId() {
        byte[] b = new byte[16];
        RANDOM.nextBytes(b);
        return hexOf(b);
    }

    /** Equal, in the same time whatever they hold (for signatures and confirmations). */
    public static boolean same(String a, String b) {
        if (a == null || b == null) return false;
        return MessageDigest.isEqual(utf8(a), utf8(b));
    }

    // ---------------------------------------------------------------- sealed requests (4.82)

    /**
     * (4.82) What a paired phone asks ("GET /now", a line, then its body), encrypted for the TV: AES-256-GCM with a key for this one request, made from
     * the pair's key and the request's time and nonce. So nobody else on the Wi-Fi can read what's searched, sent or typed. It goes as the body of a
     * signed "POST /sealed".
     */
    public static byte[] sealAsk(byte[] key, long time, String nonce, byte[] what) {
        return gcm(true, askKey(key, time, nonce), what, 0, what.length);
    }

    /** What {@link #sealAsk} sealed, or null if it isn't that. */
    public static byte[] openAsk(byte[] key, long time, String nonce, byte[] sealed) {
        return gcm(false, askKey(key, time, nonce), sealed, 0, sealed.length);
    }

    /** The TV's answer to it, encrypted for that phone: with a key of its own as well, made from that request and {@link #SALT} bytes the TV picks (in front). */
    public static byte[] sealAnswer(byte[] key, long time, String nonce, byte[] what) {
        byte[] salt = new byte[SALT];
        RANDOM.nextBytes(salt);
        byte[] c = gcm(true, answerKey(key, time, nonce, salt), what, 0, what.length), out = new byte[SALT + c.length];
        System.arraycopy(salt, 0, out, 0, SALT);
        System.arraycopy(c, 0, out, SALT, c.length);
        return out;
    }

    /** What {@link #sealAnswer} sealed, or null if it isn't that: not from this TV, or for another request. */
    public static byte[] openAnswer(byte[] key, long time, String nonce, byte[] sealed) {
        if (sealed.length < SALT) return null;
        return gcm(false, answerKey(key, time, nonce, java.util.Arrays.copyOf(sealed, SALT)), sealed, SALT, sealed.length - SALT);
    }

    private static final int SALT = 16;

    private static byte[] askKey(byte[] key, long time, String nonce) {
        return hmac(key, utf8("ethan-home sealed ask\n" + time + "\n" + nonce));
    }

    private static byte[] answerKey(byte[] key, long time, String nonce, byte[] salt) {
        return hmac(key, utf8("ethan-home sealed answer\n" + time + "\n" + nonce + "\n" + b64(salt)));
    }

    /** AES-256-GCM with a key that's used this once (so its IV can be all zeros); opening: null if it was changed, or sealed with another key. */
    private static byte[] gcm(boolean seal, byte[] key, byte[] b, int from, int n) {
        try {
            javax.crypto.Cipher c = javax.crypto.Cipher.getInstance("AES/GCM/NoPadding");
            c.init(seal ? javax.crypto.Cipher.ENCRYPT_MODE : javax.crypto.Cipher.DECRYPT_MODE, new SecretKeySpec(key, "AES"),
                    new javax.crypto.spec.GCMParameterSpec(128, new byte[12]));
            return c.doFinal(b, from, n);
        } catch (java.security.GeneralSecurityException e) {
            if (seal) throw new IllegalStateException(e);
            return null;
        }
    }

    // ---------------------------------------------------------------- bits

    public static byte[] sha256(byte[] b) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(b);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    public static byte[] hmac(byte[] key, byte[] msg) {
        try {
            Mac m = Mac.getInstance("HmacSHA256");
            m.init(new SecretKeySpec(key, "HmacSHA256"));
            return m.doFinal(msg);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    public static String b64(byte[] b) {
        return Base64.getUrlEncoder().withoutPadding().encodeToString(b);
    }

    /** Bytes from {@link #b64}, or null if it isn't base64url. */
    public static byte[] unb64(String s) {
        if (s == null) return null;
        try {
            return Base64.getUrlDecoder().decode(s.trim());
        } catch (IllegalArgumentException e) {
            return null;
        }
    }

    public static String hexOf(byte[] b) {
        StringBuilder s = new StringBuilder(b.length * 2);
        for (byte x : b) s.append(Character.forDigit((x >> 4) & 15, 16)).append(Character.forDigit(x & 15, 16));
        return s.toString();
    }

    public static byte[] utf8(String s) {
        return s.getBytes(StandardCharsets.UTF_8);
    }

    private static BigInteger hex(String s) {
        return new BigInteger(s, 16);
    }
}
