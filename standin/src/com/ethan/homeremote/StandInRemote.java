package com.ethan.homeremote;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.math.BigInteger;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.security.cert.Certificate;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.interfaces.RSAPublicKey;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLServerSocket;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/**
 * A pretend Android TV remote service, as the Android Home Remote's own tests have it: pairing with a code over TLS with
 * client certificates, then sessions that keep the keys pressed and what's been typed, a text field that asks for typing,
 * the volume and the screen. A remote it doesn't know is turned away the way Android TV does it: the session just ends.
 */
public final class StandInRemote {
    /** The TV's side hears each key pressed (or held). */
    public static volatile java.util.function.IntConsumer onKey;
    private final String name;
    private final boolean plain;
    private AtvCert id;
    /** The phones paired, each one's certificate and the name in it. As Google's service does, one is kept for each name. */
    private final Map<String, String> paired = new ConcurrentHashMap<>();
    private final List<String> keys = new ArrayList<>();
    private volatile String code = "", client = "";
    private volatile boolean on = true, muted, silent;
    private volatile int volume = 35, fieldCounter = 9;
    /**
     * Its text field, as the Shield's remote service has it (check 736): text goes in at once, keys a moment later, and each change is told
     * back; another field (or the phone made the TV's keyboard) is said with the app that's up.
     */
    private final com.ethan.home.StandInField field = com.ethan.home.StandInField.IT;
    private final java.util.concurrent.ScheduledExecutorService keysLater = java.util.concurrent.Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "keys-later");
        t.setDaemon(true);
        return t;
    });
    private volatile OutputStream session;
    private volatile Socket sessionSocket;
    private final List<ServerSocket> open = new ArrayList<>();

    private final int pairPort, remotePort;

    public StandInRemote(String name, int pairPort, int remotePort, boolean plain) throws Exception {
        this.name = name;
        this.plain = plain;
        this.pairPort = pairPort;
        this.remotePort = remotePort;
        id = AtvCert.make("atvremote-tv");
        field.heard = fresh -> {
            OutputStream out = session;
            if (out == null) return;
            try {
                if (fresh) app(out);
                else if (field.there()) send(out, new Proto.Out().msg(22, new Proto.Out().msg(2, fieldNow())));
            } catch (IOException ignored) { } // the phone went
        };
        up();
    }

    /** Listens (again): a TV's remote comes up a while after the TV. */
    private void up() throws Exception {
        for (ServerSocket s : open) if (!s.isClosed()) return; // (it's up)
        ServerSocket pair = listen(pairPort), remote = listen(remotePort);
        open.clear();
        open.add(pair);
        open.add(remote);
        run("pair", () -> {
            while (true) pairing(pair.accept());
        });
        run("remote", () -> {
            while (true) {
                Socket s = remote.accept();
                run("session", () -> session(s));
            }
        });
    }

    private Proto.Out fieldNow() {
        int at = field.at();
        return new Proto.Out().num(1, ++fieldCounter).str(2, field.text()).num(3, at).num(4, at).num(5, 1).str(6, field.hint());
    }

    /** The app that's up, and its text field when one has the focus. */
    private void app(OutputStream out) throws IOException {
        send(out, new Proto.Out().msg(20, new Proto.Out().msg(1, new Proto.Out().num(1, 5).str(12, "com.ethan.home")).msg(2, field.there() ? fieldNow() : new Proto.Out())));
    }

    private interface Job {
        void run() throws Exception;
    }

    private static void run(String what, Job j) {
        Thread t = new Thread(() -> {
            try {
                j.run();
            } catch (Exception e) {
                System.out.println("stand-in remote, " + what + ": " + e);
            }
        }, what);
        t.setDaemon(true);
        t.start();
    }

    private ServerSocket listen(int port) throws Exception {
        if (plain) return new ServerSocket(port);
        KeyStore ks = KeyStore.getInstance("PKCS12");
        ks.load(null, null);
        ks.setKeyEntry("tv", id.key, "pw".toCharArray(), new Certificate[]{id.cert});
        KeyManagerFactory kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        kmf.init(ks, "pw".toCharArray());
        TrustManager anyone = new X509TrustManager() {
            public void checkClientTrusted(X509Certificate[] c, String a) { }
            public void checkServerTrusted(X509Certificate[] c, String a) { }
            public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
        };
        SSLContext ctx = SSLContext.getInstance("TLS");
        ctx.init(kmf.getKeyManagers(), new TrustManager[]{anyone}, new SecureRandom());
        SSLServerSocket s = (SSLServerSocket) ctx.getServerSocketFactory().createServerSocket(port);
        s.setNeedClientAuth(true);
        return s;
    }

    /** Who's calling: over TLS its certificate; without it (Linux), both sides say their certificates first. */
    private X509Certificate caller(Socket s) throws Exception {
        if (!plain) {
            ((SSLSocket) s).startHandshake();
            return (X509Certificate) ((SSLSocket) s).getSession().getPeerCertificates()[0];
        }
        DataInputStream in = new DataInputStream(s.getInputStream());
        byte[] b = new byte[in.readInt()];
        in.readFully(b);
        DataOutputStream out = new DataOutputStream(s.getOutputStream());
        byte[] mine = id.cert.getEncoded();
        out.writeInt(mine.length);
        out.write(mine);
        out.flush();
        return (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(new java.io.ByteArrayInputStream(b));
    }

    private void pairing(Socket s) {
        try (Socket sock = s) {
            X509Certificate c = caller(sock);
            c.verify(c.getPublicKey()); // the iPhone's own certificate, signed right
            InputStream in = sock.getInputStream();
            OutputStream out = sock.getOutputStream();
            client = Proto.In.parse(Proto.read(in)).msg(10).str(2);
            Proto.write(out, AtvOut.ok(11, new Proto.Out().str(1, name)));
            Proto.read(in);
            Proto.write(out, AtvOut.ok(20, new Proto.Out().msg(1, new Proto.Out().num(1, 3).num(2, 6)).num(3, 1)));
            Proto.read(in);
            byte[] nonce = new byte[2];
            new SecureRandom().nextBytes(nonce);
            RSAPublicKey a = (RSAPublicKey) c.getPublicKey(), b = (RSAPublicKey) id.cert.getPublicKey();
            MessageDigest h = MessageDigest.getInstance("SHA-256");
            for (BigInteger v : new BigInteger[]{a.getModulus(), a.getPublicExponent(), b.getModulus(), b.getPublicExponent()}) h.update(AtvCert.unsigned(v));
            h.update(nonce);
            byte[] want = h.digest();
            code = String.format("%02X%02X%02X", want[0] & 0xFF, nonce[0] & 0xFF, nonce[1] & 0xFF);
            Proto.write(out, AtvOut.ok(31, new Proto.Out()));
            byte[] secret = Proto.In.parse(Proto.read(in)).msg(40).raw(1);
            if (Arrays.equals(secret, want)) {
                pairs(Arrays.toString(c.getEncoded()), c.getSubjectX500Principal().getName());
                Proto.write(out, AtvOut.ok(41, new Proto.Out().bytes(1, secret)));
            } else {
                Proto.write(out, new Proto.Out().num(1, 2).num(2, 402));
            }
        } catch (Exception e) {
            System.out.println("stand-in remote, pairing ended: " + e);
        } finally {
            code = "";
        }
    }

    private void pairs(String certificate, String name) {
        paired.values().removeIf(name::equals);
        paired.put(certificate, name);
    }

    private void session(Socket s) {
        try (Socket sock = s) {
            X509Certificate c = caller(sock);
            if (!paired.containsKey(Arrays.toString(c.getEncoded()))) return;
            InputStream in = sock.getInputStream();
            OutputStream out = sock.getOutputStream();
            send(out, new Proto.Out().msg(1, new Proto.Out().num(1, 1023).msg(2, new Proto.Out().str(1, name).str(2, "Qwerno").num(3, 1).str(4, "1")
                    .str(5, "com.google.android.tv.remote.service").str(6, "6.3"))));
            Proto.read(in);
            send(out, new Proto.Out().msg(2, new Proto.Out()));
            Proto.read(in);
            session = out;
            sessionSocket = sock;
            send(out, new Proto.Out().msg(40, new Proto.Out().bool(1, on)));
            volume(out);
            app(out);
            sock.setSoTimeout(500);
            long last = System.currentTimeMillis();
            while (true) {
                try {
                    got(Proto.In.parse(Proto.read(in)), out);
                } catch (SocketTimeoutException e) {
                    // nothing just now
                }
                if (!silent && System.currentTimeMillis() - last > 5000) {
                    send(out, new Proto.Out().msg(8, new Proto.Out().num(1, 7).num(2, 3)));
                    last = System.currentTimeMillis();
                }
            }
        } catch (Exception e) {
            // the iPhone went
        }
    }

    private void got(Proto.In m, OutputStream out) throws IOException {
        if (m.has(10)) {
            int key = (int) m.msg(10).num(1), how = (int) m.msg(10).num(2);
            synchronized (this) {
                keys.add(key + (how == 1 ? " down" : how == 2 ? " up" : ""));
            }
            if (how == 2) return;
            if (key == 67) keysLater.schedule(field::delete, 15, java.util.concurrent.TimeUnit.MILLISECONDS);
            else if (key == 123) keysLater.schedule(() -> {
                field.move(field.text().length());
                try {
                    send(out, new Proto.Out().msg(23, new Proto.Out().num(2, field.at()).num(3, field.at())));
                } catch (IOException ignored) { } // the phone went
            }, 15, java.util.concurrent.TimeUnit.MILLISECONDS);
            if (onKey != null) onKey.accept(key);
            if (key == 24 || key == 25) {
                volume = Math.max(0, Math.min(100, volume + (key == 24 ? 5 : -5)));
                volume(out);
            } else if (key == 164) {
                muted = !muted;
                volume(out);
            } else if (key == 26) {
                on = !on;
                send(out, new Proto.Out().msg(40, new Proto.Out().bool(1, on)));
            }
        } else if (m.has(21)) {
            Proto.In b = m.msg(21);
            synchronized (this) { // (several changes may be on their way: the count it had a moment ago will do)
                if (b.num(1) != 5 || b.num(2) > fieldCounter || b.num(2) < fieldCounter - 60) keys.add("typed with the wrong counters " + b.num(1) + " " + b.num(2));
            }
            field.insert(b.msg(3).msg(2).str(3));
        }
    }

    private void volume(OutputStream out) throws IOException {
        send(out, new Proto.Out().msg(50, new Proto.Out().num(6, 100).num(7, volume).bool(8, muted)));
    }

    private static void send(OutputStream out, Proto.Out m) throws IOException {
        synchronized (out) {
            Proto.write(out, m);
        }
    }

    public synchronized void state(JSONObject o) {
        o.put("remoteCode", code).put("remotes", paired.size()).put("remoteNames", new JSONArray(new java.util.TreeSet<>(paired.values()))).put("client", client).put("keys", new JSONArray(keys)).put("field", field.text())
                .put("on", on).put("volume", volume).put("muted", muted);
    }

    /** What a test asks: a text field that wants typing (value, label), the screen off or on, the session cut, a silent TV, forgetting. */
    public void act(String what, Map<String, String> q) {
        try {
            OutputStream out = session;
            switch (what) {
                case "typing":
                    field.open(q.getOrDefault("value", ""), q.getOrDefault("label", ""), false);
                    if (out != null) send(out, new Proto.Out().msg(22, new Proto.Out().msg(2, fieldNow())));
                    break;
                case "screen":
                    on = "on".equals(q.get("to"));
                    if (out != null) send(out, new Proto.Out().msg(40, new Proto.Out().bool(1, on)));
                    break;
                case "cut":
                    if (sessionSocket != null) sessionSocket.close();
                    break;
                case "silent":
                    silent = !"off".equals(q.get("to"));
                    break;
                case "remoteup":
                    up();
                    break;
                case "remotedown": // a TV that was just turned on: its remote isn't up yet
                case "noremote": // a TV without a remote service (Samsung's): nobody answers there
                    for (ServerSocket s : open) s.close();
                    if (sessionSocket != null) sessionSocket.close();
                    break;
                case "newremote": // the TV's remote was reset: another certificate, and nobody paired
                    paired.clear();
                    break;
                case "rival": // another phone pairs, one from before 1.13 (they all had this name), or one with its own
                    pairs("another phone", q.getOrDefault("name", "CN=atvremote"));
                    break;
                case "clear":
                    synchronized (this) {
                        keys.clear();
                    }
                    field.clear();
                    break;
                default:
                    break;
            }
        } catch (Exception e) {
            System.out.println("stand-in remote, " + what + ": " + e);
        }
    }

    private static final class AtvOut {
        static Proto.Out ok(int field, Proto.Out part) {
            return new Proto.Out().num(1, 2).num(2, 200).msg(field, part);
        }
    }
}
