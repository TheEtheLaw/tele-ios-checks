package com.ethan.homeremote;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.MessageDigest;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.interfaces.RSAPublicKey;
import java.security.spec.PKCS8EncodedKeySpec;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.TimeZone;

import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509ExtendedKeyManager;
import javax.net.ssl.X509ExtendedTrustManager;

/**
 * This phone's identity for Android TV's remote: an RSA key and a self-signed certificate (as androidtvremote2 and
 * Google's own TV app make), which a TV remembers once paired. Made once, kept by the app. Also the TLS that goes
 * with it: this certificate to the TV, the TV's own certificate taken as it comes (Android TV's are self-signed) and
 * kept for pairing's sum and for knowing it's the same TV later.
 */
final class AtvCert {
    final PrivateKey key;
    final X509Certificate cert;

    private AtvCert(PrivateKey key, X509Certificate cert) {
        this.key = key;
        this.cert = cert;
    }

    /** A new identity: RSA 2048, a self-signed certificate for {@code name}, good for 10 years. */
    static AtvCert make(String name) throws Exception {
        return make(name, name);
    }

    /** The same, with {@code alt} as its other name (a plain one: letters, digits, dashes). */
    static AtvCert make(String name, String alt) throws Exception {
        KeyPairGenerator g = KeyPairGenerator.getInstance("RSA");
        g.initialize(2048, new SecureRandom());
        KeyPair kp = g.generateKeyPair();
        byte[] sha256WithRsa = der(0x30, concat(oid("1.2.840.113549.1.1.11"), der(0x05, new byte[0])));
        byte[] subject = der(0x30, der(0x31, der(0x30, concat(oid("2.5.4.3"), der(0x0C, name.getBytes(StandardCharsets.UTF_8))))));
        long now = System.currentTimeMillis();
        byte[] validity = der(0x30, concat(time(now - 86_400_000L), time(now + 10L * 365 * 86_400_000L)));
        byte[] basicConstraints = der(0x30, concat(oid("2.5.29.19"), der(0x04, der(0x30, concat(der(0x01, new byte[]{(byte) 0xFF}), integer(BigInteger.ZERO))))));
        byte[] altName = der(0x30, concat(oid("2.5.29.17"), der(0x04, der(0x30, der(0x82, alt.getBytes(StandardCharsets.US_ASCII))))));
        byte[] extensions = der(0xA3, der(0x30, concat(basicConstraints, altName)));
        BigInteger serial = new BigInteger(63, new SecureRandom()).add(BigInteger.ONE);
        byte[] tbs = der(0x30, concat(der(0xA0, integer(BigInteger.valueOf(2))), integer(serial), sha256WithRsa, subject, validity,
                subject, kp.getPublic().getEncoded(), extensions));
        Signature s = Signature.getInstance("SHA256withRSA");
        s.initSign(kp.getPrivate());
        s.update(tbs);
        byte[] sig = s.sign();
        byte[] bits = new byte[sig.length + 1];
        System.arraycopy(sig, 0, bits, 1, sig.length);
        byte[] certDer = der(0x30, concat(tbs, sha256WithRsa, der(0x03, bits)));
        return load(kp.getPrivate().getEncoded(), certDer);
    }

