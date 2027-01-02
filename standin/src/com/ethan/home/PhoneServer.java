package com.ethan.home;

import com.ethan.link.PhoneWire;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.LongSupplier;

/**
 * The TV's end of the phone link (Home Remote): a small web server on the Wi-Fi (callers from outside the home
 * network are turned away: a TV with an internet address of its own isn't open to the internet). Anyone on the Wi-Fi may ask who
 * the TV is (/hello), get the phone app's page and the app (/phone), and ask to pair, which puts a code on the
 * TV's screen; pairing finishes only with that code (SPAKE2, {@link PhoneWire}), three tries per code. Everything
 * else must be signed by a phone that paired, fresh (its clock within five minutes of the TV's), and never seen
 * before; and since 4.82 it comes, and is answered, encrypted ("/sealed"; an older phone app's comes as before).
 * Plain Java: {@link PhoneLink} gives it the TV (Android) side, the tests a stand-in.
 */
final class PhoneServer {

    /** What the server needs from the TV it runs on. */
    interface Tv {
        String id();

        String name();

        /** What it is, for its picture on a paired phone: "box", "stick", "projector", "portable", "tv" ("": can't tell). */
        default String kind() {
            return "";
        }

        /** The phone app this TV hands out: its version code (0: none here) and the APK. */
        int appVersion();

        byte[] app();

        /** (4.83) A phone this TV knows opened Tele (said hello): a good moment to look for a newer phone app. Never waits. */
        default void phoneHere() { }

        /** The page a phone's browser gets at /phone, having come to {@code hostPort}. */
        String page(String hostPort);

        /** A phone asked to pair: show it this code (on top of whatever is on screen). */
        void code(String phoneName, String code, long until);

        /** That pairing ended: paired, or not (out of time, out of tries, or another took its place). */
        void codeEnded(String phoneName, boolean paired);

        /** What a paired phone sent: what the TV did, in words for the phone ({said, name, what}). */
        JSONObject open(String phoneName, String text, String subject);

        /**
         * A paired phone is typing through the TV's remote service (its typing box open: {@code on}) or done: while
         * it types, the service is the TV's keyboard; once it's done, Home gives the TV its own back (1.70).
         */
        void typing(String phoneName, boolean on);

        /** A paired phone's remote screen open (said every 20 s while it is) or closed (1.71). */
        void remote(String phoneName, boolean on);

        /** (4.66) What's on, for the phone's remote ({@link PhoneNow}). */
        default JSONObject now() {
            return PhoneNow.none().json(null);
        }

        /** (4.66) What the phone can pick from: {rows: [{name, kind, items: [{id, title, line, done, art}]}]}. */
        default JSONObject shelf() {
            JSONObject o = new JSONObject();
            put(o, "rows", new org.json.JSONArray());
            return o;
        }

        /**
         * (4.69) What this TV's search finds for {@code words} in one part of it ("titles", "tube", "live"; {@code only}: that part
         * is all that's searched, so more of it): {rows: [{name, kind, items}], down}. Never shown on the TV. Null: it can't.
         */
        default JSONObject find(String words, String part, boolean only) {
            return null;
        }

        /**
         * (4.85) The same, from the {@code from}th on: a Tube row goes on without an end ("next" in it: how many the phone has with
         * these, when there's more after them).
         */
        default JSONObject find(String words, String part, boolean only, int from) {
            return find(words, part, only);
        }

        /** (4.69) A title's page ({@code season}: a show's episodes of it, 0 where he's up to); null: not known. */
        default JSONObject title(String id, int season) {
            return null;
        }

        /** (4.66) A picture this TV named by its number, as a JPEG of this size (null: it has none by it). */
        default byte[] art(String number, int w, int h) {
            return null;
        }

        /** (4.66) Something from the shelf picked on the phone: what the TV did, as for {@link #open} (null: not from here). */
        default JSONObject go(String phoneName, String id) {
            return null;
        }

        /** (4.66) What's on moved to a place in it (ms): whether it could. */
        default boolean seek(String phoneName, long ms) {
            return false;
        }

