package com.ethan.home;

import com.ethan.homeremote.StandInRemote;
import com.ethan.link.PhoneWire;
import com.sun.net.httpserver.HttpServer;

import org.json.JSONArray;
import org.json.JSONObject;

import java.awt.Graphics2D;
import java.awt.RenderingHints;
import java.awt.image.BufferedImage;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

import javax.imageio.ImageIO;

/**
 * A stand-in TV for the iPhone app's tests: Home's own end of the phone link (its PhoneServer, as it runs on the TVs) and
 * a pretend Android TV remote service. What a test needs to see or do it asks at /state and /do on the control port.
 * StandIn NAME LINKPORT PAIRPORT REMOTEPORT CONTROLPORT [plain] (plain: no TLS on the remote's ports, for Linux).
 */
public final class StandIn implements PhoneServer.Tv {
    private final String name, id = PhoneWire.newId();
    private volatile String code = "";
    private volatile boolean typing, remote;
    private final List<String> opened = new ArrayList<>(), log = new ArrayList<>();
    private Collection<PhoneServer.Phone> phones = new ArrayList<>();
    /** Its films (made up; their pictures in films/), what's on (-1: nothing) and where it is. */
    private static final String[][] FILMS = {{"The Quiet Orchard", "orchard"}, {"Low Tide Radio", "radio"}, {"Nine Lanterns", "lanterns"}, {"The Last Ferry North", "ferry"},
            {"Orbit Street", "orbit"}, {"Paper Harbor", "harbor"}, {"A Map of Rain", "rain"}, {"Saltwater Postcards", "postcards"}};
    private static final long LENGTH = 7_440_000;
    private static File films = new File("films");
    private volatile int film = -1;
    private volatile long at, since;
    private volatile boolean paused, asleep, old;
    private volatile int arts;

    private StandIn(String name) {
        this.name = name;
    }

    private long at() {
        return paused ? at : Math.min(LENGTH, at + System.currentTimeMillis() - since);
    }

    private void play(int i, long from) {
        film = i;
        at = from;
        since = System.currentTimeMillis();
        paused = false;
    }

    /** What the remote's keys do to what's on. */
    private synchronized void key(int k) {
        if (k == 85 && film >= 0) {
            at = at();
            since = System.currentTimeMillis();
            paused = !paused;
        } else if ((k == 89 || k == 90) && film >= 0) {
            at = Math.max(0, at() + (k == 89 ? -30_000 : 30_000));
            since = System.currentTimeMillis();
        } else if (k == 3 || k == 4) {
            film = -1;
        } else if (k == 26) {
            asleep = !asleep;
        }
    }

    public JSONObject now() {
        if (old) throw new IllegalStateException("a TV from before 4.66");
        if (asleep) return PhoneServer.obj("what", "none").put("asleep", true);
        if (film < 0) return PhoneNow.none().json(null);
        return new PhoneNow(film == 1 ? PhoneNow.SHOW : PhoneNow.FILM).named(FILMS[film][0], film == 1 ? "Season 1, episode 4" : "").place(at(), LENGTH, paused, true)
                .json(PhoneNow.number(FILMS[film][1]));
    }

    public JSONObject shelf() {
        if (old) throw new IllegalStateException("a TV from before 4.66");
        JSONArray watching = new JSONArray(), tonight = new JSONArray();
        for (int i = 0; i < FILMS.length; i++) {
            JSONObject o = PhoneServer.obj("id", (i < 2 ? "cw:" : "t:") + "tt000000" + i + ":movie", "title", FILMS[i][0], "line", i == 0 ? "1 h 22 min left" : i == 1 ? "Season 1, episode 4, 18 min left" : "2026");
            o.put("art", PhoneNow.number(FILMS[i][1]));
            if (i < 2) o.put("done", i == 0 ? 34 : 62);
            (i < 2 ? watching : tonight).put(o);
        }
        return new JSONObject().put("rows", new JSONArray().put(new JSONObject().put("name", "Keep watching").put("kind", "wide").put("items", watching))
                .put(new JSONObject().put("name", "Tonight").put("kind", "poster").put("items", tonight)));
    }