    /** The identity kept from before (its key as PKCS #8, its certificate as DER). */
    static AtvCert load(byte[] pkcs8, byte[] certDer) throws Exception {
        PrivateKey key = KeyFactory.getInstance("RSA").generatePrivate(new PKCS8EncodedKeySpec(pkcs8));
        X509Certificate cert = (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(new ByteArrayInputStream(certDer));
        return new AtvCert(key, cert);
    }

    byte[] keyBytes() {
        return key.getEncoded();
    }

    byte[] certBytes() throws Exception {
        return cert.getEncoded();
    }

    /** TLS with this identity; {@code seen[0]} gets the TV's certificate when it's shown. */
    SSLContext tls(final X509Certificate[] seen) throws Exception {
        final X509Certificate[] chain = {cert};
        KeyManager km = new X509ExtendedKeyManager() {
            @Override public String[] getClientAliases(String type, Principal[] issuers) {
                return new String[]{"me"};
            }

            @Override public String chooseClientAlias(String[] types, Principal[] issuers, Socket s) {
                return "me";
            }

            @Override public String chooseEngineClientAlias(String[] types, Principal[] issuers, SSLEngine e) {
                return "me";
            }

            @Override public String[] getServerAliases(String type, Principal[] issuers) {
                return null;
            }

            @Override public String chooseServerAlias(String type, Principal[] issuers, Socket s) {
                return null;
            }

            @Override public X509Certificate[] getCertificateChain(String alias) {
                return chain;
            }

            @Override public PrivateKey getPrivateKey(String alias) {
                return key;
            }
        };
        TrustManager tm = new X509ExtendedTrustManager() {
            private void take(X509Certificate[] c) {
                if (c != null && c.length > 0) seen[0] = c[0];
            }

            @Override public void checkClientTrusted(X509Certificate[] c, String a, Socket s) { }

            @Override public void checkServerTrusted(X509Certificate[] c, String a, Socket s) {
                take(c);
            }

            @Override public void checkClientTrusted(X509Certificate[] c, String a, SSLEngine e) { }

            @Override public void checkServerTrusted(X509Certificate[] c, String a, SSLEngine e) {
                take(c);
            }

            @Override public void checkClientTrusted(X509Certificate[] c, String a) { }

            @Override public void checkServerTrusted(X509Certificate[] c, String a) {
                take(c);
            }

            @Override public X509Certificate[] getAcceptedIssuers() {
                return new X509Certificate[0];
            }
        };
        SSLContext ctx = SSLContext.getInstance("TLS");
        ctx.init(new KeyManager[]{km}, new TrustManager[]{tm}, new SecureRandom());
        return ctx;
    }

    /**
     * Pairing's secret, as Android TV works it out: SHA-256 of this phone's RSA modulus and exponent, the TV's,
     * then the code's last four hex digits; the code's first two are the secret's first byte (a typo shows here).
     * Null if the code doesn't match.
     */
    static byte[] secret(X509Certificate mine, X509Certificate tv, String code) throws Exception {
        if (code == null || !code.matches("[0-9A-Fa-f]{6}")) return null;
        RSAPublicKey a = (RSAPublicKey) mine.getPublicKey(), b = (RSAPublicKey) tv.getPublicKey();
        MessageDigest h = MessageDigest.getInstance("SHA-256");
        h.update(unsigned(a.getModulus()));
        h.update(unsigned(a.getPublicExponent()));
        h.update(unsigned(b.getModulus()));
        h.update(unsigned(b.getPublicExponent()));
        h.update(new byte[]{(byte) Integer.parseInt(code.substring(2, 4), 16), (byte) Integer.parseInt(code.substring(4, 6), 16)});
        byte[] s = h.digest();
        return (s[0] & 0xFF) == Integer.parseInt(code.substring(0, 2), 16) ? s : null;
    }

    /** A TV's certificate, as a short fingerprint of its key (to know it's the same TV later). */
    static String pin(X509Certificate c) throws Exception {
        byte[] d = MessageDigest.getInstance("SHA-256").digest(c.getPublicKey().getEncoded());
        StringBuilder s = new StringBuilder();
        for (byte x : d) s.append(String.format(Locale.ROOT, "%02x", x & 0xFF));
        return s.toString();
    }

    /** A big-endian number in as few bytes as it takes (no sign byte), as Python's int.to_bytes. */
    static byte[] unsigned(BigInteger v) {
        byte[] b = v.toByteArray();
        if (b.length > 1 && b[0] == 0) {
            byte[] t = new byte[b.length - 1];
            System.arraycopy(b, 1, t, 0, t.length);
            return t;
        }
        return b;
    }

    // ---------------------------------------------------------------- DER

    private static byte[] der(int tag, byte[] content) {
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        o.write(tag);
        int n = content.length;
        if (n < 128) {
            o.write(n);
        } else {
            byte[] len = BigInteger.valueOf(n).toByteArray();
            int skip = len[0] == 0 ? 1 : 0;
            o.write(0x80 | (len.length - skip));
            o.write(len, skip, len.length - skip);
        }
        o.write(content, 0, content.length);
        return o.toByteArray();
    }

    private static byte[] integer(BigInteger v) {
        return der(0x02, v.toByteArray());
    }

    private static byte[] oid(String dotted) {
        String[] p = dotted.split("\\.");
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        o.write(Integer.parseInt(p[0]) * 40 + Integer.parseInt(p[1]));
        for (int i = 2; i < p.length; i++) {
            long v = Long.parseLong(p[i]);
            byte[] tmp = new byte[10];
            int n = 0;
            do {
                tmp[n++] = (byte) (v & 0x7F);
                v >>>= 7;
            } while (v != 0);
            for (int j = n - 1; j >= 0; j--) o.write(tmp[j] | (j > 0 ? 0x80 : 0));
        }
        return der(0x06, o.toByteArray());
    }

    private static byte[] time(long ms) {
        SimpleDateFormat f = new SimpleDateFormat("yyMMddHHmmss'Z'", Locale.ROOT);
        f.setTimeZone(TimeZone.getTimeZone("UTC"));
        return der(0x17, f.format(new Date(ms)).getBytes(StandardCharsets.US_ASCII)); // UTCTime (before 2050)
    }

    private static byte[] concat(byte[]... parts) {
        ByteArrayOutputStream o = new ByteArrayOutputStream();
        for (byte[] p : parts) o.write(p, 0, p.length);
        return o.toByteArray();
    }
}