        /** (4.72) Whether paired phones can show their screens here: ScreenWire's version; 0: no. */
        default int screens() {
            return 0;
        }

        /**
         * (4.72) A paired phone wants to show its screen here ({@link com.ethan.link.ScreenWire}): where it sends it ({port, nonce, w, h, fps,
         * hevc}); null: this TV can't.
         */
        default JSONObject screen(String phoneName, byte[] pairKey, JSONObject asked) {
            return null;
        }

        /**
         * (4.73) Tele's own text box with the focus, for a phone that types ({@link TypeBox}): {n, open, id, text, at, to, hint}; not before it
         * changed since {@code after}, or {@code waitMs} passed. Null: this TV can't say.
         */
        default JSONObject field(long after, long waitMs) {
            return null;
        }

        /** (4.73) A phone's text for that box, whole ({@code go}: then its keyboard's Search key): the box after it, as {@link #field}. */
        default JSONObject type(String phoneName, int id, String text, int at, int to, boolean go) {
            return null;
        }

        /** The phones paired so far (read once, at start), and saving them after a change. */
        Collection<Phone> load();

        void save(Collection<Phone> phones);

        void log(String line);
    }

    /** A phone paired with this TV. */
    static final class Phone {
        final String id;
        String name;
        byte[] key;
        long added, last;

        Phone(String id, String name, byte[] key, long added) {
            this.id = id;
            this.name = name;
            this.key = key;
            this.added = added;
        }
    }

    static final int MAX_BODY = 64 * 1024, TRIES = 3, MAX_NONCES = 5000;
    /** A code lasts this long; a new pairing may start this soon after the last. */
    static final long CODE_MS = 3 * 60_000L, START_GAP_MS = 4_000L;

    private final Tv tv;
    /** The clock (the tests move it). */
    LongSupplier clock = System::currentTimeMillis;
    /** (4.82) False: as a TV from before it (the tests). */
    boolean seals = true;
    private final Map<String, Phone> phones = new LinkedHashMap<>();
    private final Map<String, Long> nonces = new HashMap<>();
    private final ExecutorService pool = HavenBitmaps.plain(8, "phone-link"); // (2.78) never a crash for a late task; (4.66) pictures beside the rest; (4.73) a phone that types waits on one
    private ServerSocket socket;
    private Pairing pairing;
    private long lastStart;
    /** The PC's check (adb only): the next pairing's code, given ahead, if it starts within two minutes. */
    private String nextCode;
    private long nextCodeUntil;

    private static final class Pairing {
        final String phone, name, code;
        final long until;
        int tries;
        PhoneWire.Keys keys;

        Pairing(String phone, String name, String code, long until) {
            this.phone = phone;
            this.name = name;
            this.code = code;
            this.until = until;
        }
    }

    PhoneServer(Tv tv) {
        this.tv = tv;
        for (Phone p : tv.load()) phones.put(p.id, p);
    }

    /** Listens on {@code first} or one of the next 9 ports; the port it got. */
    int start(int first) throws IOException {
        IOException last = null;
        for (int port = first; port < first + 10; port++) {
            try {
                ServerSocket s = new ServerSocket(port);
                socket = s;
                Thread t = new Thread(() -> accept(s), "phone-link-accept");
                t.setDaemon(true);
                t.start();
                return port;
            } catch (IOException e) {
                last = e;
            }
        }
        throw last;
    }

    void stop() {
        try {
            if (socket != null) socket.close();
        } catch (IOException ignored) { }
        pool.shutdownNow();
    }

    synchronized List<Phone> phones() {
        return new ArrayList<>(phones.values());
    }

    /** Forgets a phone (from the TV's own screen). */
    void forget(String id) {
        Phone gone;
        synchronized (this) {
            gone = phones.remove(id);
        }
        if (gone != null) {
            tv.save(phones());
            tv.log("forgot " + gone.name);
        }
    }

    /** The PC's check: the next pairing (within two minutes) uses this code, so a script can type it. */
    synchronized void testCode(String code) {
        nextCode = PhoneWire.cleanCode(code);
        nextCodeUntil = clock.getAsLong() + 2 * 60_000L;
    }