    public byte[] art(String number, int w, int h) {
        for (String[] f : FILMS) {
            if (!PhoneNow.number(f[1]).equals(number)) continue;
            try {
                BufferedImage b = ImageIO.read(new File(films, f[1] + ".jpg")), o = new BufferedImage(w, h, BufferedImage.TYPE_INT_RGB);
                double k = Math.max(w / (double) b.getWidth(), h / (double) b.getHeight());
                int bw = (int) Math.ceil(b.getWidth() * k), bh = (int) Math.ceil(b.getHeight() * k);
                Graphics2D g = o.createGraphics();
                g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC);
                g.drawImage(b, (w - bw) / 2, (h - bh) / 2, bw, bh, null);
                g.dispose();
                ByteArrayOutputStream out = new ByteArrayOutputStream();
                ImageIO.write(o, "jpg", out);
                arts++;
                return out.toByteArray();
            } catch (java.io.IOException e) {
                return null;
            }
        }
        return null;
    }

    public JSONObject go(String phoneName, String id) {
        String[] i = PhoneNow.item(id);
        int n = i == null ? -1 : Integer.parseInt(i[1].substring(2));
        if (n < 0 || n >= FILMS.length) return null;
        synchronized (this) {
            opened.add(id);
        }
        asleep = false;
        play(n, n < 2 ? (n == 0 ? 2_530_000 : 4_610_000) : 0);
        return PhoneServer.obj("said", "Playing on " + name, "name", FILMS[n][0]).put("ok", true);
    }

    public boolean seek(String phoneName, long ms) {
        if (film < 0) return false;
        at = Math.max(0, Math.min(LENGTH, ms));
        since = System.currentTimeMillis();
        return true;
    }

    public String id() { return id; }
    public String name() { return name; }
    public int appVersion() { return 7; }
    public byte[] app() { return new byte[0]; }
    public String page(String hostPort) { return "<html>" + name + "</html>"; }
    public void code(String phoneName, String c, long until) { code = c; }
    public void codeEnded(String phoneName, boolean ok) { code = ""; }
    public void typing(String phoneName, boolean on) { typing = on; }
    public void remote(String phoneName, boolean on) { remote = on; }
    public Collection<PhoneServer.Phone> load() { return new ArrayList<>(); }
    public synchronized void save(Collection<PhoneServer.Phone> p) { phones = p; }
    public synchronized void log(String line) {
        log.add(line);
        System.out.println(name + ": " + line);
    }

    public JSONObject open(String phoneName, String text, String subject) {
        synchronized (this) {
            opened.add(text + (subject.isEmpty() ? "" : " | " + subject));
        }
        String t = (text + " " + subject).toLowerCase();
        if (t.contains("slow")) {
            try {
                Thread.sleep(3000);
            } catch (InterruptedException ignored) { }
        }
        if (t.contains("nonsense")) return PhoneServer.obj("said", "Couldn't tell what that is", "name", "", "what", "none").put("ok", false);
        if (t.contains("youtu")) return PhoneServer.obj("said", "Playing on " + name, "name", "A video", "what", "youtube");
        if (t.contains("dune")) return PhoneServer.obj("said", "Showing it on " + name, "name", "Dune: Part Two", "what", "title");
        return PhoneServer.obj("said", "Searching on " + name, "name", "\u201C" + text + "\u201D", "what", "search");
    }

    public static void main(String[] a) throws Exception {
        StandIn tv = new StandIn(a[0]);
        PhoneServer link = new PhoneServer(tv);
        long[] offset = {0};
        link.clock = () -> System.currentTimeMillis() + offset[0];
        int port = link.start(Integer.parseInt(a[1]));
        if (System.getProperty("films") != null) films = new File(System.getProperty("films"));
        StandInRemote.onKey = tv::key;
        StandInRemote remote = new StandInRemote(a[0], Integer.parseInt(a[2]), Integer.parseInt(a[3]), a.length > 5 && "plain".equals(a[5]));
        HttpServer control = HttpServer.create(new InetSocketAddress(Integer.parseInt(a[4])), 0);
        control.createContext("/state", x -> {
            JSONObject o = new JSONObject();
            synchronized (tv) {
                o.put("id", tv.id).put("name", tv.name).put("port", port).put("code", tv.code).put("typing", tv.typing).put("remote", tv.remote)
                        .put("opened", new JSONArray(tv.opened)).put("log", new JSONArray(tv.log)).put("phones", tv.phones.size())
                        .put("film", tv.film).put("at", tv.film < 0 ? 0 : tv.at()).put("paused", tv.paused).put("arts", tv.arts);
            }
            remote.state(o);
            answer(x, o);
        });
        control.createContext("/do", x -> {
            Map<String, String> q = new HashMap<>();
            String raw = x.getRequestURI().getRawQuery();
            if (raw != null) for (String p : raw.split("&")) {
                int i = p.indexOf('=');
                if (i > 0) q.put(p.substring(0, i), java.net.URLDecoder.decode(p.substring(i + 1), "UTF-8"));
            }
            String what = q.getOrDefault("what", "");
            if ("forget".equals(what)) for (PhoneServer.Phone p : link.phones()) link.forget(p.id);
            else if ("clock".equals(what)) offset[0] = Long.parseLong(q.get("ms"));
            else if ("play".equals(what)) tv.play(Integer.parseInt(q.get("film")), Long.parseLong(q.getOrDefault("at", "0")));
            else if ("old".equals(what)) tv.old = "1".equals(q.get("on"));
            else if ("clear".equals(what)) synchronized (tv) {
                tv.opened.clear();
                tv.log.clear();
            }
            remote.act(what, q);
            answer(x, new JSONObject().put("ok", true));
        });
        control.createContext("/page/", x -> { // a web page to share
            String title = x.getRequestURI().getPath().substring(6);
            byte[] b = ("<!doctype html><meta name=viewport content='width=device-width'><title>" + title + "</title><h1>" + title + "</h1><p>A page to share.")
                    .getBytes(StandardCharsets.UTF_8);
            x.getResponseHeaders().set("Content-Type", "text/html; charset=utf-8");
            x.sendResponseHeaders(200, b.length);
            x.getResponseBody().write(b);
            x.close();
        });
        control.setExecutor(null);
        control.start();
        System.out.println(a[0] + " (" + tv.id + "): link on " + port + ", remote on " + a[2] + " and " + a[3] + ", control on " + a[4]);
    }

    private static void answer(com.sun.net.httpserver.HttpExchange x, JSONObject o) throws java.io.IOException {
        byte[] b = o.toString().getBytes(StandardCharsets.UTF_8);
        x.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        x.sendResponseHeaders(200, b.length);
        x.getResponseBody().write(b);
        x.close();
    }
}