    /** Forgets the phones with this name (the PC's check cleans up after itself). */
    void forgetNamed(String name) {
        for (Phone p : phones()) if (p.name.equals(name)) forget(p.id);
    }

    /** The TV's code screen closed (Back, or its time ran out): that pairing is over. */
    void cancelPairing() {
        Pairing p;
        synchronized (this) {
            p = pairing;
            pairing = null;
        }
        if (p != null) tv.log("pairing " + p.name + ": stopped on the TV");
    }

    private void accept(ServerSocket s) {
        while (!s.isClosed()) {
            try {
                Socket c = s.accept();
                if (!home(c.getInetAddress())) { // only the home network (and this TV), never the internet
                    c.close();
                    continue;
                }
                c.setSoTimeout(20_000);
                pool.execute(() -> handle(c));
            } catch (IOException e) {
                return;
            } catch (Exception e) { // the pool was shut down
                return;
            }
        }
    }

    /** Whether a caller is on the home network (or this TV itself): private IPv4, link-local, or IPv6 unique-local. */
    static boolean home(java.net.InetAddress a) {
        if (a == null) return false;
        if (a.isLoopbackAddress() || a.isSiteLocalAddress() || a.isLinkLocalAddress()) return true;
        byte[] b = a.getAddress();
        if (b.length == 16 && (b[0] & 0xFE) == 0xFC) return true; // IPv6 unique local (fc00::/7)
        if (b.length == 16) { // an IPv4 caller as IPv6 (::ffff:a.b.c.d)
            boolean mapped = b[10] == (byte) 0xFF && b[11] == (byte) 0xFF;
            for (int i = 0; i < 10 && mapped; i++) mapped = b[i] == 0;
            if (mapped) {
                try {
                    return home(java.net.InetAddress.getByAddress(java.util.Arrays.copyOfRange(b, 12, 16)));
                } catch (java.net.UnknownHostException e) {
                    return false;
                }
            }
        }
        return false;
    }

    // ---------------------------------------------------------------- one request

    private static final class Req {
        String method, path, query = "";
        final Map<String, String> headers = new HashMap<>();
        byte[] body = new byte[0];
        /** (4.82) It came sealed inside another, from this phone (its key opened it): it's signed by that. */
        Phone by;

        String header(String name) {
            return headers.get(name.toLowerCase(Locale.ROOT));
        }
    }

    private void handle(Socket s) {
        try (Socket sock = s; InputStream in = new BufferedInputStream(sock.getInputStream());
             OutputStream out = sock.getOutputStream()) {
            Req r = read(in);
            if (r == null) return;
            route(r, out);
        } catch (IOException ignored) {
        } catch (RuntimeException e) {
            tv.log("phone link: " + e.getClass().getSimpleName());
        }
    }

    private static Req read(InputStream in) throws IOException {
        String line = line(in);
        if (line == null) return null;
        String[] parts = line.split(" ");
        if (parts.length < 2) return null;
        Req r = new Req();
        r.method = parts[0];
        r.path = parts[1];
        int q = r.path.indexOf('?');
        if (q >= 0) {
            r.query = r.path.substring(q + 1);
            r.path = r.path.substring(0, q);
        }
        int count = 0;
        for (String h; (h = line(in)) != null && !h.isEmpty(); ) {
            if (++count > 60) return null;
            int c = h.indexOf(':');
            if (c > 0) r.headers.put(h.substring(0, c).trim().toLowerCase(Locale.ROOT), h.substring(c + 1).trim());
        }
        String len = r.header("content-length");
        if (len != null) {
            int n;
            try {
                n = Integer.parseInt(len.trim());
            } catch (NumberFormatException e) {
                return null;
            }
            if (n < 0 || n > MAX_BODY) return null;
            byte[] b = new byte[n];
            int got = 0;
            while (got < n) {
                int k = in.read(b, got, n - got);
                if (k < 0) return null;
                got += k;
            }
            r.body = b;
        }
        return r;
    }

    private static final String[][] KINDS = {{"portable", "nebula", "capsule", "anker", "mogo", "halo", "freestyle"}, {"projector", "xgimi", "projector", "epson", "benq", "optoma", "viewsonic", "formovie"},
            {"stick", "chromecast", "streamer", "stick", "onn", "dongle", "aft"}, {"box", "shield", "box", "mibox", "minix", "beelink", "ugoos", "homatics"},
            {"tv", "bravia", "tcl", "hisense", "philips", "sony", "television", "smart tv"}};

    /** What a device is by its maker's words for it ("NVIDIA SHIELD Android TV"). */
    static String kind(String what) {
        String s = " " + what.toLowerCase(java.util.Locale.US).replaceAll("[^a-z0-9]+", " ").trim() + " ";
        for (String[] k : KINDS) {
            for (int i = 1; i < k.length; i++) if (s.contains(" " + k[i] + " ")) return k[0];
        }
        return "";
    }

    private void route(Req r, OutputStream out) throws IOException {
        String m = r.method, p = r.path;
        if ("GET".equals(m) && "/hello".equals(p)) {
            JSONObject o = obj("tv", tv.id(), "name", tv.name());
            put(o, "v", PhoneWire.VERSION);
            put(o, "app", tv.appVersion());
            if (seals) put(o, "sealed", 1); // (4.82)
            if (r.header(PhoneWire.H_PHONE) != null) {
                Object who = signed(r); // signed right but late, or sent twice, is still a phone this TV knows
                boolean known = who instanceof Phone || "time".equals(who) || "again".equals(who);
                put(o, "paired", known);
                if (known) put(o, "kind", tv.kind());
                if (known && tv.screens() > 0) put(o, "screen", tv.screens()); // (4.72) this phone's screen can show here
                if (who instanceof Phone) tv.phoneHere(); // (4.83)
                JSONObject l = who instanceof Phone ? later(((Phone) who).id) : null;
                if (l != null) put(o, "later", l);
            }
            json(out, 200, o);
        } else if ("GET".equals(m) && ("/phone".equals(p) || "/phone/".equals(p) || "/".equals(p))) {
            String host = r.header("host");
            send(out, 200, "text/html; charset=utf-8", tv.page(host == null ? "" : host).getBytes(StandardCharsets.UTF_8), null);
        } else if ("GET".equals(m) && "/phone/HomeRemote.apk".equals(p)) {
            byte[] apk = tv.appVersion() > 0 ? tv.app() : null;
            if (apk == null) json(out, 404, obj("error", "no app"));
            else send(out, 200, "application/vnd.android.package-archive", apk, "attachment; filename=\"HomeRemote.apk\"");
        } else if ("POST".equals(m) && "/pair/start".equals(p)) {
            pairStart(r, out);
        } else if ("POST".equals(m) && "/pair/finish".equals(p)) {
            pairFinish(r, out);
        } else if ("POST".equals(m) && "/pair/done".equals(p)) {
            pairDone(r, out);
        } else if ("POST".equals(m) && "/sealed".equals(p) && r.by == null && seals) { // (4.82)
            Phone phone = known(r, out);
            if (phone != null) sealed(r, phone, out);
        } else if ("POST".equals(m) && "/name".equals(p)) { // (4.82)
            Phone phone = known(r, out);
            if (phone == null) return;
            String name = cap(body(r).optString("name", "").replaceAll("[\\p{Cntrl}\\s]+", " ").trim(), 40);
            if (!name.isEmpty() && !name.equals(phone.name)) {
                phone.name = name;
                tv.save(phones());
            }
            json(out, 200, ok());
        } else if ("POST".equals(m) && "/typing".equals(p)) {
            Object who = signed(r);
            if (!(who instanceof Phone)) {
                JSONObject e = obj("error", (String) who);
                if ("time".equals(who)) put(e, "time", clock.getAsLong());
                json(out, 401, e);
                return;
            }
            tv.typing(((Phone) who).name, body(r).optBoolean("on", false));
            json(out, 200, ok());
        } else if ("POST".equals(m) && "/remote".equals(p)) {
            Object who = signed(r);
            if (!(who instanceof Phone)) {
                JSONObject e = obj("error", (String) who);
                if ("time".equals(who)) put(e, "time", clock.getAsLong());
                json(out, 401, e);
                return;
            }
            tv.remote(((Phone) who).name, body(r).optBoolean("on", false));
            json(out, 200, ok());
        } else if ("GET".equals(m) && ("/now".equals(p) || "/shelf".equals(p) || "/art".equals(p))) { // (4.66)
            if (known(r, out) == null) return;
            if ("/now".equals(p)) {
                json(out, 200, tv.now());
            } else if ("/shelf".equals(p)) {
                json(out, 200, tv.shelf());
            } else {
                String n = query(r, "id");
                int w = number(query(r, "w")), h = number(query(r, "h"));
                byte[] b = n.matches("[0-9a-f]{16}") && w >= 40 && h >= 40 && w <= 1400 && h <= 1400 ? tv.art(n, w, h) : null;
                if (b == null) json(out, 404, obj("error", "no picture"));
                else send(out, 200, "image/jpeg", b, null);
            }
        } else if ("GET".equals(m) && ("/find".equals(p) || "/title".equals(p))) { // (4.69)
            if (known(r, out) == null) return;
            JSONObject o = null;
            if ("/find".equals(p)) {
                String words = "";
                try {
                    words = cap(java.net.URLDecoder.decode(query(r, "q"), "UTF-8").trim(), 120);
                } catch (Exception ignored) { } // not words
                if (words.isEmpty()) {
                    json(out, 400, obj("error", "empty"));
                    return;
                }
                o = tv.find(words, query(r, "in"), "1".equals(query(r, "only")), number(query(r, "from")));
            } else {
                o = tv.title(cap(query(r, "id"), 80), number(query(r, "season")));
            }
            if (o == null) json(out, 404, obj("error", "gone"));
            else json(out, 200, o);
        } else if ("/field".equals(p) && ("GET".equals(m) || "POST".equals(m))) { // (4.73)
            Phone phone = known(r, out);
            if (phone == null) return;
            JSONObject o;
            if ("GET".equals(m)) {
                long after = 0;
                try {
                    after = Long.parseLong(query(r, "after"));
                } catch (NumberFormatException ignored) { } // the box as it is now
                o = tv.field(after, number(query(r, "wait")) * 1000L);
            } else {
                JSONObject b = body(r);
                o = tv.type(phone.name, b.optInt("id", -1), b.optString("text", ""), b.optInt("at", 0), b.optInt("to", 0), b.optBoolean("go", false));
            }
            if (o == null) json(out, 404, obj("error", "gone"));
            else json(out, 200, o);
        } else if ("POST".equals(m) && "/screen".equals(p)) { // (4.72)
            Phone phone = known(r, out);
            if (phone == null) return;
            JSONObject o = tv.screen(phone.name, phone.key, body(r));
            if (o == null) json(out, 404, obj("error", "gone"));
            else json(out, 200, o);
        } else if ("POST".equals(m) && ("/go".equals(p) || "/seek".equals(p))) { // (4.66)
            Phone phone = known(r, out);
            if (phone == null) return;
            JSONObject b = body(r);
            if ("/seek".equals(p)) {
                long at = b.optLong("at", -1);
                boolean did = at >= 0 && tv.seek(phone.name, at);
                JSONObject o = new JSONObject();
                put(o, "ok", did);
                json(out, 200, o);
                return;
            }
            JSONObject did = tv.go(phone.name, cap(b.optString("id", ""), 80));
            if (did == null) {
                json(out, 404, obj("error", "gone"));
                return;
            }
            if (!did.has("ok")) put(did, "ok", true);
            json(out, 200, did);
        } else if ("POST".equals(m) && ("/open".equals(p) || "/forget".equals(p) || "/note".equals(p))) {
            Object who = signed(r);
            if (!(who instanceof Phone)) {
                JSONObject e = obj("error", (String) who);
                if ("time".equals(who)) put(e, "time", clock.getAsLong());
                json(out, 401, e);
                return;
            }
            Phone phone = (Phone) who;
            if ("/forget".equals(p)) {
                forget(phone.id);
                json(out, 200, ok());
                return;
            }
            if ("/note".equals(p)) {
                String said = noteText(body(r).optString("text", ""));
                if (!said.isEmpty() && noteAllowed(phone.id)) tv.log("phone link: " + phone.name + " says: " + said);
                json(out, 200, ok());
                return;
            }
            JSONObject b = body(r);
            String text = b.optString("text", "").trim(), subject = b.optString("subject", "").trim();
            if (text.isEmpty() && subject.isEmpty()) {
                json(out, 400, obj("error", "empty"));
                return;
            }
            JSONObject did = tv.open(phone.name, cap(text, 4000), cap(subject, 1000));
            if (!did.has("ok")) put(did, "ok", true);
            if (b.optBoolean("share") && did.has("show")) {
                synchronized (later) {
                    later.put(phone.id, new Object[]{did.optString("show"), did.optString("said"), clock.getAsLong()});
                }
                put(did, "kept", true);
            }
            json(out, 200, did);
        } else {
            json(out, 404, obj("error", "not here"));
        }
    }

    /** (4.82) One of a paired phone's requests inside another: what it asks, and the answer, whole, are for the two of them only. */
    private void sealed(Req r, Phone phone, OutputStream out) throws IOException {
        long time = Long.parseLong(r.header(PhoneWire.H_TIME)); // (it's signed, so they're there)
        String nonce = r.header(PhoneWire.H_NONCE);
        byte[] key = phone.key, in = PhoneWire.openAsk(key, time, nonce, r.body);
        int end = 0;
        while (in != null && end < in.length && in[end] != '\n') end++;
        String[] line = in == null || end == in.length ? new String[0] : new String(in, 0, end, StandardCharsets.UTF_8).split(" ");
        if (line.length != 2) {
            json(out, 400, obj("error", "sealed"));
            return;
        }
        Req q = new Req();
        q.by = phone;
        q.method = line[0];
        int at = line[1].indexOf('?');
        q.path = at < 0 ? line[1] : line[1].substring(0, at);
        if (at >= 0) q.query = line[1].substring(at + 1);
        q.body = java.util.Arrays.copyOfRange(in, end + 1, in.length);
        q.headers.put(PhoneWire.H_PHONE.toLowerCase(Locale.ROOT), phone.id);
        java.io.ByteArrayOutputStream o = new java.io.ByteArrayOutputStream();
        route(q, o);
        send(out, 200, "application/octet-stream", PhoneWire.sealAnswer(key, time, nonce, o.toByteArray()), null);
    }

    /** (4.66) The paired phone that signed this, or null with the answer sent. */
    private Phone known(Req r, OutputStream out) throws IOException {
        Object who = signed(r);
        if (who instanceof Phone) return (Phone) who;
        JSONObject e = obj("error", (String) who);
        if ("time".equals(who)) put(e, "time", clock.getAsLong());
        json(out, 401, e);
        return null;
    }

    /** (4.66) A word from the address ("?id=...&w=..."; "" if it isn't there). */
    private static String query(Req r, String name) {
        for (String kv : r.query.split("&")) if (kv.startsWith(name + "=")) return kv.substring(name.length() + 1);
        return "";
    }

    private static int number(String s) {
        return s.matches("[0-9]{1,6}") ? Integer.parseInt(s) : 0;
    }

    // ---------------------------------------------------------------- a link that waits for the phone's own app

    /**
     * (4.77) Links shared from an iPhone that this TV couldn't get, by the phone's id: {the link, why not, when}. Its Share sheet can't start its screen
     * here, only its app can; so the app is told the link with its next "/hello", once, within ten minutes. In memory only, and nothing of it on the phone.
     */
    private final Map<String, Object[]> later = new HashMap<>();
    private static final long LATER_MS = 10 * 60_000L;

    private JSONObject later(String phoneId) {
        Object[] l;
        synchronized (later) {
            l = later.remove(phoneId);
        }
        long ago = l == null ? 0 : clock.getAsLong() - (Long) l[2];
        return l == null || ago < 0 || ago > LATER_MS ? null : obj("link", (String) l[0], "why", (String) l[1]);
    }

    // ---------------------------------------------------------------- notes (a phone's line for the log)

    /** Each phone's notes: {the last one's time, this hour's start, notes this hour}. */
    private final Map<String, long[]> notes = new HashMap<>();

    /** A phone may leave a note every 2 seconds, 40 an hour. */
    private synchronized boolean noteAllowed(String phoneId) {
        long now = clock.getAsLong();
        long[] n = notes.get(phoneId);
        if (n == null) notes.put(phoneId, n = new long[]{0, now, 0});
        if (now - n[1] > 3_600_000L) {
            n[1] = now;
            n[2] = 0;
        }
        if (now - n[0] < 2_000 || n[2] >= 40) return false;
        n[0] = now;
        n[2]++;
        return true;
    }

    /** A note as one line: printable, any link left out, at most 200 characters. */
    static String noteText(String s) {
        if (s == null) return "";
        String t = s.replaceAll("\\S+://\\S*", "(a link)").replaceAll("[\\p{Cntrl}\\s]+", " ").trim();
        return t.length() > 200 ? t.substring(0, 200).trim() : t;
    }

    // ---------------------------------------------------------------- pairing

    private void pairStart(Req r, OutputStream out) throws IOException {
        JSONObject b = body(r);
        String phone = b.optString("phone", ""), name = cap(b.optString("name", "").trim(), 40);
        if (!phone.matches("[0-9a-f]{32}")) {
            json(out, 400, obj("error", "phone"));
            return;
        }
        if (name.isEmpty()) name = "A phone";
        long now = clock.getAsLong();
        Pairing p, was;
        synchronized (this) {
            was = pairing;
            if (was != null && now > was.until) was = pairing = null;
            if (was != null && !was.phone.equals(phone)) {
                json(out, 409, obj("error", "busy"));
                return;
            }
            if (now - lastStart < START_GAP_MS) {
                json(out, 429, obj("error", "wait"));
                return;
            }
            lastStart = now;
            String code = nextCode != null && now < nextCodeUntil ? nextCode : PhoneWire.newCode();
            nextCode = null;
            p = pairing = new Pairing(phone, name, code, now + CODE_MS);
        }
        tv.log("pairing " + name + ": code on screen");
        tv.code(name, p.code, p.until);
        JSONObject o = obj("tv", tv.id(), "name", tv.name());
        put(o, "digits", PhoneWire.CODE_DIGITS);
        put(o, "seconds", CODE_MS / 1000);
        json(out, 200, o);
    }

    private void pairFinish(Req r, OutputStream out) throws IOException {
        JSONObject b = body(r);
        String phone = b.optString("phone", ""), share = b.optString("share", "");
        Pairing p = current(phone);
        if (p == null) {
            json(out, 404, obj("error", "no pairing"));
            return;
        }
        PhoneWire.Pake pake;
        synchronized (this) {
            if (++p.tries > TRIES) {
                if (pairing == p) pairing = null;
                pake = null;
            } else {
                pake = new PhoneWire.Pake(false, p.code);
            }
        }
        if (pake == null) {
            tv.log("pairing " + p.name + ": out of tries");
            tv.codeEnded(p.name, false);
            json(out, 429, obj("error", "tries"));
            return;
        }
        PhoneWire.Keys k = pake.finish(share, phone, tv.id());
        if (k == null) {
            json(out, 400, obj("error", "share"));
            return;
        }
        synchronized (this) {
            p.keys = k;
        }
        json(out, 200, obj("share", pake.share, "confirm", k.mine));
    }

    private void pairDone(Req r, OutputStream out) throws IOException {
        JSONObject b = body(r);
        String phone = b.optString("phone", ""), confirm = b.optString("confirm", "");
        Pairing p = current(phone);
        PhoneWire.Keys k;
        synchronized (this) {
            k = p == null ? null : p.keys;
        }
        if (k == null || !PhoneWire.same(k.theirs, confirm)) {
            json(out, 403, obj("error", "confirm"));
            return;
        }
        Phone added = new Phone(phone, p.name, k.key, clock.getAsLong());
        synchronized (this) {
            if (pairing == p) pairing = null;
            phones.put(phone, added);
        }
        tv.save(phones());
        tv.log("paired " + p.name);
        tv.codeEnded(p.name, true);
        JSONObject o = ok();
        put(o, "name", tv.name());
        json(out, 200, o);
    }

    /** The pairing in progress for this phone, if it hasn't run out of time. */
    private synchronized Pairing current(String phone) {
        Pairing p = pairing;
        if (p == null || !p.phone.equals(phone)) return null;
        if (clock.getAsLong() > p.until) {
            pairing = null;
            return null;
        }
        return p;
    }

    // ---------------------------------------------------------------- signed requests

    /** The paired phone that signed this request, or why not ("unpaired", "time", "again"). */
    private Object signed(Req r) {
        if (r.by != null) return r.by;
        String id = r.header(PhoneWire.H_PHONE), t = r.header(PhoneWire.H_TIME), nonce = r.header(PhoneWire.H_NONCE),
                sign = r.header(PhoneWire.H_SIGN);
        Phone phone;
        synchronized (this) {
            phone = id == null ? null : phones.get(id);
        }
        if (phone == null || t == null || nonce == null || sign == null || nonce.length() < 16 || nonce.length() > 64) {
            return "unpaired";
        }
        long time;
        try {
            time = Long.parseLong(t);
        } catch (NumberFormatException e) {
            return "unpaired";
        }
        String want = PhoneWire.sign(phone.key, r.method, r.path + (r.query.isEmpty() ? "" : "?" + r.query), time, nonce, r.body);
        if (!PhoneWire.same(want, sign)) return "unpaired";
        long now = clock.getAsLong();
        if (Math.abs(now - time) > PhoneWire.SKEW_MS) return "time";
        synchronized (this) {
            for (Iterator<Long> it = nonces.values().iterator(); it.hasNext(); ) {
                if (now - it.next() > 2 * PhoneWire.SKEW_MS) it.remove();
            }
            if (nonces.containsKey(nonce)) return "again";
            if (nonces.size() >= MAX_NONCES) return "again";
            nonces.put(nonce, now);
            phone.last = now;
        }
        return phone;
    }

    // ---------------------------------------------------------------- bits

    private static JSONObject body(Req r) {
        try {
            return r.body.length == 0 ? new JSONObject() : new JSONObject(new String(r.body, StandardCharsets.UTF_8));
        } catch (JSONException e) {
            return new JSONObject();
        }
    }

    static JSONObject obj(String... kv) {
        JSONObject o = new JSONObject();
        for (int i = 0; i + 1 < kv.length; i += 2) if (kv[i + 1] != null) put(o, kv[i], kv[i + 1]);
        return o;
    }

    private static JSONObject ok() {
        JSONObject o = new JSONObject();
        put(o, "ok", true);
        return o;
    }

    static void put(JSONObject o, String k, Object v) {
        try {
            o.put(k, v);
        } catch (JSONException ignored) { }
    }

    private static String cap(String s, int n) {
        return s.length() > n ? s.substring(0, n) : s;
    }

    private static void json(OutputStream out, int status, JSONObject o) throws IOException {
        send(out, status, "application/json; charset=utf-8", o.toString().getBytes(StandardCharsets.UTF_8), null);
    }

    private static void send(OutputStream out, int status, String type, byte[] body, String disposition) throws IOException {
        String reason = status == 200 ? "OK" : status == 400 ? "Bad Request" : status == 401 ? "Unauthorized"
                : status == 403 ? "Forbidden" : status == 404 ? "Not Found" : status == 409 ? "Conflict"
                : status == 429 ? "Too Many Requests" : "Error";
        out.write(("HTTP/1.1 " + status + " " + reason + "\r\nContent-Type: " + type + "\r\nContent-Length: " + body.length
                + (disposition != null ? "\r\nContent-Disposition: " + disposition : "")
                + "\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.US_ASCII));
        out.write(body);
        out.flush();
    }

    private static String line(InputStream in) throws IOException {
        StringBuilder b = new StringBuilder();
        for (int ch; (ch = in.read()) >= 0; ) {
            if (ch == '\n') return b.toString().replace("\r", "");
            if (b.length() > 8192) return null;
            b.append((char) ch);
        }
        return b.length() > 0 ? b.toString() : null;
    }
}
